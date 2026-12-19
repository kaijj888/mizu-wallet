import '../widgets/sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/multisig.dart';
import '../core/secure_wallet.dart';
import '../core/sui_api.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/activity_tile.dart';
import '../widgets/common.dart';
import '../widgets/motion.dart';
import '../widgets/sign_auth.dart';
import 'detail_screen.dart';

/// 去掉 `VaultException: ` 这类类型前缀，界面上只留人话。
String _humanize(Object error) {
  final text = error.toString().split('\n').first.trim();
  return text.replaceFirst(RegExp(r'^[A-Za-z]+Exception:\s*'), '');
}

class MultisigScreen extends StatefulWidget {
  const MultisigScreen({super.key, required this.controller});
  final WalletController controller;
  @override
  State<MultisigScreen> createState() => _MultisigScreenState();
}

class _MultisigScreenState extends State<MultisigScreen> {
  bool loading = true;
  String? loadError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      loading = true;
      loadError = null;
    });
    try {
      await widget.controller.refreshMultisig();
    } catch (error) {
      if (mounted) setState(() => loadError = _humanize(error));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accounts = widget.controller.multisigAccounts;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('ms.title'))),
      body: AppBackground(
        child: SafeArea(
          child: loading
              ? const LoadingView()
              : loadError != null
              ? MessageView(
                  icon: Icons.cloud_off_rounded,
                  title: context.tr('ms.listLoadFailed'),
                  message: loadError!,
                  actionLabel: context.tr('common.retry'),
                  onAction: _load,
                )
              : ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    GlassCard(
                      radius: 20,
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(
                              color: AppColors.violet.withValues(alpha: 0.15),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.group_rounded,
                              color: AppColors.violet,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  context.tr('ms.subtitle'),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  context.tr('ms.feature'),
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: context.colors.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    if (accounts.isEmpty)
                      MessageView(
                        icon: Icons.group_outlined,
                        title: context.tr('ms.empty'),
                        message: context.tr('ms.emptyHint'),
                      )
                    else
                      for (var i = 0; i < accounts.length; i++)
                        Entrance(
                          key: ValueKey<String>(accounts[i].address),
                          // 只给首屏几张做工：多签账户通常不多，但一旦有人
                          // 建了十几个，后面的一起播动画会拖慢首帧。
                          enabled: i < 6,
                          delay: staggerDelay(i),
                          offset: 12,
                          child: _accountCard(accounts[i]),
                        ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: widget.controller.wallets.length < 2
                          ? null
                          : () => _create(),
                      icon: const Icon(Icons.add_rounded),
                      label: Text(context.tr('ms.create')),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(double.infinity, 56),
                      ),
                    ),
                    if (widget.controller.wallets.length < 2)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text(
                          context.tr('ms.selectMembers'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            height: 1.5,
                            color: context.colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _accountCard(MultisigAccount account) {
    final isActive = widget.controller.address == account.address;
    final totalWeight = account.memberWeights.isEmpty
        ? account.memberAddresses.length
        : account.memberWeights.fold(0, (sum, weight) => sum + weight);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GlassCard(
        radius: 22,
        padding: const EdgeInsets.all(18),
        onTap: () => _openAccount(account),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              account.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
            ),
            const SizedBox(height: 6),
            Text(
              shortAddress(account.address, head: 12, tail: 10),
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12,
                color: context.colors.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              context.trArgs('ms.summaryLine', {
                'threshold': '${account.threshold}',
                'weight': '$totalWeight',
                'count': '${account.memberAddresses.length}',
                'local':
                    '${account.memberAddresses.where((m) => widget.controller.wallets.any((w) => w.address == m)).length}',
              }),
              style: TextStyle(
                fontSize: 11,
                height: 1.45,
                color: context.tone.textFaint,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                if (!isActive)
                  TextButton.icon(
                    onPressed: () async {
                      try {
                        await widget.controller.switchToMultisig(account);
                        if (mounted) Navigator.pop(context);
                      } catch (exception) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(exception.toString())),
                          );
                        }
                      }
                    },
                    icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                    label: Text(context.tr('wallet.switchWallet')),
                  )
                else
                  StatusPill(label: context.tr('wallets.currentTag')),
                const Spacer(),
                IconButton(
                  onPressed: () => _remove(account),
                  icon: const Icon(Icons.delete_outline_rounded, size: 20),
                  tooltip: context.tr('ms.remove'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openAccount(MultisigAccount account) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MultisigDetailScreen(
          controller: widget.controller,
          account: account,
        ),
      ),
    );
    if (mounted) await _load();
  }

  Future<void> _remove(MultisigAccount account) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('ms.remove')),
        content: Text(
          context.tr('ms.removeHint'),
          style: const TextStyle(height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(context.tr('common.cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.tone.danger),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(context.tr('common.confirm')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await widget.controller.removeMultisig(account.address);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(
        SnackBar(content: Text(context.trArgs('ms.removed', {'name': account.name}))),
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(
        SnackBar(
          content: Text(context.trArgs('ms.removeFailed', {'reason': _humanize(error)})),
        ),
      );
    }
  }

  Future<void> _create() async {
    final created = await Navigator.push<MultisigAccount>(
      context,
      MaterialPageRoute(
        builder: (_) => MultisigCreateScreen(controller: widget.controller),
      ),
    );
    if (created != null) await _load();
  }
}

/// 创建多签：所有者列表（地址 + 权重）→ 阈值 → 逐个验证密码派生公钥 → 合成地址。
/// 参考 Tron 的权限模型：权重累计 ≥ 阈值即可执行，阈值不得超过总权重。
class MultisigCreateScreen extends StatefulWidget {
  const MultisigCreateScreen({super.key, required this.controller});
  final WalletController controller;
  @override
  State<MultisigCreateScreen> createState() => _MultisigCreateScreenState();
}

class _MultisigCreateScreenState extends State<MultisigCreateScreen> {
  final name = TextEditingController(text: AppLocalizations.tOf('ms.defaultName'));
  final Set<String> selected = <String>{};
  final Map<String, int> weights = {};
  int threshold = 2;
  bool busy = false;
  bool touched = false;
  String? error;

  int get totalWeight =>
      selected.fold(0, (sum, address) => sum + (weights[address] ?? 1));

  /// 实时校验：返回具体原因（「阈值 3 超过总权重 2」），而不是笼统的失败。
  String? get _formError {
    if (name.text.trim().isEmpty) return AppLocalizations.tOf('ms.errNameRequired');
    if (selected.length < 2) {
      return AppLocalizations.tOf('ms.errNeedTwoMembers', {'count': '${selected.length}'});
    }
    if (totalWeight < 1) return AppLocalizations.tOf('ms.errWeightTooLow');
    if (threshold > totalWeight) {
      return AppLocalizations.tOf('ms.errThresholdOverWeight', {
        'threshold': '$threshold',
        'weight': '$totalWeight',
      });
    }
    if (threshold < 1) return AppLocalizations.tOf('ms.errThresholdTooLow');
    return null;
  }

  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  void _toggle(String address) {
    setState(() {
      touched = true;
      error = null;
      if (!selected.add(address)) {
        selected.remove(address);
      } else {
        weights[address] ??= 1;
      }
    });
  }

  void _setWeight(String address, int value) {
    if (value < 1 || value > 15) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(
        SnackBar(content: Text(context.tr('ms.weightOutOfRange'))),
      );
      return;
    }
    setState(() {
      touched = true;
      weights[address] = value;
    });
  }

  void _setThreshold(int value) {
    if (value > totalWeight) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(
        SnackBar(
          content: Text(context.trArgs('ms.errThresholdOverWeight', {
            'threshold': '$value',
            'weight': '$totalWeight',
          })),
        ),
      );
      return;
    }
    if (value < 1) return;
    setState(() {
      touched = true;
      threshold = value;
    });
    HapticFeedback.selectionClick();
  }

  Future<void> _addMember() async {
    // 链上签名位最多 10 个，先在这里拦住，别等底层抛英文 ArgumentError。
    if (selected.length >= 10) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('ms.memberLimit'))),
      );
      return;
    }
    final available = widget.controller.wallets
        .where((w) => !selected.contains(w.address))
        .toList();
    if (available.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.tr('ms.allWalletsUsed'))));
      return;
    }
    final picked = await showLiquidSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          // 兜底：超高字号 + 多钱包时列表内部滚动，弹层整体不溢出。
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetContext).size.height * 0.7,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 6),
                child: Text(
                  sheetContext.tr('ms.addOwner'),
                  style: sheetContext.text.titleLarge?.copyWith(
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 0, 22, 10),
                child: Text(
                  sheetContext.tr('ms.addOwnerHint'),
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.45,
                    color: sheetContext.tone.textFaint,
                  ),
                ),
              ),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final wallet in available)
                        // 不用 ListTile：大字号下 ListTile 的固定高度会溢出 4px。
                        InkWell(
                          onTap: () =>
                              Navigator.pop(sheetContext, wallet.address),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                const TokenAvatar(symbol: 'SUI', size: 34),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        wallet.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        shortAddress(wallet.address),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontFamily: 'monospace',
                                          color: sheetContext.tone.textFaint,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                  color: sheetContext.tone.textFaint,
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    _toggle(picked);
  }

  Future<void> _create() async {
    setState(() {
      touched = true;
      error = null;
    });
    final invalid = _formError;
    if (invalid != null) {
      setState(() => error = invalid);
      return;
    }
    setState(() => busy = true);
    try {
      final members = selected.toList();
      final mnemonics = <String>[];
      for (final address in members) {
        if (!mounted) return;
        final wallet = widget.controller.wallets.firstWhere(
          (w) => w.address == address,
        );
        final password = await SignAuth.ask(
          context,
          widget.controller,
          title: context.tr('ms.signWith').replaceAll('{name}', wallet.name),
          subtitle: context.tr('ms.verifyMembers'),
          // 成员钱包自己配的签名方式：它设了指纹就按指纹，没设就还是密码。
          address: wallet.address,
        );
        if (password == null) {
          mnemonics.clear();
          if (mounted) setState(() => busy = false);
          return; // 用户取消
        }
        mnemonics.add(
          await widget.controller.memberMnemonic(address, password),
        );
      }
      final account = await MultisigService.instance.create(
        name: name.text.trim(),
        memberMnemonics: mnemonics,
        threshold: threshold,
        memberWeights: [for (final address in members) weights[address] ?? 1],
      );
      if (mounted) Navigator.pop(context, account);
    } catch (exception) {
      if (mounted) {
        setState(() {
          busy = false;
          error = _humanize(exception);
        });
      }
    }
  }

  Widget _stepButton(
    IconData icon, {
    required bool enabled,
    required VoidCallback onTap,
  }) {
    final tone = context.tone;
    return SizedBox(
      width: 44,
      height: 44,
      child: IconButton(
        padding: EdgeInsets.zero,
        tooltip: icon == Icons.add_rounded
            ? context.tr('ms.increase')
            : context.tr('ms.decrease'),
        onPressed: enabled ? onTap : null,
        icon: Icon(
          icon,
          size: 18,
          color: enabled
              ? tone.textSoft
              : tone.textFaint.withValues(alpha: 0.35),
        ),
        style: IconButton.styleFrom(
          backgroundColor: enabled
              ? tone.surfaceAlt
              : tone.surfaceAlt.withValues(alpha: 0.4),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.sm),
          ),
        ),
      ),
    );
  }

  Widget _ownerCard(WalletRecord wallet) {
    final tone = context.tone;
    final weight = weights[wallet.address] ?? 1;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: GlassCard(
        radius: 16,
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Column(
          children: [
            Row(
              children: [
                const TokenAvatar(symbol: 'SUI', size: 34),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        wallet.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 13.5,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        shortAddress(wallet.address, head: 8, tail: 6),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 11,
                          color: tone.textFaint,
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: 44,
                  height: 44,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    tooltip: context.tr('ms.removeOwner'),
                    onPressed: () => _toggle(wallet.address),
                    icon: Icon(
                      Icons.remove_circle_outline_rounded,
                      size: 19,
                      color: tone.textFaint,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                Text(
                  context.tr('ms.weightLabel'),
                  style: TextStyle(fontSize: 11.5, color: tone.textSoft),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    context.tr('ms.weightPerMember'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, color: tone.textFaint),
                  ),
                ),
                _stepButton(
                  Icons.remove_rounded,
                  enabled: weight > 1,
                  onTap: () => _setWeight(wallet.address, weight - 1),
                ),
                SizedBox(
                  width: 36,
                  child: Text(
                    '$weight',
                    textAlign: TextAlign.center,
                    style: context.money(15, color: tone.text),
                  ),
                ),
                _stepButton(
                  Icons.add_rounded,
                  enabled: weight < 15,
                  onTap: () => _setWeight(wallet.address, weight + 1),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final wallets = widget.controller.wallets;
    final owners = selected
        .map((address) => wallets.firstWhere((w) => w.address == address))
        .toList();
    final liveIssue = _formError;
    final shownError =
        error ?? (touched && liveIssue != null ? liveIssue : null);
    final thresholdBroken = threshold > totalWeight;

    return Scaffold(
      appBar: AppBar(title: Text(context.tr('ms.create'))),
      body: AppBackground(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              TextField(
                controller: name,
                maxLength: 20,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: context.tr('ms.name'),
                  prefixIcon: const Icon(Icons.badge_outlined),
                ),
              ),
              const SizedBox(height: 12),
              SectionTitle(
                context.trArgs('ms.ownersTitle', {'count': '${selected.length}'}),
                subtitle: context.tr('ms.ownersHint'),
              ),
              const SizedBox(height: 10),
              if (owners.isEmpty)
                GlassCard(
                  radius: 16,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 22,
                  ),
                  child: Column(
                    children: [
                      Icon(
                        Icons.group_add_outlined,
                        size: 30,
                        color: tone.textFaint,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        context.tr('ms.noOwners'),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: tone.textSoft,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        context.tr('ms.needTwoWallets'),
                        style: TextStyle(fontSize: 11, color: tone.textFaint),
                      ),
                    ],
                  ),
                )
              else
                for (final wallet in owners) _ownerCard(wallet),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                onPressed: busy ? null : _addMember,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(context.tr('ms.addOwner')),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 48),
                ),
              ),
              const SizedBox(height: 20),
              GlassCard(
                radius: 16,
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          context.tr('ms.threshold'),
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: tone.text,
                          ),
                        ),
                        const Spacer(),
                        _stepButton(
                          Icons.remove_rounded,
                          enabled: threshold > 1,
                          onTap: () => _setThreshold(threshold - 1),
                        ),
                        SizedBox(
                          width: 44,
                          child: Text(
                            '$threshold',
                            textAlign: TextAlign.center,
                            style: context.money(
                              20,
                              color: thresholdBroken ? tone.danger : tone.text,
                            ),
                          ),
                        ),
                        _stepButton(
                          Icons.add_rounded,
                          enabled: threshold < totalWeight,
                          onTap: () => _setThreshold(threshold + 1),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            context.trArgs('ms.thresholdAccumulate', {
                              'threshold': '$threshold',
                              'weight': '$totalWeight',
                            }),
                            style: TextStyle(
                              fontSize: 11.5,
                              height: 1.45,
                              color: tone.textFaint,
                            ),
                          ),
                        ),
                        if (thresholdBroken)
                          TextButton(
                            onPressed: () => setState(
                              () => threshold = totalWeight.clamp(1, 15),
                            ),
                            child: Text(context.tr('ms.adjustToTotal')),
                          ),
                      ],
                    ),
                    if (thresholdBroken) ...[
                      const SizedBox(height: 4),
                      Text(
                        context.trArgs('ms.errThresholdOverWeight', {
                          'threshold': '$threshold',
                          'weight': '$totalWeight',
                        }),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: tone.danger,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text(
                context.tr('ms.verifyMembers'),
                style: TextStyle(
                  fontSize: 11,
                  height: 1.55,
                  color: context.colors.onSurfaceVariant,
                ),
              ),
              if (shownError != null) ...[
                const SizedBox(height: 12),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 15,
                      color: tone.danger,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        shownError,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.45,
                          color: tone.danger,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: busy || liveIssue != null ? null : _create,
                icon: busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.group_add_rounded),
                label: Text(busy ? context.tr('ms.verifyingMembers') : context.tr('ms.create')),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(double.infinity, 56),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 多签详情 + 共同签名转账。
class MultisigDetailScreen extends StatefulWidget {
  const MultisigDetailScreen({
    super.key,
    required this.controller,
    required this.account,
  });
  final WalletController controller;
  final MultisigAccount account;
  @override
  State<MultisigDetailScreen> createState() => _MultisigDetailScreenState();
}

class _MultisigDetailScreenState extends State<MultisigDetailScreen> {
  final recipient = TextEditingController();
  final amount = TextEditingController();
  final memo = TextEditingController();
  final Map<String, String> collectedPasswords = {};
  bool busy = false;
  bool confirming = false;
  String? error;
  String? digest;

  // 详情数据：余额与该多签地址的链上历史
  BigInt balance = BigInt.zero;

  /// 余额加载失败：必须显式提示，不能把 0 当成真实余额展示
  /// （用户会以为多签资金丢失）。
  String? detailsError;
  List<ActivityItem> history = [];
  bool loadingDetails = true;

  int get _totalWeight => widget.account.memberWeights.isEmpty
      ? widget.account.memberAddresses.length
      : widget.account.memberWeights.fold(0, (sum, weight) => sum + weight);

  int get _signedWeight => collectedPasswords.keys.fold(
    0,
    (sum, address) => sum + widget.account.weightOf(address),
  );

  @override
  void initState() {
    super.initState();
    loadDetails();
  }

  Future<void> loadDetails() async {
    if (mounted) {
      setState(() {
        loadingDetails = true;
        detailsError = null;
      });
    }
    try {
      final overview = await SuiApi.instance.walletOverview(
        widget.account.address,
        network: widget.controller.network,
      );
      final page = await SuiApi.instance.transactions(
        address: widget.account.address,
        network: widget.controller.network,
        count: 10,
      );
      if (!mounted) return;
      setState(() {
        balance = overview.balances
            .where((b) => b.coinType == suiCoinType)
            .fold(BigInt.zero, (sum, b) => sum + BigInt.parse(b.rawBalance));
        history = page.items;
        loadingDetails = false;
        detailsError = null;
      });
    } catch (exception) {
      if (mounted) {
        setState(() {
          loadingDetails = false;
          detailsError = _humanize(exception);
        });
      }
    }
  }

  @override
  void dispose() {
    recipient.dispose();
    amount.dispose();
    memo.dispose();
    super.dispose();
  }

  BigInt? _parseAmount() {
    final input = amount.text.trim();
    if (!RegExp(r'^\d+(\.\d{1,9})?$').hasMatch(input)) return null;
    final parts = input.split('.');
    final whole = BigInt.parse(parts[0]) * BigInt.from(mistPerSui);
    final fraction = parts.length == 1 ? '' : parts[1].padRight(9, '0');
    return whole + BigInt.parse(fraction.isEmpty ? '0' : fraction);
  }

  String _formatSui(BigInt mist) {
    final negative = mist < BigInt.zero;
    final value = negative ? -mist : mist;
    final whole = value ~/ BigInt.from(mistPerSui);
    final fraction = (value % BigInt.from(mistPerSui))
        .toString()
        .padLeft(9, '0')
        .replaceAll(RegExp(r'0+$'), '');
    final text = fraction.isEmpty ? '$whole' : '$whole.$fraction';
    return negative ? '-$text' : text;
  }

  Future<void> _collectAndSend() async {
    if (!isSuiAddress(recipient.text.trim())) {
      setState(() => error = context.tr('send.invalidAddress'));
      return;
    }
    final mist = _parseAmount();
    if (mist == null || mist <= BigInt.zero) {
      setState(() => error = context.tr('send.invalidAmount'));
      return;
    }
    // 先把「钱不够」挡在这里：否则会先让用户一个个输密码，
    // 输完才在链上失败，白折腾一遍。
    if (!loadingDetails && balance < mist + BigInt.from(1000000)) {
      setState(() => error = context.tr(balance < mist ? 'send.insufficient' : 'send.insufficientGas'));
      return;
    }
    setState(() {
      busy = true;
      error = null;
      collectedPasswords.clear();
    });
    try {
      // 逐个收集成员签名，按权重累加直到达到阈值（Tron 权限模型）
      var accumulatedWeight = 0;
      for (final memberAddress in widget.account.memberAddresses) {
        if (accumulatedWeight >= widget.account.threshold) break;
        final wallet = widget.controller.wallets
            .where((w) => w.address == memberAddress)
            .firstOrNull;
        if (wallet == null) continue; // 成员不在本机，跳过（其他设备补签场景）
        if (!mounted) return;
        final password = await SignAuth.ask(
          context,
          widget.controller,
          title: context.tr('ms.signWith').replaceAll('{name}', wallet.name),
          subtitle:
              context.trArgs('ms.collectedWeight', {
                'collected': '$accumulatedWeight',
                'threshold': '${widget.account.threshold}',
                'name': wallet.name,
                'weight': '${widget.account.weightOf(memberAddress)}',
              }),
          // 成员钱包自己配的签名方式：设了指纹就按指纹，没设就还是密码。
          address: wallet.address,
        );
        if (password == null) {
          // 取消时清掉已输入的密码，不能留在内存里。
          collectedPasswords.clear();
          if (mounted) setState(() => busy = false);
          return;
        }
        collectedPasswords[memberAddress] = password;
        accumulatedWeight += widget.account.weightOf(memberAddress);
        if (mounted) setState(() {});
      }
      if (accumulatedWeight < widget.account.threshold) {
        // 可用成员权重不足以满足阈值
        final available = widget.account.memberAddresses.fold(
          0,
          (sum, m) =>
              sum +
              (widget.controller.wallets.any((w) => w.address == m)
                  ? widget.account.weightOf(m)
                  : 0),
        );
        collectedPasswords.clear();
        setState(() {
          busy = false;
          error = context
              .tr('ms.weightNotEnough')
              .replaceAll('{a}', '$available')
              .replaceAll('{k}', '${widget.account.threshold}');
        });
        return;
      }
      // 收集齐签名后必须二次确认：多签一旦上链不可撤回，
      // 且这里涉及多个成员的私钥派生，不能静默提交。
      if (!mounted) return;
      setState(() {
        busy = false;
        confirming = true;
      });
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          icon: const Icon(
            Icons.verified_user_outlined,
            color: AppColors.suiBlue,
            size: 32,
          ),
          title: Text(context.tr('ms.confirmTitle')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              DetailRow(
                label: context.tr('ms.confirmRecipient'),
                value: shortAddress(recipient.text.trim(), head: 10, tail: 8),
                monospace: true,
              ),
              const SizedBox(height: 8),
              DetailRow(
                label: context.tr('send.totalAmount'),
                value: '${_formatSui(mist)} SUI',
              ),
              const SizedBox(height: 8),
              DetailRow(
                label: context.tr('ms.signWeight'),
                value: '$_signedWeight / ${widget.account.threshold}',
              ),
              if (memo.text.trim().isNotEmpty) ...[
                const SizedBox(height: 8),
                DetailRow(
                  label: context.tr('send.memo'),
                  value: memo.text.trim(),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(context.tr('common.cancel')),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.suiBlue),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(context.tr('ms.confirmSend')),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) {
        collectedPasswords.clear();
        setState(() => confirming = false);
        return;
      }
      setState(() {
        busy = true;
        confirming = false;
      });
      final result = await widget.controller.multisigSendSui(
        account: widget.account,
        recipient: recipient.text.trim(),
        amountMist: mist,
        memberPasswords: collectedPasswords,
        memo: memo.text.trim().isEmpty ? null : memo.text.trim(),
      );
      if (!mounted) return;
      setState(() => digest = result);
      // 余额和流水立刻刷新：否则成功卡片下面还是发送前的旧数字。
      loadDetails();
      HapticFeedback.mediumImpact();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.tr('ms.txSubmitted'))));
    } catch (exception) {
      if (mounted) setState(() => error = _humanize(exception));
    } finally {
      collectedPasswords.clear();
      if (mounted) {
        setState(() {
          busy = false;
          confirming = false;
        });
      }
    }
  }

  /// 本次提案 / 签名进度：谁已签、谁待签、权重还差多少。
  Widget _proposalCard(Tone tone) {
    final account = widget.account;
    final progress = account.threshold == 0
        ? 0.0
        : (_signedWeight / account.threshold).clamp(0.0, 1.0);
    return GlassCard(
      radius: 20,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.draw_outlined, size: 16, color: tone.textSoft),
              const SizedBox(width: 6),
              Text(
                context.tr('ms.signProgressTitle'),
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w800,
                  color: tone.textSoft,
                ),
              ),
              const Spacer(),
              Text(
                '$_signedWeight / ${account.threshold}',
                style: context.money(
                  14,
                  color: _signedWeight >= account.threshold
                      ? tone.success
                      : tone.text,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 5,
              backgroundColor: tone.surfaceAlt,
              color: _signedWeight >= account.threshold
                  ? tone.success
                  : tone.accent,
            ),
          ),
          const SizedBox(height: 10),
          for (final member in account.memberAddresses)
            _memberRow(member, tone),
          const SizedBox(height: 2),
          Text(
            busy
                ? context.tr('ms.collectingSignatures')
                : (_signedWeight >= account.threshold
                      ? context.tr('ms.weightSatisfied')
                      : context.trArgs('ms.weightShort', {
                          'weight': '${account.threshold - _signedWeight}',
                        })),
            style: TextStyle(fontSize: 11, height: 1.45, color: tone.textFaint),
          ),
        ],
      ),
    );
  }

  Widget _memberRow(String member, Tone tone) {
    final wallet = widget.controller.wallets
        .where((w) => w.address == member)
        .firstOrNull;
    final signed = collectedPasswords.containsKey(member);
    final local = wallet != null;
    final status = signed
        ? context.tr('ms.signed')
        : (local ? context.tr('ms.pendingSign') : context.tr('ms.externalMember'));
    final color = signed
        ? tone.success
        : (local ? tone.textSoft : tone.textFaint);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Icon(
            signed
                ? Icons.check_circle_rounded
                : (local
                      ? Icons.radio_button_unchecked_rounded
                      : Icons.person_outline_rounded),
            size: 15,
            color: signed ? tone.success : tone.textFaint,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              wallet?.name ?? shortAddress(member, head: 6, tail: 4),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: tone.textSoft,
              ),
            ),
          ),
          Text(
            context.trArgs('ms.memberWeight', {
              'weight': '${widget.account.weightOf(member)}',
            }),
            style: TextStyle(fontSize: 11, color: tone.textFaint),
          ),
          const SizedBox(width: 8),
          Tag(status, color: color),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final account = widget.account;
    final tone = context.tone;
    return Scaffold(
      appBar: AppBar(title: Text(account.name)),
      body: AppBackground(
        child: SafeArea(
          child: RefreshIndicator(
            onRefresh: loadDetails,
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                GlassCard(
                  radius: 22,
                  padding: const EdgeInsets.all(18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              context.tr('ms.detail'),
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          StatusPill(
                            label: context.trArgs('ms.thresholdWeightSummary', {
                              'threshold': '${account.threshold}',
                              'weight': '$_totalWeight',
                            }),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              account.address,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11,
                                height: 1.5,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: context.tr('ms.copyAddress'),
                            onPressed: () {
                              Clipboard.setData(
                                ClipboardData(text: account.address),
                              );
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(context.tr('common.copied')),
                                ),
                              );
                            },
                            icon: const Icon(Icons.copy_rounded, size: 18),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        context.trArgs('ms.memberCountHint', {
                          'count': '${account.memberAddresses.length}',
                          'threshold': '${account.threshold}',
                        }),
                        style: TextStyle(fontSize: 11.5, color: tone.textFaint),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                // 多签地址余额（含 SUI 汇总）
                GlassCard(
                  radius: 20,
                  padding: const EdgeInsets.all(16),
                  child: loadingDetails
                      ? const Center(
                          child: SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        )
                      : detailsError != null
                      // 加载失败时显示原因而不是「余额 0 SUI」，避免误导。
                      ? Row(
                          children: [
                            Icon(
                              Icons.error_outline_rounded,
                              color: tone.danger,
                              size: 18,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '${context.tr('ms.balanceFailed')} ($detailsError)',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 12.5,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: loadDetails,
                              child: Text(context.tr('common.retry')),
                            ),
                          ],
                        )
                      : Row(
                          children: [
                            const Icon(
                              Icons.account_balance_wallet_outlined,
                              color: AppColors.suiBlue,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                context
                                    .tr('ms.balance')
                                    .replaceAll('{b}', _formatSui(balance)),
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 16,
                                ),
                              ),
                            ),
                            Text(
                              'SUI',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                                color: context.colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                ),
                const SizedBox(height: 18),
                // 提案 / 签名进度：待签名、已签名、权重缺口一目了然。
                _proposalCard(tone),
                const SizedBox(height: 18),
                SectionTitle(
                  '${context.tr('ms.members')} · ${account.memberAddresses.length}',
                ),
                const SizedBox(height: 10),
                for (final member in account.memberAddresses)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: GlassCard(
                      radius: 16,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Row(
                        children: [
                          const TokenAvatar(symbol: 'SUI', size: 34),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              widget.controller.wallets
                                      .where((w) => w.address == member)
                                      .firstOrNull
                                      ?.name ??
                                  shortAddress(member),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.violet.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              context
                                  .tr('ms.weight')
                                  .replaceAll(
                                    '{w}',
                                    '${account.weightOf(member)}',
                                  ),
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: AppColors.violet,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            widget.controller.wallets.any(
                                  (w) => w.address == member,
                                )
                                ? context.tr('ms.local')
                                : context.tr('ms.external'),
                            style: TextStyle(
                              fontSize: 11,
                              color: context.colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 18),
                if (digest == null) ...[
                  SectionTitle(context.tr('ms.send')),
                  const SizedBox(height: 6),
                  Text(
                    context.tr('ms.sendHint'),
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: context.colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: recipient,
                    autocorrect: false,
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 13,
                    ),
                    decoration: InputDecoration(
                      hintText: context.tr('send.addressHint'),
                      prefixIcon: const Icon(Icons.person_outline_rounded),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: amount,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: const InputDecoration(
                      hintText: '0.00',
                      prefixIcon: Icon(Icons.water_drop_outlined),
                      suffixText: 'SUI',
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: memo,
                    maxLength: 120,
                    decoration: InputDecoration(
                      hintText: context.tr('send.memoHint'),
                      helperText: context.tr('send.memoDesc'),
                      prefixIcon: const Icon(Icons.sticky_note_2_outlined),
                      counterText: '',
                    ),
                  ),
                  if (error != null) ...[
                    const SizedBox(height: 12),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          size: 15,
                          color: tone.danger,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            error!,
                            style: TextStyle(
                              color: tone.danger,
                              height: 1.45,
                              fontSize: 12.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 18),
                  FilledButton.icon(
                    onPressed: busy || confirming ? null : _collectAndSend,
                    icon: busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.draw_rounded),
                    label: Text(
                      busy
                          ? context.trArgs('ms.collecting', {
                              'signed': '$_signedWeight',
                              'threshold': '${account.threshold}',
                            })
                          : (confirming
                              ? context.tr('ms.waitingConfirm')
                              : context.tr('ms.signAndSend')),
                    ),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(double.infinity, 56),
                    ),
                  ),
                ] else ...[
                  const SizedBox(height: 12),
                  GlassCard(
                    radius: 22,
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      children: [
                        Icon(
                          Icons.check_circle_outline_rounded,
                          size: 46,
                          color: tone.success,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          context.tr('send.submitted'),
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 17,
                          ),
                        ),
                        const SizedBox(height: 12),
                        SelectableText(
                          digest!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                            height: 1.5,
                          ),
                        ),
                        const SizedBox(height: 14),
                        FilledButton(
                          onPressed: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => DetailScreen(
                                controller: widget.controller,
                                kind: DetailKind.transaction,
                                value: digest!,
                              ),
                            ),
                          ),
                          child: Text(context.tr('send.viewOnChain')),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 18),
                // 该多签地址的链上历史（与普通钱包交易记录同源同格式）
                SectionTitle(context.tr('ms.history')),
                const SizedBox(height: 10),
                if (loadingDetails)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else if (detailsError != null)
                  MessageView(
                    icon: Icons.cloud_off_rounded,
                    title: context.tr('ms.historyLoadFailed'),
                    message: detailsError!,
                    actionLabel: context.tr('common.retry'),
                    onAction: loadDetails,
                  )
                else if (history.isEmpty)
                  MessageView(
                    icon: Icons.receipt_long_outlined,
                    title: context.tr('ms.noHistory'),
                    message: context.tr('ms.noTransfersYet'),
                  )
                else
                  ...history.map(
                    (item) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: ActivityTile(
                        item: item,
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => DetailScreen(
                              controller: widget.controller,
                              kind: DetailKind.transaction,
                              value: item.digest,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
