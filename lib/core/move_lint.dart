/// 轻量 Move 源码检查器。
///
/// 注意边界：这**不是** Move 编译器。真正的编译需要完整工具链（move-compiler +
/// 依赖解析 + 字节码生成），无法在一次移动端运行里安全地完成。这里做的是
/// 「提交前自检」：把最常见的结构性错误在本地抓出来，省掉「复制到电脑编译才发现
/// 少了个括号」的来回。语义错误仍然只有真编译器能发现。
library;

import '../l10n/app_localizations.dart';

class MoveIssue {
  const MoveIssue({
    required this.line,
    required this.messageKey,
    this.args = const {},
    this.isError = true,
  });
  final int line;

  /// 提示文案的 i18n key（`error.moveLint.*`）。
  final String messageKey;

  /// 文案里的占位符参数。
  final Map<String, String> args;
  final bool isError;

  /// 提示文案（按当前语言渲染）。
  String get message => AppLocalizations.tOf(messageKey, args);
}

class MoveLintResult {
  const MoveLintResult({required this.issues, required this.stats});
  final List<MoveIssue> issues;
  final Map<String, int> stats;

  bool get hasError => issues.any((issue) => issue.isError);
  bool get isClean => issues.isEmpty;

  int get errorCount => issues.where((issue) => issue.isError).length;
  int get hintCount => issues.where((issue) => !issue.isError).length;
}

MoveLintResult lintMoveSource(String source) {
  final issues = <MoveIssue>[];
  final lines = source.split('\n');

  // ---- 1. 括号 / 引号配平 ----
  var brace = 0;
  var paren = 0;
  var bracket = 0;
  var inBlockComment = false;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    var inString = false;
    for (var c = 0; c < line.length; c++) {
      final ch = line[c];
      if (inBlockComment) {
        if (ch == '*' && c + 1 < line.length && line[c + 1] == '/') {
          inBlockComment = false;
          c++;
        }
        continue;
      }
      if (!inString && ch == '/' && c + 1 < line.length) {
        if (line[c + 1] == '/') break;
        if (line[c + 1] == '*') {
          inBlockComment = true;
          c++;
          continue;
        }
      }
      if (ch == '"') inString = !inString;
      if (inString) continue;
      if (ch == '{') brace++;
      if (ch == '}') brace--;
      if (ch == '(') paren++;
      if (ch == ')') paren--;
      if (ch == '[') bracket++;
      if (ch == ']') bracket--;
      if (brace < 0) {
        issues.add(MoveIssue(line: i + 1, messageKey: 'error.moveLintExtraBrace'));
        brace = 0;
      }    }
  }
  if (brace > 0) {
    issues.add(MoveIssue(line: lines.length, messageKey: 'error.moveLintMissingBraces', args: {'n': '$brace'}));
  }
  if (paren > 0) {
    issues.add(MoveIssue(line: lines.length, messageKey: 'error.moveLintMissingParen', args: {'n': '$paren'}));
  }
  if (bracket > 0) {
    issues.add(MoveIssue(line: lines.length, messageKey: 'error.moveLintMissingBracket', args: {'n': '$bracket'}));
  }
  if (inBlockComment) {
    issues.add(const MoveIssue(line: 0, messageKey: 'error.moveLintUnclosedComment'));
  }

  // 从某一行起向后拼接若干行，直到遇到 `{` 或 `;`。
  // Move 的函数 / 结构体签名完全可以写好几行（每个参数一行），只盯着 `fun`
  // 所在那一行判断会误报「缺少函数体」。
  String scanForward(int from, int maxLines) {
    final buffer = StringBuffer();
    for (var i = from; i < lines.length && i <= from + maxLines; i++) {
      final stripped = lines[i].replaceAll(RegExp(r'//.*$'), '');
      buffer.write(stripped);
      buffer.write(' ');
      if (stripped.contains('{') || stripped.contains(';')) break;
    }
    return buffer.toString();
  }

  // ---- 2. module 声明 ----
  final modulePattern = RegExp(r'^\s*(?:public\s+)?module\s+([A-Za-z_]\w*)::([A-Za-z_]\w*)');
  final moduleLine = lines.indexWhere((line) => modulePattern.hasMatch(line));
  if (moduleLine < 0) {
    issues.add(const MoveIssue(line: 1, messageKey: 'error.moveLintMissingModule'));
  }

  // ---- 3. Sui Move 的 struct 必须有 abilities ----
  final structPattern = RegExp(r'(?:^|\s)(?:public\s+)?struct\s+([A-Za-z_]\w*)');
  for (var i = 0; i < lines.length; i++) {
    final match = structPattern.firstMatch(lines[i]);
    if (match == null) continue;
    final name = match.group(1)!;
    final header = scanForward(i, 3);
    final start = header.indexOf(name);
    final tail = start < 0 ? header : header.substring(start + name.length);
    if (!RegExp(r'\bhas\b').hasMatch(tail)) {
      issues.add(MoveIssue(
        line: i + 1,
        messageKey: 'error.moveLintMissingAbilities',
        args: {'name': name},
      ));
    }
  }

  // ---- 4. entry / public fun 至少要有参数括号和函数体 ----
  final funPattern = RegExp(r'\b(entry\s+fun|public\s+fun|public\s+entry\s+fun)\b');
  for (var i = 0; i < lines.length; i++) {
    if (!funPattern.hasMatch(lines[i])) continue;
    final signature = scanForward(i, 8);
    final openParen = signature.indexOf('(');
    if (openParen < 0) {
      issues.add(MoveIssue(line: i + 1, messageKey: 'error.moveLintMissingParams'));
    }
    final head = openParen < 0 ? signature : signature.substring(0, openParen);
    // 只有签名（native / 抽象）以 `;` 收尾；有实现则必须出现 `{`。
    if (head.contains(';') || !signature.contains('{')) {
      issues.add(MoveIssue(line: i + 1, messageKey: 'error.moveLintMissingBody'));
    }
  }

  // ---- 5. 常见笔误 ----
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (!RegExp(r'\bSelf::').hasMatch(line) && RegExp(r'\bself\s*::').hasMatch(line)) {
      issues.add(MoveIssue(line: i + 1, messageKey: 'error.moveLintSelfCase', isError: false));
    }
    if (line.contains('0x2::coin::Coin<') && !line.contains('SUI') && line.contains('::')) {
      // 只是提示：Coin<T> 的 T 必须是真实类型
      issues.add(MoveIssue(line: i + 1, messageKey: 'error.moveLintGenericCheck', isError: false));
    }
  }

  final stats = <String, int>{
    '行数': lines.length,
    '模块': RegExp(r'\bmodule\b').allMatches(source).length,
    '结构体': RegExp(r'\bstruct\b').allMatches(source).length,
    '函数': RegExp(r'\bfun\b').allMatches(source).length,
    'entry': RegExp(r'\bentry\b').allMatches(source).length,
  };
  issues.sort((a, b) => a.line.compareTo(b.line));
  return MoveLintResult(issues: issues, stats: stats);
}
