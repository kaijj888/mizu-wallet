import '../widgets/sheets.dart';
import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/multisig.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../core/currency.dart';
import '../core/price_service.dart';
import '../core/sui_api.dart';
import '../widgets/common.dart';
import '../widgets/wallet_avatar.dart';
import 'multisig_screen.dart';

/// 钱包切换抽屉：支持重命名、滑动删除（三道防线）、切换多签。
/// 点击当前钱包不做任何操作（不会重复弹密码）。
class WalletsSheet extends StatelessWidget {
  const WalletsSheet({super.key, required this.controller, required this.onChanged});
  final WalletController controller;
  final VoidCallback onChanged;

  static Future<void> show(BuildContext context, WalletController controller, {VoidCallback? onChanged}) {
    return showLiquidSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => WalletsSheet(controller: controller, onChanged: onChanged ?? () {}),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 必须监听 controller：删除钱包后 controller.notifyListeners 触发，
    // 若不重建，已删除的钱包会仍留在列表里，点它会切到不存在的地址。
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final wallets = controller.wallets;
        final multisig = controller.multisigAccounts;
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(context.tr('wallets.title'), style: context.text.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
                const SizedBox(height: 4),
                Text(context.tr('wallets.deleteSwipe'), style: TextStyle(fontSize: 12, color: context.colors.onSurfaceVariant)),
                const SizedBox(height: 14),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final wallet in wallets) _walletTile(context, wallet),
                      if (multisig.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(context.tr('ms.title'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: context.colors.onSurfaceVariant)),
                        const SizedBox(height: 6),
                        for (final account in multisig) _multisigTile(context, account),
                      ],
                      if (controller.watchAddress != null) _watchTile(context),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: () {
                      // 先取 Navigator 再 pop：pop 之后原 context 即将销毁。
                      final navigator = Navigator.of(context);
                      navigator.pop();
                      navigator.push(MaterialPageRoute(builder: (_) => MultisigScreen(controller: controller)));
                    },
                    icon: const Icon(Icons.group_add_outlined),
                    label: Text(context.tr('ms.title')),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _walletTile(BuildContext context, dynamic wallet) {
    final isCurrent = wallet.address == controller.address;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Dismissible(
        key: ValueKey('wallet_${wallet.address}'),
        direction: DismissDirection.endToStart,
        confirmDismiss: (_) async {
          final ok = await DeleteWalletFlow.run(context, controller, wallet.address, wallet.name);
          if (ok) onChanged();
          return false; // 三道防线流程自行处理，不真的滑动移除
        },
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 20),
          decoration: BoxDecoration(color: context.tone.danger, borderRadius: BorderRadius.circular(18)),
          child: const Icon(Icons.delete_outline_rounded, color: Colors.white),
        ),
        child: GlassCard(
          radius: 18,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          onTap: isCurrent
              ? () {} // 当前钱包：点击不触发任何动作
              : () {
                  Navigator.pop(context);
                  controller.switchWallet(wallet.address);
                  onChanged();
                },
          child: Row(
            children: [
              WalletAvatar(seed: wallet.address, size: 40),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(child: Text(wallet.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800))),
                        if (isCurrent) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: context.colors.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(context.tr('wallets.currentTag'), style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: context.colors.primary)),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            shortAddress(wallet.address),
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11, fontFamily: 'monospace', color: context.colors.onSurfaceVariant),
                          ),
                        ),
                        const SizedBox(width: 6),
                        _WalletBalance(controller: controller, address: wallet.address),
                      ],
                    ),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.edit_outlined, size: 19),
                tooltip: context.tr('wallets.rename'),
                onPressed: () => _rename(context, wallet.address, wallet.name),
              ),
              if (isCurrent) Icon(Icons.check_circle_rounded, color: context.colors.primary, size: 19),
            ],
          ),
        ),
      ),
    );
  }

  Widget _multisigTile(BuildContext context, MultisigAccount account) {
    final isCurrent = controller.address == account.address;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GlassCard(
        radius: 18,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        onTap: isCurrent
            ? () {}
            : () async {
                Navigator.pop(context);
                try {
                  await controller.switchToMultisig(account);
                  onChanged();
                } catch (exception) {
                  // 账户可能刚在别处被删掉：不能把用户丢进一个空壳页面。
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(exception.toString())),
                    );
                  }
                }
              },
        child: Row(
          children: [
            Stack(
              children: [
                WalletAvatar(seed: account.address, size: 40),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(color: context.tone.surface, shape: BoxShape.circle),
                    child: Icon(Icons.group_rounded, size: 11, color: context.tone.accent),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(account.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          '${shortAddress(account.address)} · ${context.tr('ms.thresholdOf').replaceAll('{k}', '${account.threshold}').replaceAll('{n}', '${account.memberAddresses.length}')}',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, color: context.colors.onSurfaceVariant),
                        ),
                      ),
                      const SizedBox(width: 6),
                      _WalletBalance(controller: controller, address: account.address),
                    ],
                  ),
                ],
              ),
            ),
            if (isCurrent) Icon(Icons.check_circle_rounded, color: context.colors.primary, size: 19),
          ],
        ),
      ),
    );
  }

  Widget _watchTile(BuildContext context) {
    final isCurrent = controller.watchOnly;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GlassCard(
        radius: 18,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        onTap: isCurrent
            ? () {}
            : () {
                Navigator.pop(context);
                controller.switchWallet(controller.watchAddress!);
                onChanged();
              },
        child: Row(
          children: [
            Stack(
              children: [
                WalletAvatar(seed: controller.watchAddress ?? 'watch', size: 40),
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(color: context.tone.surface, shape: BoxShape.circle),
                    child: Icon(Icons.visibility_outlined, size: 11, color: context.tone.textSoft),
                  ),
                ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(context.tr('common.watchWallet'), style: const TextStyle(fontWeight: FontWeight.w800)),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          shortAddress(controller.watchAddress),
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11, fontFamily: 'monospace', color: context.colors.onSurfaceVariant),
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (controller.watchAddress != null) _WalletBalance(controller: controller, address: controller.watchAddress!),
                    ],
                  ),
                ],
              ),
            ),
            if (isCurrent) Icon(Icons.check_circle_rounded, color: context.colors.primary, size: 19),
          ],
        ),
      ),
    );
  }

  Future<void> _rename(BuildContext context, String address, String current) async {
    final input = TextEditingController(text: current);
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('wallets.rename')),
        content: TextField(
          controller: input,
          autofocus: true,
          maxLength: 20,
          decoration: InputDecoration(hintText: context.tr('wallets.renameHint')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(context.tr('common.cancel'))),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, input.text.trim()), child: Text(context.tr('common.confirm'))),
        ],
      ),
    );
    input.dispose();
    if (name == null || name.isEmpty) return;
    try {
      await controller.renameWallet(address, name);
      onChanged();
    } catch (error) {
      if (!context.mounted) return;
      // 重名会让用户在删除/切换时选错钱包，这里必须明确告知而不是静默失败。
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$error')),
      );
    }
  }
}

/// 删除钱包三道防线：
/// 1) 风险告知 → 2) 确认已备份助记词 → 3) 输入 DELETE 最终确认。
class DeleteWalletFlow {
  static Future<bool> run(BuildContext context, WalletController controller, String address, String name) async {
    // 第一道：风险告知
    final step1 = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: Icon(Icons.warning_amber_rounded, color: context.tone.danger, size: 34),
        title: Text(context.tr('wallets.deleteTitle')),
        content: Text(
          context.tr('wallets.deleteBody1').replaceAll('{name}', name),
          style: const TextStyle(height: 1.55),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(context.tr('common.cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.tone.danger),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(context.tr('wallets.understand')),
          ),
        ],
      ),
    );
    if (step1 != true || !context.mounted) return false;

    // 第二道：确认已备份
    var checked = false;
    final step2 = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          icon: Icon(Icons.fact_check_outlined, color: context.tone.warning, size: 34),
          title: Text(context.tr('wallets.deleteTitle2')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.tr('wallets.deleteBody2'), style: const TextStyle(height: 1.55)),
              const SizedBox(height: 10),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: checked,
                onChanged: (value) => setDialogState(() => checked = value ?? false),
                title: Text(context.tr('wallets.backedUp'), style: const TextStyle(fontSize: 14)),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(context.tr('common.cancel'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: context.tone.danger),
              onPressed: checked ? () => Navigator.pop(dialogContext, true) : null,
              child: Text(context.tr('wallets.continueDelete')),
            ),
          ],
        ),
      ),
    );
    if (step2 != true || !context.mounted) return false;

    // 第三道：输入 DELETE
    final input = TextEditingController();
    final step3 = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          icon: Icon(Icons.delete_forever_outlined, color: context.tone.danger, size: 34),
          title: Text(context.tr('wallets.deleteTitle3')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(context.tr('wallets.deleteBody3'), style: const TextStyle(height: 1.55)),
              const SizedBox(height: 14),
              TextField(
                controller: input,
                autofocus: true,
                autocorrect: false,
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w800, letterSpacing: 2),
                decoration: const InputDecoration(hintText: 'DELETE'),
                onChanged: (_) => setDialogState(() {}),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(context.tr('common.cancel'))),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: context.tone.danger),
              onPressed: input.text.trim().toUpperCase() == 'DELETE'
                  ? () => Navigator.pop(dialogContext, true)
                  : null,
              child: Text(context.tr('settings.confirmDelete')),
            ),
          ],
        ),
      ),
    );
    input.dispose();
    if (step3 != true) return false;

    // 第四道：验证支付密码。删除钱包会连同助记词一起销毁，
    // 必须与设置页删除保持同一强度，不能只靠「输入 DELETE」就放行。
    if (!context.mounted) return false;
    final password = await _promptPassword(context);
    if (password == null || password.isEmpty) return false;
    if (!context.mounted) return false;
    final verified = await controller.verifyPassword(password);
    if (!verified) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('unlock.wrongPassword'))),
        );
      }
      return false;
    }

    await controller.deleteWallet(address);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('wallets.deleted'))));
    }
    return true;
  }

  /// 支付密码校验弹窗。
  static Future<String?> _promptPassword(BuildContext context) async {
    final input = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('settings.verifyForSecurity')),
        content: TextField(
          controller: input,
          obscureText: true,
          autofocus: true,
          decoration: InputDecoration(hintText: context.tr('settings.password')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text(context.tr('common.cancel'))),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, input.text), child: Text(context.tr('common.verify'))),
        ],
      ),
    );
    input.dispose();
    return result;
  }
}

/// 钱包列表里的单个地址余额。
///
/// 缓存优先：切换列表打开时不应该为每个地址都发一次网络请求；
/// 没缓存才补一次，拿不到就显示 `—`，绝不显示 0（0 会让用户以为钱包空了）。
class _WalletBalance extends StatefulWidget {
  const _WalletBalance({required this.controller, required this.address});
  final WalletController controller;
  final String address;

  @override
  State<_WalletBalance> createState() => _WalletBalanceState();
}

class _WalletBalanceState extends State<_WalletBalance> {
  double? _usd;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cached = widget.controller.cachedOverviewFor(widget.address);
    if (cached != null) {
      await _compute(cached.balances);
      return;
    }
    try {
      final results = await Future.wait([
        SuiApi.instance.walletOverview(widget.address, network: widget.controller.network),
        PriceService.fetchAll(),
      ]);
      if (!mounted) return;
      final overview = results[0] as WalletOverview;
      final prices = results[1] as Map<String, PriceQuote>;
      var total = 0.0;
      for (final balance in overview.balances) {
        final quote = prices[normalizeCoinType(balance.coinType)];
        if (quote != null) total += balance.amount * quote.usd;
      }
      setState(() => _usd = total);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _compute(List<TokenBalance> balances) async {
    try {
      final prices = await PriceService.fetchAll();
      if (!mounted) return;
      var total = 0.0;
      for (final balance in balances) {
        final quote = prices[normalizeCoinType(balance.coinType)];
        if (quote != null) total += balance.amount * quote.usd;
      }
      setState(() => _usd = total);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final text = _usd == null ? (_failed ? '—' : '…') : Money.format(_usd!);
    return Text(
      text,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w700,
        color: _usd == null ? context.tone.textFaint : context.tone.textSoft,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}
