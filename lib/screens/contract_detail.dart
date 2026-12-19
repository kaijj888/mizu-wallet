import '../widgets/sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/sui_api.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/sign_auth.dart';

/// 合约详情：读链上的模块 / 函数，并提供调用表单。
class PackageDetailScreen extends StatefulWidget {
  const PackageDetailScreen({super.key, required this.controller, required this.package});
  final WalletController controller;
  final ContractPackage package;

  @override
  State<PackageDetailScreen> createState() => _PackageDetailScreenState();
}

class _PackageDetailScreenState extends State<PackageDetailScreen> {
  ContractPackage? loaded;
  bool loading = true;
  String? error;
  String? lastDigest;

  @override
  void initState() {
    super.initState();
    loaded = widget.package.signatures.isEmpty ? null : widget.package;
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final package = await SuiApi.instance.movePackage(widget.package.id, network: widget.controller.network);
      if (!mounted) return;
      setState(() {
        loaded = package;
        loading = false;
        if (package == null) error = '链上没有找到这个包';
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = exception.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final package = loaded ?? widget.package;
    final functions = package.callableFunctions;
    return Scaffold(
      appBar: AppBar(title: Text(package.displayName)),
      body: AppBackground(
        child: SafeArea(
          top: false,
          child: loading
              ? const LoadingView()
              : ListView(
                  padding: const EdgeInsets.fromLTRB(AppSpace.page, 4, AppSpace.page, 36),
                  children: [
                    GlassCard(
                      radius: AppRadius.lg,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 40,
                                height: 40,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: tone.accent.withValues(alpha: 0.10),
                                  borderRadius: BorderRadius.circular(AppRadius.sm),
                                ),
                                child: Icon(Icons.memory_rounded, size: 20, color: tone.accent),
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('Move Package', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900)),
                                    const SizedBox(height: 3),
                                    Text('${package.modules.length} 个模块 · ${functions.length} 个可调用函数', style: TextStyle(fontSize: 11, color: tone.textFaint)),
                                  ],
                                ),
                              ),
                              CopyButton(value: package.id),
                            ],
                          ),
                          const SizedBox(height: 12),
                          SelectableText(package.id, style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5, height: 1.5)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    if (error != null) ...[
                      GlassCard(
                        radius: AppRadius.md,
                        child: Text(error!, style: TextStyle(fontSize: 12, color: tone.textSoft, height: 1.5)),
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (lastDigest != null) ...[
                      GlassCard(
                        radius: AppRadius.md,
                        child: Row(
                          children: [
                            Icon(Icons.check_circle_rounded, size: 16, color: context.tone.success),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text('调用已上链', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
                                  const SizedBox(height: 3),
                                  SelectableText(lastDigest!, style: TextStyle(fontFamily: 'monospace', fontSize: 10.5, color: tone.textFaint)),
                                ],
                              ),
                            ),
                            CopyButton(value: lastDigest!),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                    ],
                    SectionTitle('模块与函数'),
                    const SizedBox(height: 10),
                    if (functions.isEmpty)
                      GlassCard(
                        radius: AppRadius.md,
                        child: Text(
                          '这个包没有公开的入口函数（可能只包含库代码）。',
                          style: TextStyle(fontSize: 12, color: tone.textFaint),
                        ),
                      )
                    else
                      for (final entry in _grouped(package).entries) ...[
                        Text(entry.key, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: tone.textSoft, fontFamily: 'monospace')),
                        const SizedBox(height: 6),
                        for (final function in entry.value)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: _functionTile(package, entry.key, function),
                          ),
                        const SizedBox(height: 10),
                      ],
                  ],
                ),
        ),
      ),
    );
  }

  Map<String, List<String>> _grouped(ContractPackage package) {
    final result = <String, List<String>>{};
    for (final key in package.callableFunctions) {
      final parts = key.split('::');
      result.putIfAbsent(parts[0], () => []).add(parts[1]);
    }
    return result;
  }

  Widget _functionTile(ContractPackage package, String module, String function) {
    final tone = context.tone;
    final params = package.signatures['$module::$function'] ?? const [];
    final visible = params.where((p) => !p.isContext).toList();
    return GlassCard(
      radius: AppRadius.md,
      padding: const EdgeInsets.fromLTRB(13, 11, 8, 11),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(function, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, fontFamily: 'monospace')),
                const SizedBox(height: 3),
                Text(
                  visible.isEmpty ? '无参数' : visible.map((p) => '${p.type}${p.mutable ? ' (mut)' : ''}').join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10.5, color: tone.textFaint, height: 1.45),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => _openCall(module, function, visible),
            child: const Text('调用'),
          ),
        ],
      ),
    );
  }

  Future<void> _openCall(String module, String function, List<MoveFunctionSignature> params) async {
    final args = await showLiquidSheet<List<MoveCallArg>>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => _CallSheet(
        controller: widget.controller,
        module: module,
        function: function,
        params: params,
      ),
    );
    if (args == null || !mounted) return;
    final password = await SignAuth.ask(
      context,
      widget.controller,
      title: '输入支付密码',
      subtitle: '调用 $module::$function 需要签名并支付 gas',
      confirmLabel: '确认调用',
    );
    if (password == null || password.isEmpty || !mounted) return;
    try {
      final digest = await widget.controller.callMoveFunction(
        packageId: widget.package.id,
        module: module,
        function: function,
        args: args,
        password: password,
      );
      if (!mounted) return;
      setState(() => lastDigest = digest);
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('调用成功：${shortAddress(digest)}')));
    } catch (exception) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(exception.toString())));
    }
  }
}

class _CallSheet extends StatefulWidget {
  const _CallSheet({required this.controller, required this.module, required this.function, required this.params});
  final WalletController controller;
  final String module;
  final String function;
  final List<MoveFunctionSignature> params;

  @override
  State<_CallSheet> createState() => _CallSheetState();
}

class _CallSheetState extends State<_CallSheet> {
  late final List<TextEditingController> controllers = List.generate(
    widget.params.length,
    (index) {
      final param = widget.params[index];
      if (param.kind == MoveParamKind.number) return TextEditingController(text: '0');
      if (param.kind == MoveParamKind.bool) return TextEditingController(text: 'true');
      return TextEditingController();
    },
  );

  @override
  void dispose() {
    for (final controller in controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  MoveArgKind _kindOf(MoveFunctionSignature param) => switch (param.kind) {
        MoveParamKind.number => MoveArgKind.number,
        MoveParamKind.bool => MoveArgKind.boolean,
        MoveParamKind.address => MoveArgKind.address,
        MoveParamKind.bytes => MoveArgKind.bytes,
        MoveParamKind.objectId => MoveArgKind.object,
        MoveParamKind.typeContext => MoveArgKind.bytes,
      };

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${widget.module}::${widget.function}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, fontFamily: 'monospace')),
          const SizedBox(height: 4),
          Text(
            '按链上函数签名自动生成表单。对象类参数填对象 ID，字符串类参数直接输入文本。',
            style: TextStyle(fontSize: 11.5, color: tone.textFaint, height: 1.5),
          ),
          const SizedBox(height: 16),
          if (widget.params.isEmpty)
            Text('这个函数不需要参数。', style: TextStyle(fontSize: 12.5, color: tone.textSoft))
          else
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  children: [
                    for (var i = 0; i < widget.params.length; i++) ...[
                      Row(
                        children: [
                          Expanded(child: Text(widget.params[i].type, style: TextStyle(fontSize: 11.5, color: tone.textSoft, fontFamily: 'monospace'))),
                          if (widget.params[i].kind == MoveParamKind.objectId)
                            Text('对象 ID', style: TextStyle(fontSize: 10, color: tone.textFaint)),
                        ],
                      ),
                      const SizedBox(height: 5),
                      TextField(
                        controller: controllers[i],
                        autocorrect: false,
                        maxLines: widget.params[i].kind == MoveParamKind.bytes ? 3 : 1,
                        minLines: 1,
                        style: const TextStyle(fontSize: 12.5, fontFamily: 'monospace'),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: switch (widget.params[i].kind) {
                            MoveParamKind.objectId => '0x…',
                            MoveParamKind.number => '0',
                            MoveParamKind.bool => 'true / false',
                            MoveParamKind.address => '0x…（收款地址）',
                            _ => '文本内容',
                          },
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                      const SizedBox(height: 12),
                    ],
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () {
              final args = <MoveCallArg>[];
              for (var i = 0; i < widget.params.length; i++) {
                final text = controllers[i].text.trim();
                if (text.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('第 ${i + 1} 个参数不能为空')));
                  return;
                }
                args.add(MoveCallArg(_kindOf(widget.params[i]), text, scalarType: widget.params[i].type));
              }
              Navigator.pop(context, args);
            },
            style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 50)),
            child: const Text('下一步：签名'),
          ),
        ],
      ),
    );
  }
}
