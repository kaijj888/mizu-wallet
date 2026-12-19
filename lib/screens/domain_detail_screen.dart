import 'package:flutter/material.dart';
import 'package:sui_dart/sui.dart' show Transaction;

import '../core/models.dart';
import '../core/sui_address.dart';
import '../core/suins.dart';
import '../core/suins_domain.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/sheets.dart';
import '../widgets/sign_auth.dart';
import 'detail_screen.dart';
import 'domain_register_screen.dart';

/// 单个域名的管理页。
///
/// 三件事都直接写链，全部走 `controller.executeTransaction`
/// （和转账同一条签名链路，多签 / 观察钱包会被统一拦下）：
/// - 改解析地址 `controller::set_target_address`
/// - 设 / 取消主域名 `controller::{set,unset}_reverse_lookup`
/// - 作为 NFT 转走 `transferObjects`
class DomainDetailScreen extends StatefulWidget {
  const DomainDetailScreen({
    super.key,
    required this.controller,
    required this.domain,
    this.selfAddress,
  });
  final WalletController controller;
  final SuiNsDomain domain;

  /// 当前签名地址；不传就用钱包地址（预览 / 测试可注入）。
  final String? selfAddress;

  @override
  State<DomainDetailScreen> createState() => _DomainDetailScreenState();
}

class _DomainDetailScreenState extends State<DomainDetailScreen> {
  late String? target = widget.domain.target;
  String? primaryName;
  bool busy = false;

  String get _name => widget.domain.name;
  String get _self => widget.selfAddress ?? widget.controller.address ?? '';

  @override
  void initState() {
    super.initState();
    _loadPrimary();
  }

  Future<void> _loadPrimary() async {
    final name = await SuiNs.reverse(_self, network: widget.controller.network);
    if (!mounted) return;
    setState(() => primaryName = name);
  }

  Future<void> _refreshTarget() async {
    final result = await SuiNs.resolve(_name, network: widget.controller.network, forceRefresh: true);
    if (!mounted) return;
    setState(() => target = result.isOk ? result.address : null);
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  /// 统一的「确认 → 验身份 → 上链 → 刷新」流程。
  Future<void> _run({
    required Widget Function(BuildContext) confirmBuilder,
    required Transaction Function() build,
    required String doneMessage,
  }) async {
    if (busy) return;
    final confirmed = await showLiquidSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.fromLTRB(22, 0, 22, MediaQuery.of(sheetContext).viewInsets.bottom + 24),
        child: confirmBuilder(sheetContext),
      ),
    );
    if (confirmed != true || !mounted) return;

    final password = await SignAuth.ask(
      context,
      widget.controller,
      title: context.tr('domain.signTitle'),
      subtitle: _name,
      confirmLabel: context.tr('common.confirm'),
    );
    if (password == null || password.isEmpty || !mounted) return;

    setState(() => busy = true);
    try {
      await widget.controller.executeTransaction(build(), password: password);
      if (!mounted) return;
      _toast(doneMessage);
      await _refreshTarget();
      await _loadPrimary();
    } catch (exception) {
      if (mounted) _toast('${context.tr('common.failed')}: $exception');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// 输入框：接受 0x 地址或 `xxx.sui`（后者当场解析）。
  Future<void> _editTarget() async {
    final controller = TextEditingController(text: target == null ? '' : shortAddress(target, head: 10, tail: 8));
    final result = await showLiquidSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) {
        var checking = false;
        String? error;
        return StatefulBuilder(
          builder: (context, setSheetState) => Padding(
            padding: EdgeInsets.fromLTRB(22, 0, 22, MediaQuery.of(sheetContext).viewInsets.bottom + 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(context.tr('domain.target'), style: sheetContext.text.headlineSmall?.copyWith(fontWeight: FontWeight.w900)),
                const SizedBox(height: 6),
                Text(
                  context.tr('domain.targetHint'),
                  style: TextStyle(fontSize: 12.5, height: 1.45, color: sheetContext.colors.onSurfaceVariant),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: controller,
                  autocorrect: false,
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
                  decoration: InputDecoration(
                    hintText: context.tr('domain.enterAddress'),
                    prefixIcon: const Icon(Icons.person_outline_rounded),
                    errorText: error,
                    errorStyle: const TextStyle(fontSize: 11),
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: checking
                      ? null
                      : () async {
                          final raw = controller.text.trim();
                          setSheetState(() {
                            checking = true;
                            error = null;
                          });
                          String? resolved;
                          if (raw.isEmpty) {
                            resolved = '';
                          } else if (normalizeSuiAddress(raw) != null) {
                            resolved = normalizeSuiAddress(raw);
                          } else if (SuiNs.looksLikeName(raw)) {
                            final lookup = await SuiNs.resolve(raw, network: widget.controller.network);
                            if (lookup.isOk) resolved = lookup.address;
                          }
                          if (!sheetContext.mounted) return;
                          if (resolved == null) {
                            setSheetState(() {
                              checking = false;
                              error = context.tr('domain.invalidTarget');
                            });
                            return;
                          }
                          Navigator.pop(sheetContext, resolved);
                        },
                  style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 52)),
                  child: checking
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(context.tr('common.confirm')),
                ),
                const SizedBox(height: 6),
                Center(
                  child: TextButton(
                    onPressed: () => Navigator.pop(sheetContext, ''),
                    child: Text(context.tr('domain.clearTarget')),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    controller.dispose();
    if (result == null || !mounted) return;
    final clearing = result.isEmpty;
    await _run(
      confirmBuilder: (sheetContext) => _confirmBlock(
        sheetContext,
        title: clearing ? context.tr('domain.clearTarget') : context.tr('domain.confirmSetTarget'),
        body: clearing ? context.tr('domain.confirmClearTarget') : _name,
        extra: clearing ? null : result,
      ),
      build: () => SuiNsRegistry.setTargetAddress(
        nftId: widget.domain.nftId,
        target: clearing ? null : result,
      ),
      doneMessage: context.tr(clearing ? 'domain.targetCleared' : 'domain.targetSaved'),
    );
  }

  Future<void> _setPrimary() async {
    await _run(
      confirmBuilder: (sheetContext) => _confirmBlock(
        sheetContext,
        title: context.tr('domain.setPrimary'),
        body: context.tr('domain.confirmPrimary'),
        extra: _name,
      ),
      build: () => SuiNsRegistry.claimPrimary(nftId: widget.domain.nftId, name: _name, self: _self),
      doneMessage: context.tr('domain.primarySaved'),
    );
  }

  Future<void> _clearPrimary() async {
    await _run(
      confirmBuilder: (sheetContext) => _confirmBlock(
        sheetContext,
        title: context.tr('domain.unsetPrimary'),
        body: context.tr('domain.primaryOff'),
        extra: _name,
      ),
      build: () => SuiNsRegistry.clearPrimary(),
      doneMessage: context.tr('domain.primaryCleared'),
    );
  }

  Future<void> _transfer() async {
    final controller = TextEditingController();
    final recipient = await showLiquidSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.fromLTRB(22, 0, 22, MediaQuery.of(sheetContext).viewInsets.bottom + 24),
        child: _TransferSheet(
          controller: widget.controller,
          input: controller,
          onDone: (value) => Navigator.pop(sheetContext, value),
        ),
      ),
    );
    controller.dispose();
    if (recipient == null || !mounted) return;
    await _run(
      confirmBuilder: (sheetContext) => _confirmBlock(
        sheetContext,
        title: context.tr('domain.confirmTransfer'),
        body: context.tr('domain.transferHint'),
        extra: shortAddress(recipient, head: 10, tail: 8),
      ),
      build: () => SuiNsRegistry.transfer(nftId: widget.domain.nftId, recipient: recipient),
      doneMessage: context.tr('domain.transferred'),
    );
    if (mounted) Navigator.pop(context, true);
  }

  Widget _confirmBlock(BuildContext context, {required String title, required String body, String? extra}) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w900)),
        const SizedBox(height: 8),
        Text(body, style: TextStyle(fontSize: 13, height: 1.5, color: context.colors.onSurfaceVariant)),
        if (extra != null) ...[
          const SizedBox(height: 16),
          GlassCard(
            radius: AppRadius.md,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Text(extra, style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5, height: 1.5)),
          ),
        ],
        const SizedBox(height: 18),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 52)),
          child: Text(context.tr('common.confirm')),
        ),
        const SizedBox(height: 6),
        Center(
          child: TextButton(onPressed: () => Navigator.pop(context, false), child: Text(context.tr('common.cancel'))),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final domain = widget.domain;
    final isPrimary = primaryName != null && primaryName!.toLowerCase() == _name.toLowerCase();
    final expired = domain.isExpired;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('domain.detailTitle'))),
      body: AppBackground(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(AppSpace.page, 16, AppSpace.page, 32),
            children: [
              // 头部：名字 + 到期
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _name,
                          style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900, letterSpacing: -0.6),
                        ),
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            if (isPrimary) Tag(context.tr('domain.primary'), color: tone.success),
                            if (isPrimary) const SizedBox(width: 6),
                            if (expired)
                              Tag(context.tr('domain.expired'), color: tone.danger)
                            else
                              Text(
                                '${context.tr('domain.expireAt')} · ${_date(domain.expiresAt)}',
                                style: TextStyle(fontSize: 11.5, color: tone.textFaint),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  if (busy)
                    const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.2)),
                ],
              ),
              const SizedBox(height: 20),

              // 解析地址
              GlassCard(
                radius: AppRadius.lg,
                padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          context.tr('domain.target'),
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: tone.textFaint),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: busy ? null : _editTarget,
                          style: TextButton.styleFrom(minimumSize: const Size(56, 40)),
                          child: Text(context.tr('domain.edit')),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    if (target == null)
                      Text(context.tr('domain.targetUnset'), style: TextStyle(fontSize: 13, color: tone.textFaint))
                    else
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              target!,
                              style: context.mono(12.5, color: tone.text),
                            ),
                          ),
                          CopyButton(value: target!, tooltip: context.tr('common.copy')),
                        ],
                      ),
                    const SizedBox(height: 6),
                    Text(
                      context.tr('domain.targetHint'),
                      style: TextStyle(fontSize: 11, height: 1.45, color: tone.textFaint),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 主域名
              GlassCard(
                radius: AppRadius.lg,
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.star_rounded, size: 17, color: isPrimary ? tone.warning : tone.textFaint),
                        const SizedBox(width: 7),
                        Text(context.tr('domain.primary'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                        const Spacer(),
                        // 标题已经叫「主域名」，这里不再重复贴标签；是否已启用看下方按钮与说明。

                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      isPrimary ? context.tr('domain.primaryOn') : context.tr('domain.primaryOff'),
                      style: TextStyle(fontSize: 11.5, height: 1.5, color: tone.textSoft),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: isPrimary
                          ? OutlinedButton(
                              onPressed: busy || expired ? null : _clearPrimary,
                              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 44)),
                              child: Text(context.tr('domain.unsetPrimary')),
                            )
                          : FilledButton.tonal(
                              onPressed: busy || expired ? null : _setPrimary,
                              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                              child: Text(context.tr('domain.setPrimary')),
                            ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 转让（= NFT 转移）
              GlassCard(
                radius: AppRadius.lg,
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.swap_horiz_rounded, size: 17, color: tone.danger),
                        const SizedBox(width: 7),
                        Text(context.tr('domain.transfer'), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      context.tr('domain.transferHint'),
                      style: TextStyle(fontSize: 11.5, height: 1.5, color: tone.textSoft),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: OutlinedButton(
                        onPressed: busy || expired ? null : _transfer,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 44),
                          foregroundColor: tone.danger,
                          side: BorderSide(color: tone.danger.withValues(alpha: 0.45)),
                        ),
                        child: Text(context.tr('domain.transferTo')),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // NFT 身份：证明「域名就是这枚对象」
              GlassCard(
                radius: AppRadius.lg,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: Column(
                  children: [
                    DetailRow(label: context.tr('domain.nftId'), value: shortAddress(domain.nftId, head: 10, tail: 8)),
                    const Divider(height: 14),
                    DetailRow(label: context.tr('domain.expireAt'), value: _date(domain.expiresAt)),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 4,
                children: [
                  TextButton.icon(
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => DomainRegisterScreen(
                            controller: widget.controller,
                            initialQuery: _name,
                            renew: true,
                          ),
                        ),
                      );
                      if (mounted) _refreshTarget();
                    },
                    icon: const Icon(Icons.autorenew_rounded, size: 16),
                    label: Text(context.tr('domain.renew.entry')),
                  ),
                  TextButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => DetailScreen(
                          controller: widget.controller,
                          kind: DetailKind.object,
                          value: domain.nftId,
                        ),
                      ),
                    ),
                    icon: const Icon(Icons.open_in_new_rounded, size: 16),
                    label: Text(context.tr('domain.viewOnChain')),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _date(DateTime? value) {
    if (value == null) return '—';
    final local = value.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
  }
}

/// 转让收款人输入：支持 0x 与 `xxx.sui`，解析不出就不让提交。
class _TransferSheet extends StatefulWidget {
  const _TransferSheet({required this.controller, required this.input, required this.onDone});
  final WalletController controller;
  final TextEditingController input;
  final ValueChanged<String> onDone;

  @override
  State<_TransferSheet> createState() => _TransferSheetState();
}

class _TransferSheetState extends State<_TransferSheet> {
  bool checking = false;
  String? error;

  Future<void> _submit() async {
    final raw = widget.input.text.trim();
    setState(() {
      checking = true;
      error = null;
    });
    String? resolved;
    if (normalizeSuiAddress(raw) != null) {
      resolved = normalizeSuiAddress(raw);
    } else if (SuiNs.looksLikeName(raw)) {
      final lookup = await SuiNs.resolve(raw, network: widget.controller.network);
      if (lookup.isOk) resolved = lookup.address;
    }
    if (!mounted) return;
    if (resolved == null) {
      setState(() {
        checking = false;
        error = context.tr('domain.invalidTarget');
      });
      return;
    }
    widget.onDone(resolved);
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.tr('domain.transferTo'), style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w900)),
        const SizedBox(height: 6),
        Text(
          context.tr('domain.transferHint'),
          style: TextStyle(fontSize: 12.5, height: 1.45, color: context.colors.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: widget.input,
          autocorrect: false,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          onChanged: (_) => setState(() => error = null),
          decoration: InputDecoration(
            hintText: context.tr('domain.enterAddress'),
            prefixIcon: const Icon(Icons.person_outline_rounded),
            errorText: error,
            errorStyle: const TextStyle(fontSize: 11),
          ),
        ),
        const SizedBox(height: 14),
        FilledButton(
          onPressed: checking ? null : _submit,
          style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 52)),
          child: checking
              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
              : Text(context.tr('common.confirm')),
        ),
      ],
    );
  }
}
