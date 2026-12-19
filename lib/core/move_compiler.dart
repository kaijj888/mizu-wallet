/// 内嵌 Move 编译器。
///
/// 真编译，不是语法检查：把 Move 源码交给随包分发的 `move` 可执行文件
/// （Sui 官方 `external-crates/move` 交叉编译到 aarch64-linux-android），
/// 产出 `bytecode_modules/*.mv`，可以直接拿去发布合约。
///
/// 几个必须知道的约束：
/// 1. Android 10+ 禁止从应用数据目录执行二进制，所以可执行文件只能放在
///    APK 的 `lib/<abi>/libmovec.so`，由系统解压到 `nativeLibraryDir`；
/// 2. 无网络也能编译：Sui 框架（`Sui` + `MoveStdlib`）以源码形式随包分发，
///    `Move.toml` 用 `local` 依赖，不走 git fetch；
/// 3. 只对 arm64 打包（25MB），其它 ABI 上一律返回 [MoveCompilerAvailability.unsupported]，
///    UI 会自动退回「结构自检」。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../l10n/app_localizations.dart';

enum MoveCompilerAvailability {
  /// 可用：二进制已就位，框架源码已解压。
  ready,

  /// 当前 CPU 架构没有随包分发编译器。
  unsupported,

  /// 当前设备是 32 位架构，且本包没有携带 32 位编译器。
  ///
  /// 历史背景：Move 虚拟机运行时上游曾写死
  /// `compile_error!("This code requires a 64-bit target")`，当时 32 位确实做不到。
  /// 现在这条限制**已经被移除**：VM 内部唯一的硬阻塞是
  /// `IDENTIFIER_INTERNER_SIZE_LIMIT`（10GB 符号表上限）在 32 位下溢出 `usize`，
  /// 按指针宽度分档后（32 位取 64M）即可正常编译，
  /// 参见 tool/build_movec.sh 与 tool/patch_move_32bit.patch。
  ///
  /// 因此 Mizu 现在为 arm64-v8a / armeabi-v7a / x86_64 三种架构都内置编译器，
  /// 32 位设备装 armeabi-v7a 包即可直接编译，无需再走「电脑编译 + 粘贴字节码」。
  archUnsupported,

  /// 解压 / 定位失败（存储权限、包损坏等）。
  failed,
}

class MoveBuildError {
  const MoveBuildError({required this.code, required this.message, this.file, this.line, this.column});
  final String code;
  final String message;
  final String? file;
  final int? line;
  final int? column;

  bool get isBinary => message.contains('Unable to find module') || message.contains('Unable to resolve');
}

class MoveBuildResult {
  const MoveBuildResult({
    required this.ok,
    this.modules = const {},
    this.dependencies = const [],
    this.errors = const [],
    this.log = '',
    this.durationMs = 0,
  });

  final bool ok;

  /// 模块名 → 字节码（`.mv` 的原始内容，不含依赖模块）。
  final Map<String, List<int>> modules;

  /// 需要随包一起发布的第三方依赖模块（base64）。
  ///
  /// Sui 框架本身是链上系统包，发布时**不需要**重复上传，
  /// 所以只依赖 `Sui` / `MoveStdlib` 的合约这里是空的。
  final List<String> dependencies;
  final List<MoveBuildError> errors;
  final String log;
  final int durationMs;

  /// 主模块的 base64（发布时用第一个）。
  String? get primaryBase64 => modules.isEmpty ? null : base64Encode(modules.values.first);

  /// 全部模块的 base64，`Transaction.publish` 要的就是这个列表。
  List<String> get moduleBase64 => modules.values.map(base64Encode).toList();

  /// 字节码总大小（字节）。
  int get totalBytes => modules.values.fold<int>(0, (sum, m) => sum + m.length);

  List<String> get moduleNames => modules.keys.toList();
}

/// 编译日志里的一行错误，形如：
/// `error[EC01002]: unexpected token`
/// `  ┌─ ./sources/counter.move:16:43`
class _ErrorParser {
  static final _head = RegExp(r'^error\[([A-Z0-9]+)\]:\s*(.+)$');
  static final _spot = RegExp(r'┌─\s*(.+?):(\d+):(\d+)');

  static List<MoveBuildError> parse(String log) {
    final errors = <MoveBuildError>[];
    final lines = const LineSplitter().convert(log);
    for (var i = 0; i < lines.length; i++) {
      final head = _head.firstMatch(lines[i].trim());
      if (head == null) continue;
      String? file;
      int? line;
      int? column;
      for (var j = i + 1; j < lines.length && j < i + 3; j++) {
        final spot = _spot.firstMatch(lines[j]);
        if (spot != null) {
          file = spot.group(1);
          line = int.tryParse(spot.group(2)!);
          column = int.tryParse(spot.group(3)!);
          break;
        }
      }
      errors.add(MoveBuildError(code: head.group(1)!, message: head.group(2)!.trim(), file: file, line: line, column: column));
    }
    // 没有 `error[...]` 前缀的老式报错（例如依赖解析失败）也要抓出来。
    if (errors.isEmpty) {
      for (final line in lines) {
        final t = line.trim();
        if (t.startsWith('error:') || t.startsWith('Error:')) {
          errors.add(MoveBuildError(code: 'BUILD', message: t.replaceFirst(RegExp(r'^(error|Error):\s*'), '')));
        }
      }
    }
    return errors;
  }
}

class MoveCompiler {
  MoveCompiler._();
  static final instance = MoveCompiler._();

  static const _channel = MethodChannel('com.mizu.wallet/movec');
  static const _assetVersion = 'sui-1.0-framework-2024beta';

  MoveCompilerAvailability _availability = MoveCompilerAvailability.failed;
  String? _binary;
  String? _workRoot;
  String? _lastError;
  String? _lastErrorKey;
  Future<void>? _preparing;

  MoveCompilerAvailability get availability => _availability;
  String? get lastError => _lastError;
  bool get isReady => _availability == MoveCompilerAvailability.ready;

  /// 初始化失败的 i18n key（供 UI 层按当前语言渲染）。
  String? get lastErrorKey => _lastErrorKey;

  /// 二进制路径 / 工作目录，供「关于」页排查用。
  String? get binaryPath => _binary;
  String? get workRoot => _workRoot;

  /// 解压框架源码 + 定位二进制。可重复调用，只会真正执行一次。
  Future<void> prepare() {
    final pending = _preparing;
    if (pending != null) return pending;
    return _preparing = _prepare();
  }

  Future<void> _prepare() async {
    try {
      final paths = await _channel.invokeMapMethod<String, dynamic>('paths');
      if (paths == null) {
        _availability = MoveCompilerAvailability.failed;
        _lastErrorKey = 'error.compilerAppDir';
        _lastError = AppLocalizations.tOf(_lastErrorKey!);
        return;
      }
      final lib = paths['lib'] as String? ?? '';
      final files = paths['files'] as String? ?? '';
      final is64 = paths['is64'] as bool? ?? true;
      final abis = (paths['abis'] as List?)?.join(', ') ?? '';

      // 优先用原生侧定位的编译器路径。
      //
      // 不能只靠 `File('$lib/libmovec.so')` 猜：
      // AGP 8 默认 extractNativeLibs=false，原生库直接从 APK 加载，
      // 磁盘上**没有**这个文件 → 永远找不到 → 报「当前 CPU 架构未随包分发
      // Move 编译器」（用户在麒麟 990 = ARM64 上就是这么遇到的，
      // 架构完全正确，纯粹是打包配置问题）。
      //
      // 原生侧现在会：① 找已解压的 nativeLibraryDir ② 兜底从 APK 里抠出来。
      var binaryPath = await _channel.invokeMethod<String>('compiler');
      if (binaryPath == null || binaryPath.isEmpty) {
        // 兼容旧原生实现（测试 mock / 热更新场景）。
        final guess = File('$lib/libmovec.so');
        if (guess.existsSync()) binaryPath = guess.path;
      }

      if (binaryPath == null || binaryPath.isEmpty) {
        // 二进制没随包发。要区分两种情况，否则用户看到的提示会是错的：
        //   - is64=true  → 这个 ABI 本身就没分发编译器（打包配置问题）
        //   - is64=false → 32 位设备；Mizu 现在**有** 32 位编译器，
        //     所以只可能是用户装错了包（比如 32 位设备装了 x86_64 包）
        _availability = is64
            ? MoveCompilerAvailability.unsupported
            : MoveCompilerAvailability.archUnsupported;
        _lastErrorKey = is64
            ? 'error.compilerUnsupportedArch'
            : 'error.compilerArch32';
        _lastError = AppLocalizations.tOf(_lastErrorKey!);
        if (abis.isNotEmpty) _lastError = '$_lastError ($abis)';
        return;
      }
      _binary = binaryPath;

      final root = Directory('$files/movec');
      final stamp = File('${root.path}/.version');
      final needExtract = !stamp.existsSync() || stamp.readAsStringSync().trim() != _assetVersion;
      if (needExtract) {
        if (root.existsSync()) root.deleteSync(recursive: true);
        root.createSync(recursive: true);
        await _extract('assets/move/move-stdlib', '${root.path}/move-stdlib');
        await _extract('assets/move/sui-framework', '${root.path}/sui-framework');
        stamp.writeAsStringSync(_assetVersion);
      }
      _workRoot = root.path;
      _availability = MoveCompilerAvailability.ready;
      _lastError = null;
      _lastErrorKey = null;
    } catch (exception) {
      _availability = MoveCompilerAvailability.failed;
      _lastError = exception.toString();
    }
  }

  /// Flutter 的 asset 目录是扁平列表，这里按前缀还原成真实目录树。
  Future<void> _extract(String assetDir, String targetDir) async {
    final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
    final assets = manifest.listAssets().where((a) => a.startsWith('$assetDir/')).toList();
    for (final asset in assets) {
      final relative = asset.substring(assetDir.length + 1);
      final file = File('$targetDir/$relative');
      file.parent.createSync(recursive: true);
      final bytes = await rootBundle.load(asset);
      file.writeAsBytesSync(bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
    }
  }

  /// 取 `module <别名>::<模块名>` 里的别名，拿不到就退回 `mizu`。
  static String _addressAliasOf(String source) {
    final match = RegExp(r'^\s*(?:public\s+)?module\s+([A-Za-z_][\w]*)::', multiLine: true).firstMatch(source);
    return match?.group(1) ?? 'mizu';
  }

  /// 编译一个模块。`moduleName` 决定 `sources/<name>.move` 的文件名。
  Future<MoveBuildResult> compile({required String source, String moduleName = 'contract'}) async {
    await prepare();
    if (!isReady) {
      return MoveBuildResult(ok: false, log: _lastError ?? AppLocalizations.tOf('error.compilerUnavailable'));
    }
    final started = DateTime.now();
    final pkg = Directory('$_workRoot/pkg');
    try {
      if (pkg.existsSync()) pkg.deleteSync(recursive: true);
      Directory('${pkg.path}/sources').createSync(recursive: true);
      // 模块声明的地址别名必须写进 [addresses]，否则报
      // `address with no value`。别名由源码决定（mizu_nft / mizu_coin / …）。
      final alias = _addressAliasOf(source);
      File('${pkg.path}/Move.toml').writeAsStringSync('''
[package]
name = "mizu_contract"
edition = "2024.beta"

[dependencies]
Sui = { local = "../sui-framework" }

[addresses]
$alias = "0x0"
''');
      File('${pkg.path}/sources/$moduleName.move').writeAsStringSync(source);

      final result = await Process.run(
        _binary!,
        ['build', '--path', pkg.path],
        workingDirectory: _workRoot,
        environment: {
          'HOME': _workRoot!,
          'TMPDIR': '$_workRoot/tmp',
          // 关键：不联网、不 fetch git 依赖，全部走本地路径。
          'RUST_BACKTRACE': '0',
        },
      );
      final log = '${result.stdout}\n${result.stderr}'.trim();
      final elapsed = DateTime.now().difference(started).inMilliseconds;

      final modules = <String, List<int>>{};
      final moduleDir = Directory('${pkg.path}/build/mizu_contract/bytecode_modules');
      if (moduleDir.existsSync()) {
        for (final entity in moduleDir.listSync()) {
          if (entity is! File || !entity.path.endsWith('.mv')) continue;
          final name = entity.uri.pathSegments.last.replaceAll('.mv', '');
          modules[name] = entity.readAsBytesSync();
        }
      }
      // 第三方依赖的模块字节码要一起发布；框架是系统包，不在这里。
      final dependencies = <String>[];
      final dependencyDir = Directory('${moduleDir.path}/dependencies');
      if (dependencyDir.existsSync()) {
        for (final entity in dependencyDir.listSync()) {
          if (entity is! File || !entity.path.endsWith('.mv')) continue;
          dependencies.add(base64Encode(entity.readAsBytesSync()));
        }
      }
      final ok = result.exitCode == 0 && modules.isNotEmpty;
      return MoveBuildResult(
        ok: ok,
        modules: modules,
        dependencies: dependencies,
        errors: ok ? const [] : _ErrorParser.parse(log),
        log: log,
        durationMs: elapsed,
      );
    } catch (exception) {
      return MoveBuildResult(
        ok: false,
        log: exception.toString(),
        errors: [MoveBuildError(code: 'RUNTIME', message: exception.toString())],
        durationMs: DateTime.now().difference(started).inMilliseconds,
      );
    }
  }
}
