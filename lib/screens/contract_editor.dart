import '../widgets/sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/contracts.dart';
import '../core/gas_estimate.dart';
import '../core/move_compiler.dart';
import '../core/models.dart';
import '../core/move_lint.dart';
import '../core/sui_api.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/publish_sheet.dart';
import '../widgets/sign_auth.dart';

/// 合约工坊 · 自由编辑。
///
/// 这是「完全自主」那一条的落点：不选模板也能写完整的 Move 源码，
/// 在手机上调内置编译器编译出 `.mv` 字节码，再直接签名发布到链上，
/// 全程不需要电脑、不需要 CLI、不需要把字节码复制粘贴回去。
class ContractEditorScreen extends StatefulWidget {
  const ContractEditorScreen({
    super.key,
    required this.controller,
    this.initialSource,
    this.templateName,
  });

  final WalletController controller;
  final String? initialSource;

  /// 从模板进入时带上模板名，标题栏显示「基于模板名编辑」，
  /// 让用户知道自己的起点。
  final String? templateName;

  @override
  State<ContractEditorScreen> createState() => _ContractEditorScreenState();
}

class _ContractEditorScreenState extends State<ContractEditorScreen> {
  late final TextEditingController _source = TextEditingController(text: widget.initialSource ?? _starter);
  late final TextEditingController _module = TextEditingController(text: _moduleOf(widget.initialSource ?? _starter));

  MoveBuildResult? _build;
  MoveLintResult? _lint;
  bool _compiling = false;
  bool _publishing = false;
  String? _packageId;
  String? _digest;
  bool _panelOpen = true;

  /// 新建时的起手模板：一个能直接编译的计数器。
  static const _starter = '''
module mizu::counter {
    use sui::object::{Self, UID};
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};

    public struct Counter has key {
        id: UID,
        value: u64,
    }

    fun init(ctx: &mut TxContext) {
        transfer::share_object(Counter { id: object::new(ctx), value: 0 });
    }

    entry fun increment(counter: &mut Counter, _ctx: &mut TxContext) {
        counter.value = counter.value + 1;
    }

    public fun value(counter: &Counter): u64 { counter.value }
}
''';

  static String _moduleOf(String source) {
    final match = RegExp(r'^\s*(?:public\s+)?module\s+\w+::(\w+)', multiLine: true).firstMatch(source);
    return match?.group(1) ?? 'contract';
  }

  @override
  void dispose() {
    _source.dispose();
    _module.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Scaffold(
      backgroundColor: tone.isDark ? AppColors.codeBg : tone.bg,
      appBar: AppBar(
        title: Text(
          widget.templateName == null
              ? context.tr('editor.title')
              : context.trArgs('editor.titleFromTemplate', {'name': widget.templateName!}),
        ),
        actions: [
          IconButton(
            tooltip: context.tr('editor.insertSnippet'),
            onPressed: _showSnippets,
            icon: const Icon(Icons.code_rounded),
          ),
          IconButton(
            tooltip: context.tr('editor.clear'),
            onPressed: _confirmClear,
            icon: const Icon(Icons.delete_outline_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            _toolbar(context),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
                child: TextField(
                  controller: _source,
                  expands: true,
                  maxLines: null,
                  minLines: null,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.multiline,
                  textAlignVertical: TextAlignVertical.top,
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    height: 1.6,
                    color: tone.isDark ? const Color(0xFFD6E2F0) : const Color(0xFF16202E),
                  ),
                  cursorColor: tone.isDark ? AppColors.codeKeyword : AppColors.suiBlueDeep,
                  decoration: const InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(vertical: 10),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
            ),
            if (_panelOpen) _resultPanel(context),
            _actionBar(context),
          ],
        ),
      ),
    );
  }

  Widget _toolbar(BuildContext context) {
    final tone = context.tone;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 8),
      decoration: BoxDecoration(
        color: tone.surface,
        border: Border(bottom: BorderSide(color: tone.line.withValues(alpha: 0.6))),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 150,
            child: TextField(
              controller: _module,
              autocorrect: false,
              style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
              decoration: InputDecoration(
                isDense: true,
                hintText: context.tr('editor.moduleHint'),
                prefixIcon: Icon(Icons.tag_rounded, size: 15),
                prefixIconConstraints: BoxConstraints(minWidth: 30, minHeight: 30),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(
                  context.trArgs('editor.charCount', {
                    'count': '${_source.text.length}',
                  }),
                  style: TextStyle(fontSize: 10.5, color: tone.textFaint),
                ),
                const SizedBox(width: 10),
                InkWell(
                  onTap: () => setState(() => _panelOpen = !_panelOpen),
                  borderRadius: BorderRadius.circular(AppRadius.xs),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _panelOpen ? Icons.keyboard_arrow_down_rounded : Icons.keyboard_arrow_up_rounded,
                          size: 15,
                          color: tone.textSoft,
                        ),
                        Text(context.tr('editor.result'), style: TextStyle(fontSize: 11, color: tone.textSoft)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _resultPanel(BuildContext context) {
    final tone = context.tone;
    final build = _build;
    final lint = _lint;
    return Container(
      constraints: const BoxConstraints(maxHeight: 210),
      width: double.infinity,
      decoration: BoxDecoration(
        color: tone.codeSurface,
        border: Border(top: BorderSide(color: tone.line.withValues(alpha: 0.6))),
      ),
      child: Scrollbar(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (build == null && lint == null && _packageId == null)
                Text(
                  context.tr('editor.noResult'),
                  style: TextStyle(fontSize: 11.5, color: tone.textFaint),
                ),
              if (_packageId != null) ...[
                PublishReceipt(
                  packageId: _packageId!,
                  digest: _digest,
                  note: context.tr('editor.publishedNote'),
                ),
              ],
              if (build != null && build.ok) ...[
                Row(
                  children: [
                    Icon(Icons.check_circle_rounded, size: 15, color: tone.success),
                    const SizedBox(width: 6),
                    Text(
                      context.trArgs('editor.buildOk', {
                        'modules': build.moduleNames.join(' · '),
                      }),
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: tone.success),
                    ),
                    const Spacer(),
                    Text('${build.durationMs} ms', style: TextStyle(fontSize: 10.5, color: tone.textFaint)),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  build.dependencies.isEmpty
                      ? context.trArgs('editor.bytecode', {
                          'size': (build.totalBytes / 1024).toStringAsFixed(1),
                        })
                      : context.trArgs('editor.bytecodeDeps', {
                          'size': (build.totalBytes / 1024).toStringAsFixed(1),
                          'count': '${build.dependencies.length}',
                        }),
                  style: TextStyle(fontSize: 11, color: tone.textFaint),
                ),
              ],
              if (build != null && !build.ok) ...[
                Row(
                  children: [
                    Icon(Icons.error_outline_rounded, size: 15, color: tone.danger),
                    const SizedBox(width: 6),
                    Text(
                      context.tr('editor.buildFailed'),
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: tone.danger),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (build.errors.isEmpty)
                  Text(build.log, style: TextStyle(fontSize: 11, height: 1.5, fontFamily: 'monospace', color: tone.isDark ? AppColors.codePlain : const Color(0xFF3A4658)))
                else
                  for (final error in build.errors.take(6))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 5),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${error.code} · ${error.message}', style: const TextStyle(fontSize: 11.5, height: 1.4)),
                          if (error.line != null)
                            Text('${error.file ?? ''}:${error.line}:${error.column ?? 0}', style: TextStyle(fontSize: 10.5, fontFamily: 'monospace', color: tone.isDark ? AppColors.codeComment : const Color(0xFF7A879A))),
                        ],
                      ),
                    ),
              ],
              if (lint != null && !lint.isClean) ...[
                const SizedBox(height: 8),
                for (final issue in lint.issues.take(4))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text(
                      issue.line > 0
                          ? context.trArgs('editor.issueLine', {
                              'line': '${issue.line}',
                              'message': issue.message,
                            })
                          : issue.message,
                      style: TextStyle(fontSize: 11, color: issue.isError ? tone.danger : tone.warning, height: 1.4),
                    ),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _actionBar(BuildContext context) {
    final tone = context.tone;
    final canPublish = _build?.ok == true && _packageId == null;
    return Container(
      padding: EdgeInsets.fromLTRB(12, 10, 12, 10 + MediaQuery.of(context).padding.bottom * 0.2),
      decoration: BoxDecoration(
        color: tone.surface,
        border: Border(top: BorderSide(color: tone.line.withValues(alpha: 0.7))),
      ),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _compiling ? null : _compile,
              icon: _compiling
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.play_circle_outline_rounded, size: 16),
              label: Text(_compiling ? context.tr('editor.compiling') : context.tr('editor.compile')),
              style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 46)),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton.icon(
              onPressed: canPublish && !_publishing ? _publish : null,
              icon: _publishing
                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.rocket_launch_rounded, size: 16),
              label: Text(_publishing ? context.tr('editor.publishing') : context.tr('editor.publish')),
              style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 46)),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _compile() async {
    HapticFeedback.selectionClick();
    setState(() {
      _compiling = true;
      _build = null;
      _lint = null;
      _packageId = null;
      _panelOpen = true;
    });
    final compiler = MoveCompiler.instance;
    await compiler.prepare();
    if (!mounted) return;
    if (!compiler.isReady) {
      setState(() {
        _compiling = false;
        _lint = lintMoveSource(_source.text);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            compiler.availability == MoveCompilerAvailability.unsupported
                ? context.tr('editor.compilerUnsupportedArch')
                : context.trArgs('editor.compilerInitFailed', {
                    'reason': compiler.lastError ?? context.tr('editor.unknownReason'),
                  }),
          ),
        ),
      );
      return;
    }
    final result = await compiler.compile(
      source: _source.text,
      moduleName: _module.text.trim().isEmpty ? 'contract' : _module.text.trim(),
    );
    if (!mounted) return;
    setState(() {
      _compiling = false;
      _build = result;
      _lint = result.ok ? null : lintMoveSource(_source.text);
    });
    HapticFeedback.mediumImpact();
  }

  Future<void> _publish() async {
    final build = _build;
    if (build == null || !build.ok) return;
    HapticFeedback.selectionClick();

    // gas 预算：按链上真实 publish 交易估算，默认填进弹窗，用户仍可改。
    final estimate = await GasEstimator.instance.estimate(signature: 'publish');
    if (!mounted) return;
    final budget = await showLiquidSheet<BigInt>(
      context: context,
      isScrollControlled: true,
      builder: (_) => PublishSheet(
        moduleNames: build.moduleNames,
        totalBytes: build.totalBytes,
        dependencyCount: build.dependencies.length,
        gasSui: (estimate.budgetMist / 1e9).toStringAsFixed(4),
        gasEstimateNote: estimate.sampleSize > 0
            ? context.trArgs('swap.gasBudgetFromChain', {
                'amount': formatGasBudget(estimate.budgetMist),
                'samples': '${estimate.sampleSize}',
              })
            : context.trArgs('swap.gasBudgetFallback', {
                'amount': formatGasBudget(estimate.budgetMist),
              }),
      ),
    );
    if (budget == null || !mounted) return;

    final password = await SignAuth.ask(
      context,
      widget.controller,
      title: context.tr('editor.passwordTitle'),
      subtitle: context.tr('editor.passwordSubtitle'),
      confirmLabel: context.tr('editor.confirmPublish'),
    );
    if (password == null || password.isEmpty || !mounted) return;

    setState(() => _publishing = true);
    try {
      final digest = await widget.controller.publishMovePackage(
        modules: build.moduleBase64,
        dependencies: build.dependencies,
        password: password,
        gasBudget: budget,
      );
      if (!mounted) return;
      String? packageId;
      try {
        packageId = await SuiApi.instance.publishedPackageId(digest, network: widget.controller.network);
      } catch (_) {
        packageId = null;
      }
      if (!mounted) return;
      setState(() {
        _publishing = false;
        _digest = digest;
        _packageId = packageId ?? context.tr('editor.onChainPending');
        _panelOpen = true;
      });
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.trArgs('editor.publishOk', {
              'id': shortAddress(packageId ?? digest),
            }),
          ),
        ),
      );
    } catch (exception) {
      if (!mounted) return;
      setState(() => _publishing = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(exception.toString())));
    }
  }

  /// 常用片段：写合约时最常忘的几行。
  void _showSnippets() {
    final snippets = <String, String>{
      context.tr('editor.snippetSharedObject'):
          'public fun share<T: key>(obj: T) { transfer::public_share_object(obj); }',
      'transfer': 'transfer::public_transfer(obj, recipient);',
      'UID': 'id: UID,',
      'Coin': 'coin: Coin<MODULE>',
    };
    showLiquidSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 6),
              child: Text(
                context.tr('editor.snippetTitle'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ),
            for (final entry in snippets.entries)
              ListTile(
                dense: true,
                title: Text(entry.key, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                subtitle: Text(entry.value, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
                onTap: () {
                  _source.text = '${_source.text.trimRight()}\n    ${entry.value}\n';
                  Navigator.pop(sheetContext);
                  setState(() {});
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmClear() async {
    if (_source.text.trim().isEmpty) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('editor.clearTitle')),
        content: Text(context.tr('editor.clearHint')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(context.tr('common.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(context.tr('editor.clear')),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() {
      _source.clear();
      _build = null;
      _lint = null;
      _packageId = null;
    });
  }
}

/// 模板详情页「发布」用到的回执（与编辑器共用同一套视觉）。
class ContractPublishReceipt extends StatelessWidget {
  const ContractPublishReceipt({super.key, required this.packageId, this.digest});
  final String packageId;
  final String? digest;

  @override
  Widget build(BuildContext context) => PublishReceipt(packageId: packageId, digest: digest);
}

/// 供外部（合约工坊首页）快速取一个模板的源码作为编辑器起手内容。
String editorStarterFor(MoveTemplate template) => ContractTemplates.source(template);
