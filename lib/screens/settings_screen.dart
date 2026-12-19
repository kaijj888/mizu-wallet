import '../widgets/sheets.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import '../core/biometric.dart';
import '../core/models.dart';
import '../core/integrity.dart';
import '../core/secure_flag.dart';
import '../core/secure_wallet.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../core/currency.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/motion.dart';
import '../widgets/crash_report.dart';
import '../widgets/wallet_avatar.dart';
import 'node_screen.dart';
import 'pattern_setup_page.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.controller});
  final WalletController controller;
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  WalletController get controller => widget.controller;
  /// 当前钱包是否已录入指纹 / 九宫格图案。
  ///
  /// 注意「录入」和「用在哪」是两件事：凭据一个钱包各只有一份，
  /// 下面的两个开关只决定哪几个操作要用它。
  bool hasBio = false;
  bool hasPattern = false;
  /// 两个用途开关。
  bool unlockUsage = false;
  bool signUsage = false;
  /// 指纹还是「明文托管」的旧格式：功能可用，但没有芯片密钥保护。
  bool bioLegacy = false;
  /// 正在操作的那一行。只让一行转圈 —— 用一个全局 bool 会让另一行
  /// 也跟着转，看起来像两件事同时在跑。
  String? busyAction;
  /// 那一行副标题里要显示的进度文案（例如「正在写入安全芯片」）。
  ///
  /// 用它代替全屏遮罩：遮罩正好盖住用户想看的开关状态，系统指纹框
  /// 本来就在屏幕上了，再叠一层弹窗只是让人以为卡住了。
  String? busyNote;
  /// 设备完整性检测结果（root / 注入）。null = 还没扫完。
  IntegrityReport? integrity;

  @override
  void initState() {
    super.initState();
    controller.addListener(_onChange);
    _refreshSecurity();
  }

  /// 全部按「当前钱包地址」读，不用任何全局标记。
  Future<void> _refreshSecurity() async {
    final target = controller.address;
    final bio = await controller.hasBiometricCredential(address: target);
    final pattern = await controller.hasPatternCredential(address: target);
    final unlock = await controller.isUsageEnabled(CredentialUsage.unlock, address: target);
    final sign = await controller.isUsageEnabled(CredentialUsage.sign, address: target);
    final legacy = bio ? await controller.biometricNeedsUpgrade(address: target) : false;
    final report = await IntegrityService.scan();
    // 这几次读存储期间可能已经切了钱包：把 A 的结果贴到 B 上，
    // 用户看到的「已录入指纹」就是假的。
    if (!mounted || controller.address != target) return;
    setState(() {
      hasBio = bio;
      hasPattern = pattern;
      unlockUsage = unlock;
      signUsage = sign;
      bioLegacy = legacy;
      integrity = report;
    });
  }

  // ── 设备完整性 ────────────────────────────────────────────────────

  IconData get _integrityIcon => switch (integrity?.integrity) {
        DeviceIntegrity.compromised => Icons.gpp_bad_rounded,
        DeviceIntegrity.suspicious => Icons.gpp_maybe_rounded,
        DeviceIntegrity.clean => Icons.verified_user_rounded,
        _ => Icons.shield_outlined,
      };

  Color _integrityColor(BuildContext context) => switch (integrity?.integrity) {
        DeviceIntegrity.compromised => context.tone.danger,
        DeviceIntegrity.suspicious => context.tone.warning,
        DeviceIntegrity.clean => context.tone.success,
        _ => context.tone.textFaint,
      };

  String _integritySummary(BuildContext context) {
    final report = integrity;
    if (report == null) return context.tr('integrity.unknown');
    final label = switch (report.integrity) {
      DeviceIntegrity.compromised => context.tr('integrity.compromised'),
      DeviceIntegrity.suspicious => context.tr('integrity.suspicious'),
      DeviceIntegrity.clean => context.tr('integrity.clean'),
      DeviceIntegrity.unknown => context.tr('integrity.unknown'),
    };
    if (report.signals.isEmpty) return label;
    // 只列前两项：这是状态行，不是报告页。剩下的点进详情看。
    final shown = report.signalLabels.take(2).join(' · ');
    final more = report.signalLabels.length > 2 ? ' +${report.signalLabels.length - 2}' : '';
    return '$label · $shown$more';
  }

  Future<void> _showIntegrity() async {
    final report = integrity ?? await IntegrityService.scan();
    if (!mounted) return;
    await showLiquidSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(_integrityIcon, color: _integrityColor(sheetContext), size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      sheetContext.tr('integrity.detailTitle'),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                  ),
                  Text(
                    switch (report.integrity) {
                      DeviceIntegrity.compromised => sheetContext.tr('integrity.compromised'),
                      DeviceIntegrity.suspicious => sheetContext.tr('integrity.suspicious'),
                      DeviceIntegrity.clean => sheetContext.tr('integrity.clean'),
                      DeviceIntegrity.unknown => sheetContext.tr('integrity.unknown'),
                    },
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: _integrityColor(sheetContext),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                sheetContext.tr('integrity.detailBody'),
                style: TextStyle(
                  fontSize: 12.5,
                  height: 1.6,
                  color: sheetContext.tone.textSoft,
                ),
              ),
              if (report.signals.isNotEmpty) ...[
                const SizedBox(height: 14),
                for (final label in report.signalLabels)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.circle, size: 5, color: _integrityColor(sheetContext)),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            label,
                            style: const TextStyle(fontSize: 12.5, height: 1.45),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
              if (report.device.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  '${report.device} · SDK ${report.sdk}',
                  style: TextStyle(fontSize: 11, color: sheetContext.tone.textFaint),
                ),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    final fresh = await IntegrityService.scan(force: true);
                    if (!mounted) return;
                    setState(() => integrity = fresh);
                    if (sheetContext.mounted) Navigator.pop(sheetContext);
                  },
                  icon: const Icon(Icons.refresh_rounded, size: 18),
                  label: Text(sheetContext.tr('integrity.rescan')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    controller.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (mounted) {
      setState(() {});
      _refreshSecurity();
    }
  }

  @override
  Widget build(BuildContext context) => AppBackground(
        child: SafeArea(
          bottom: false,
          child: ListView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 120),
            children: [
              stagger(0, PageIntro(title: context.tr('settings.title'), subtitle: context.tr('settings.subtitle'))),
              const SizedBox(height: 24),
              stagger(1, GlassCard(
                radius: 26,
                child: Row(
                  children: [
                    WalletAvatar(seed: controller.address ?? 'mizu', size: 52, ring: true),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(controller.accountName, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 5),
                          Text(shortAddress(controller.address), style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: context.colors.onSurfaceVariant)),
                        ],
                      ),
                    ),
                    if (!controller.watchOnly)
                      IconButton(onPressed: controller.lock, icon: const Icon(Icons.lock_outline_rounded), tooltip: context.tr('settings.lockNow')),
                  ],
                ),
              ), offset: 18),
              const SizedBox(height: 24),
              SectionTitle(context.tr('settings.walletNetwork')),
              const SizedBox(height: 12),
              GlassCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.public_rounded),
                      title: Text(context.tr('settings.suiNetwork')),
                      subtitle: Text(controller.network == 'mainnet' ? 'Mainnet · ${context.tr('settings.mainnet')}' : controller.network),
                      trailing: DropdownButton<String>(
                        value: controller.network,
                        underline: const SizedBox.shrink(),
                        items: [
                          DropdownMenuItem(value: 'mainnet', child: Text(context.tr('settings.mainnet'))),
                          DropdownMenuItem(value: 'testnet', child: Text(context.tr('settings.testnet'))),
                          DropdownMenuItem(value: 'devnet', child: Text(context.tr('settings.devnet'))),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          if (value != 'mainnet') {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('settings.networkWarning'))));
                          }
                          controller.setNetwork(value);
                        },
                      ),
                    ),
                    const Divider(indent: 58),
                    ListTile(
                      leading: const Icon(Icons.lan_outlined),
                      title: Text(context.tr('settings.nodes')),
                      subtitle: Text(context.tr('settings.nodesSub')),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => NodeScreen(network: controller.network))),
                    ),
                    const Divider(indent: 58),
                    ListTile(
                      leading: const Icon(Icons.account_balance_wallet_outlined),
                      title: Text(context.tr('settings.addWallet')),
                      subtitle: Text(context.tr('settings.addWalletSub')),
                      trailing: const Icon(Icons.add_rounded),
                      onTap: controller.startOnboarding,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              SectionTitle(context.tr('settings.securityUnlock')),
              const SizedBox(height: 4),
              Text(
                context.tr('settings.onlyForWallet').replaceFirst('{w}', controller.accountName),
                style: TextStyle(fontSize: 11.5, height: 1.5, color: context.tone.textFaint),
              ),
              const SizedBox(height: 10),
              // 上半区 = 凭据本身。录一次，两处都能用；
              // 删要密码，避免手机被别人拿着就顺手把防线拆掉。
              GlassCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      leading: const Icon(Icons.password_rounded),
                      title: Text(context.tr('settings.methodPassword')),
                      subtitle: Text(
                        context.tr('settings.passwordAlways'),
                        style: TextStyle(fontSize: 11.5, height: 1.4, color: context.tone.textFaint),
                      ),
                      trailing: Icon(Icons.check_rounded, color: context.tone.textFaint, size: 20),
                    ),
                    const Divider(indent: 58),
                    _credentialTile(
                      icon: Icons.pattern_rounded,
                      title: context.tr('settings.methodPattern'),
                      on: hasPattern,
                      busy: busyAction == 'pattern',
                      onTap: _managePattern,
                    ),
                    const Divider(indent: 58),
                    _credentialTile(
                      icon: Icons.fingerprint_rounded,
                      title: context.tr('settings.methodBiometric'),
                      on: hasBio,
                      busy: busyAction == 'bio',
                      note: busyAction == 'bio'
                          ? busyNote
                          : bioLegacy
                              ? context.tr('settings.biometricLegacySub')
                              : null,
                      onTap: _manageBiometric,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              SectionTitle(context.tr('settings.whenToAsk')),
              const SizedBox(height: 4),
              Text(
                context.tr('settings.whenToAskHint'),
                style: TextStyle(fontSize: 11.5, height: 1.5, color: context.tone.textFaint),
              ),
              const SizedBox(height: 10),
              // 下半区 = 用途。用哪一种由上面的凭据决定（指纹优先、图案其次、
              // 都没有就密码），开关只回答「这个操作要不要验」。
              GlassCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    _usageTile(
                      icon: Icons.lock_open_rounded,
                      title: context.tr('settings.usageUnlock'),
                      subtitle: context.tr('settings.usageUnlockSub'),
                      value: unlockUsage,
                      shortcut: _shortcutName,
                      onChanged: (value) => _toggleUsage(CredentialUsage.unlock, value),
                    ),
                    const Divider(indent: 58),
                    _usageTile(
                      icon: Icons.draw_outlined,
                      title: context.tr('settings.usageSign'),
                      subtitle: context.tr('settings.usageSignSub'),
                      value: signUsage,
                      shortcut: _shortcutName,
                      onChanged: (value) => _toggleUsage(CredentialUsage.sign, value),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              // 这两块都是「按钱包」的：说清楚边界，否则用户会以为
              // 在这里开了指纹，所有钱包都跟着变。
              Text(
                context.tr('settings.perWalletHint').replaceFirst('{w}', controller.accountName),
                style: TextStyle(fontSize: 11.5, height: 1.55, color: context.tone.textFaint),
              ),
              const SizedBox(height: 24),
              SectionTitle(context.tr('settings.security')),
              const SizedBox(height: 12),
              GlassCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.key_outlined),
                      title: Text(context.tr('settings.backupMnemonic')),
                      subtitle: Text(controller.watchOnly ? context.tr('settings.watchNoMnemonic') : context.tr('settings.backupHint')),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: controller.watchOnly ? null : () => _export(),
                    ),
                    const Divider(indent: 58),
                    // 设备完整性：root / 注入检测。
                    // 不做成红色警告条：平时它只是一个状态，用户点进去才展开细节；
                    // 真正需要拦的动作（导出助记词）在那一刻单独确认。
                    ListTile(
                      leading: Icon(
                        _integrityIcon,
                        color: _integrityColor(context),
                      ),
                      title: Text(context.tr('integrity.title')),
                      subtitle: Text(_integritySummary(context)),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: _showIntegrity,
                    ),
                    const Divider(indent: 58),
                    ListTile(
                      leading: const Icon(Icons.privacy_tip_outlined),
                      title: Text(context.tr('settings.securityInfo')),
                      subtitle: Text(context.tr('settings.securityInfoSub')),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => showLiquidSheet<void>(
                        context: context,
                        showDragHandle: true,
                        builder: (context) => const _SecuritySheet(),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              SectionTitle(context.tr('settings.appearance')),
              const SizedBox(height: 12),
              GlassCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    SwitchListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      secondary: Icon(controller.themeMode == ThemeMode.dark ? Icons.dark_mode_outlined : Icons.light_mode_outlined),
                      title: Text(context.tr('settings.darkMode')),
                      subtitle: Text(context.tr('settings.darkModeSub')),
                      value: controller.themeMode == ThemeMode.dark,
                      onChanged: (value) => controller.setTheme(value ? ThemeMode.dark : ThemeMode.light),
                    ),
                    const Divider(indent: 58),
                    // 涨跌配色：红涨绿跌（中国大陆习惯）/ 绿涨红跌（欧美习惯）。
                    // 切换后行情、资产涨跌、兑换报价全部同步换色。
                    SwitchListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                      secondary: Icon(
                        controller.redUp ? Icons.trending_up_rounded : Icons.trending_down_rounded,
                        color: controller.redUp ? context.tone.up : context.tone.down,
                      ),
                      title: Text(context.tr('settings.marketColors')),
                      subtitle: Text(
                        controller.redUp ? context.tr('settings.redUp') : context.tr('settings.greenUp'),
                      ),
                      value: controller.redUp,
                      onChanged: controller.setRedUp,
                    ),
                    const Divider(indent: 58),
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      leading: const Icon(Icons.translate_rounded),
                      title: Text(context.tr('settings.language')),
                      subtitle: Text(
                        controller.locale.languageCode == 'en'
                            ? context.tr('settings.languageEn')
                            : context.tr('settings.languageZh'),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _language(context),
                    ),
                    const Divider(indent: 58),
                    // 计价货币是全局设置：资产、行情、转账、兑换全部跟着变，
                    // 不需要每个页面单独选。
                    ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                      leading: const Icon(Icons.payments_outlined),
                      title: Text(context.tr('settings.currency')),
                      subtitle: Text(
                        '${Money.currency.symbol} ${Money.currency.label} · ${Money.currency.code}'
                        '${Money.currency == FiatCurrency.usd ? '' : '  (1 USD ≈ ${Money.usdRate.toStringAsFixed(2)})'}',
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => _currency(context),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              SectionTitle(context.tr('settings.about')),
              const SizedBox(height: 12),
              GlassCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.verified_outlined),
                      title: const Text('Mizu Wallet'),
                      subtitle: Text('${context.tr('settings.version')} 4.0.0 · Flutter 3.47.9\nAndroid API 36 · iOS 15+'),
                    ),
                    const Divider(indent: 58),
                    ListTile(
                      leading: const Icon(Icons.code_rounded),
                      title: Text(context.tr('settings.dataSource')),
                      subtitle: Text(context.tr('settings.dataSourceSub')),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              const CrashReportTile(),
              if (!controller.watchOnly && controller.address != null) ...[
                const SizedBox(height: 24),
                Center(
                  child: TextButton.icon(
                    onPressed: () => _delete(),
                    icon: Icon(Icons.delete_outline_rounded, color: context.tone.danger),
                    label: Text(context.tr('settings.deleteWallet'), style: TextStyle(color: context.tone.danger)),
                  ),
                ),
              ],
            ],
          ),
        ),
      );

  /// 计价货币选择：11 种常用法币，选中即全局生效（汇率来自公开接口，失败退回 USD）。
  void _currency(BuildContext context) {
    showLiquidSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      backgroundColor: context.tone.surface,
      builder: (sheetContext) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(sheetContext).size.height * 0.72),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 10),
                child: Row(
                  children: [
                    Text(context.tr('settings.currency'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                    const Spacer(),
                    Text('1 USD ≈ ${Money.usdRate.toStringAsFixed(2)} ${Money.currency.code}',
                        style: TextStyle(fontSize: 11, color: sheetContext.tone.textFaint)),
                  ],
                ),
              ),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 12),
                  itemCount: FiatCurrency.values.length,
                  separatorBuilder: (_, _) => const Divider(indent: 56, height: 1),
                  itemBuilder: (_, index) {
                    final item = FiatCurrency.values[index];
                    final selected = item == Money.currency;
                    return ListTile(
                      leading: SizedBox(
                        width: 28,
                        child: Text(item.symbol, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                      ),
                      title: Text(item.label),
                      subtitle: Text('${item.code} · 1 USD ≈ ${(Money.rates[item.code] ?? 1).toStringAsFixed(2)}',
                          style: const TextStyle(fontSize: 11)),
                      trailing: selected ? Icon(Icons.check_circle_rounded, color: sheetContext.tone.accent) : null,
                      onTap: () async {
                        await Money.setCurrency(item);
                        Money.notifyChanged();
                        if (sheetContext.mounted) Navigator.pop(sheetContext);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _language(BuildContext context) {
    showLiquidSheet<void>(
      context: context,
      showDragHandle: true,
      backgroundColor: context.isDark ? AppColors.card : Colors.white,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.language_rounded),
              title: Text(context.tr('settings.languageZh')),
              trailing: controller.locale.languageCode == 'zh'
                  ? Icon(Icons.check_circle_rounded, color: sheetContext.tone.success)
                  : null,
              onTap: () {
                Navigator.pop(sheetContext);
                controller.setLanguage('zh');
              },
            ),
            ListTile(
              leading: const Icon(Icons.language_rounded),
              title: Text(context.tr('settings.languageEn')),
              trailing: controller.locale.languageCode == 'en'
                  ? Icon(Icons.check_circle_rounded, color: sheetContext.tone.success)
                  : null,
              onTap: () {
                Navigator.pop(sheetContext);
                controller.setLanguage('en');
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _export() async {
    final input = TextEditingController();
    final password = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('settings.verifyPassword')),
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
    if (password == null || password.isEmpty || !mounted) return;
    // 助记词必须先解密成功再跳转：如果在加载弹窗期间 push 新页面，
    // 弹窗的 finally 会把栈顶（助记词页）pop 掉，弹窗本身永久残留 → 应用卡死。
    String? mnemonic;
    await _withLoading(
      () async {
        mnemonic = await controller.exportMnemonic(password);
      },
      context.tr('common.verifying'),
    );
    if (!mounted) return;
    final words = mnemonic;
    if (words == null || words.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('unlock.wrongPassword'))),
      );
      return;
    }
    // 设备被 root / 注入时，助记词一旦显示就可能被同机程序读到 —— 这是
    // 不可逆的损失，所以多问一次，并把「更安全的做法」直接写出来。
    final report = integrity ?? await IntegrityService.scan();
    if (report.isCompromised && mounted) {
      final proceed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          icon: Icon(Icons.gpp_bad_rounded, color: dialogContext.tone.danger),
          title: Text(context.tr('integrity.exportTitle')),
          content: Text(context.tr('integrity.exportBody')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: Text(context.tr('common.cancel')),
            ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: dialogContext.tone.danger),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: Text(context.tr('integrity.exportAnyway')),
            ),
          ],
        ),
      );
      if (proceed != true || !mounted) return;
    }
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => MnemonicRevealScreen(mnemonic: words)),
    );
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('settings.deleteTitle')),
        content: Text(context.tr('settings.deleteBody')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: Text(context.tr('common.cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.tone.danger),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(context.tr('settings.confirmDelete')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    // 高危操作：删除钱包必须先验证支付密码。
    final password = await _promptPassword();
    if (password == null || password.isEmpty || !mounted) return;
    var verified = false;
    await _withLoading(
      () async => verified = await controller.verifyPassword(password),
      context.tr('common.verifying'),
    );
    if (!verified) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('unlock.wrongPassword'))));
      }
      return;
    }
    await controller.deleteWallet(controller.address!);
  }

  /// 弹出支付密码校验框，返回用户输入（取消返回 null）。
  Future<String?> _promptPassword() async {
    final input = TextEditingController();
    try {
      return await showDialog<String>(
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
    } finally {
      // 明文密码控制器必须释放，否则密码会一直留在内存里。
      input.dispose();
    }
  }

  /// 一行「凭据 + 状态」。副标题就是状态本身，右边箭头表示点进去能管理。
  Widget _credentialTile({
    required IconData icon,
    required String title,
    required bool on,
    required bool busy,
    required VoidCallback onTap,
    String? note,
  }) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      leading: Icon(icon),
      title: Text(title),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          note ?? context.tr(on ? 'settings.credStateOn' : 'settings.credStateOff'),
          style: TextStyle(
            fontSize: 11.5,
            height: 1.4,
            color: on ? context.tone.textSoft : context.tone.textFaint,
          ),
        ),
      ),
      trailing: busy
          ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2))
          : const Icon(Icons.chevron_right_rounded),
      onTap: (controller.watchOnly || busy) ? null : onTap,
    );
  }

  /// 「这个操作要不要验」的开关。
  ///
  /// 一种快捷凭据都没录入时开关是灰的：点开了也没东西可用，只会让人
  /// 以为坏了。副标题会写明当前实际会用哪一种。
  Widget _usageTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required String shortcut,
    required ValueChanged<bool> onChanged,
  }) {
    final ready = hasBio || hasPattern;
    return SwitchListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      secondary: Icon(icon),
      title: Text(title),
      subtitle: Text(
        ready ? subtitle.replaceFirst('{m}', shortcut) : context.tr('settings.noQuickHint'),
        style: TextStyle(fontSize: 11.5, height: 1.4, color: context.tone.textFaint),
      ),
      value: ready && value,
      onChanged: (controller.watchOnly || busyAction != null || !ready) ? null : onChanged,
    );
  }

  /// 当前会实际被问到的方式，写进副标题，免得用户猜。
  String get _shortcutName => hasBio
      ? context.tr('settings.methodBiometric')
      : hasPattern
          ? context.tr('settings.methodPattern')
          : context.tr('settings.methodPassword');

  Future<void> _toggleUsage(CredentialUsage usage, bool value) async {
    final target = controller.address;
    // 只改标记，不动凭据：关掉「打开 App 时」不代表要把指纹删掉。
    await controller.setUsage(usage, value, address: target);
    if (!mounted) return;
    await _refreshSecurity();
  }

  /// 管理图案：没录入就录入，已录入则给「重设 / 删除」。
  Future<void> _managePattern() async {
    if (!hasPattern) {
      await _createPattern();
      return;
    }
    final action = await _actionSheet(
      context.tr('settings.methodPattern'),
      [
        (value: 'reset', label: context.tr('settings.patternReset'), icon: Icons.refresh_rounded, danger: false),
        (value: 'remove', label: context.tr('settings.credRemove'), icon: Icons.delete_outline_rounded, danger: true),
      ],
    );
    if (!mounted) return;
    if (action == 'reset') await _createPattern();
    if (action == 'remove') await _removeCredential(CredentialKind.pattern);
  }

  Future<void> _createPattern() async {
    final password = await _promptPassword();
    if (password == null || password.isEmpty || !mounted) return;
    final ok = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => PatternSetupPage(controller: controller, password: password)),
    );
    if (!mounted) return;
    await _refreshSecurity();
    if (ok == true && mounted) _toast(context.tr('settings.patternEnabledHint'));
  }

  /// 管理指纹：没录入就录入，已录入则给「重新录入 / 删除」。
  Future<void> _manageBiometric() async {
    if (!hasBio) {
      await _enrollBiometric();
      return;
    }
    final action = await _actionSheet(
      context.tr('settings.methodBiometric'),
      [
        (value: 'renew', label: context.tr('settings.bioRenew'), icon: Icons.refresh_rounded, danger: false),
        (value: 'remove', label: context.tr('settings.credRemove'), icon: Icons.delete_outline_rounded, danger: true),
      ],
    );
    if (!mounted) return;
    if (action == 'renew') await _enrollBiometric();
    if (action == 'remove') await _removeCredential(CredentialKind.biometric);
  }

  Future<void> _enrollBiometric() async {
    final available = await BiometricService.instance.available();
    if (!mounted) return;
    if (!available) {
      _toast(context.tr('bio.unavailable'));
      return;
    }
    // 录指纹要把密码交给硬件密钥托管，所以必须先证明是本人。
    final password = await _promptPassword();
    if (password == null || password.isEmpty || !mounted) return;
    setState(() {
      busyAction = 'bio';
      busyNote = context.tr('bio.enabling');
    });
    var enabled = false;
    Object? failure;
    try {
      enabled = await controller.enableBiometricWithPassword(password);
    } catch (error) {
      failure = error;
    } finally {
      if (mounted) {
        setState(() {
          busyAction = null;
          busyNote = null;
        });
      }
    }
    if (!mounted) return;
    if (failure != null) {
      _toast(context.tr(failure is VaultException ? 'unlock.wrongPassword' : 'bio.enableFailed'));
      return;
    }
    if (!enabled) {
      // 用户在系统弹窗里取消：什么都没写，界面必须回到真实状态。
      await _refreshSecurity();
      if (mounted) _toast(context.tr('bio.cancelled'));
      return;
    }
    await _refreshSecurity();
    if (mounted) _toast(context.tr('onboard.bioEnabled'));
  }

  /// 删除一种凭据。删除必须验支付密码 —— 手机被别人拿着时，
  /// 不能顺手就把防线拆了。
  Future<void> _removeCredential(CredentialKind kind) async {
    final password = await _promptPassword();
    if (password == null || password.isEmpty || !mounted) return;
    setState(() {
      // 与 _credentialTile 的行标记保持一致（'bio' / 'pattern'），
      // 否则删除指纹时转圈会落到一个没人认领的 key 上，界面像卡住了。
      busyAction = kind == CredentialKind.biometric ? 'bio' : 'pattern';
      busyNote = context.tr('common.verifying');
    });
    var verified = false;
    try {
      verified = await controller.verifyPassword(password);
    } finally {
      if (mounted) setState(() => busyNote = null);
    }
    if (!mounted) return;
    if (!verified) {
      if (mounted) setState(() => busyAction = null);
      _toast(context.tr('unlock.wrongPassword'));
      return;
    }
    try {
      await controller.removeCredential(kind);
    } finally {
      if (mounted) setState(() => busyAction = null);
    }
    await _refreshSecurity();
    if (!mounted) return;
    _toast(context.tr('settings.credRemoved'));
  }

  /// 只放「管理动作」的底部弹层。
  Future<String?> _actionSheet(
    String title,
    List<({String value, String label, IconData icon, bool danger})> actions,
  ) {
    return showLiquidSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(title, style: sheetContext.text.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
              ),
            ),
            for (final action in actions)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                leading: Icon(action.icon, color: action.danger ? sheetContext.tone.danger : null),
                title: Text(
                  action.label,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: action.danger ? sheetContext.tone.danger : null,
                  ),
                ),
                onTap: () => Navigator.pop(sheetContext, action.value),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  /// 全屏遮罩：PBKDF2 派生需要数秒，绝不让用户干等无反馈。
  /// 只关闭自己弹出的那个弹窗：直接 Navigator.pop 会 pop 掉栈顶路由，
  /// 若 task 期间 push 了新页面，弹窗就会永久残留（应用卡死）。
  Future<void> _withLoading(Future<void> Function() task, String label) async {
    BuildContext? dialogContextRef;
    unawaited(
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) {
          dialogContextRef = dialogContext;
          return PopScope(
            canPop: false,
            child: Dialog(
              backgroundColor: Colors.transparent,
              child: Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: context.tone.surface,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                  border: Border.all(color: context.tone.line),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 18),
                    Text(label, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
    try {
      await task();
    } catch (exception) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(exception.toString())));
      }
    } finally {
      // 弹窗 context 在首帧构建后才可用，这里等一帧再取。
      if (dialogContextRef == null) {
        await WidgetsBinding.instance.endOfFrame;
      }
      final dialogContext = dialogContextRef;
      if (dialogContext != null && dialogContext.mounted) {
        Navigator.of(dialogContext).pop();
      }
    }
  }
}

class _SecuritySheet extends StatelessWidget {
  const _SecuritySheet();
  @override
  Widget build(BuildContext context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
          children: [
            Text(context.tr('sec.modelTitle'), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
            const SizedBox(height: 20),
            ListTile(leading: const Icon(Icons.shuffle_rounded), title: Text(context.tr('sec.randomness')), subtitle: Text(context.tr('sec.randomnessDesc'))),
            ListTile(leading: const Icon(Icons.enhanced_encryption_outlined), title: Text(context.tr('sec.encryption')), subtitle: Text(context.tr('sec.encryptionDesc'))),
            ListTile(leading: const Icon(Icons.phone_android_rounded), title: Text(context.tr('sec.platform')), subtitle: Text(context.tr('sec.platformDesc'))),
            ListTile(leading: const Icon(Icons.draw_outlined), title: Text(context.tr('sec.signing')), subtitle: Text(context.tr('sec.signingDesc'))),
            ListTile(leading: const Icon(Icons.warning_amber_rounded), title: Text(context.tr('sec.important')), subtitle: Text(context.tr('sec.importantDesc'))),
          ],
        ),
      );
}

class MnemonicRevealScreen extends StatefulWidget {
  const MnemonicRevealScreen({super.key, required this.mnemonic});
  final String mnemonic;
  @override
  State<MnemonicRevealScreen> createState() => _MnemonicRevealScreenState();
}

class _MnemonicRevealScreenState extends State<MnemonicRevealScreen> {
  /// 防截屏保护的释放函数（引用计数：查看助记词不会关闭钱包整体的防截屏）。
  Future<void> Function()? _releaseSecure;

  @override
  void initState() {
    super.initState();
    _releaseSecure = SecureFlag.acquire();
  }

  @override
  void dispose() {
    _releaseSecure?.call();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final words = widget.mnemonic.split(' ');
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('settings.backupMnemonic'))),
      body: AppBackground(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(22),
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: context.tone.danger.withValues(alpha: 0.09), borderRadius: BorderRadius.circular(18)),
                child: Text(context.tr('settings.mnemonicWarning'), style: TextStyle(color: context.tone.danger, height: 1.5)),
              ),
              const SizedBox(height: 20),
              GlassCard(
                // 用 LayoutBuilder 按实际可用宽度算格子宽度：
                // 固定魔法数 (screenWidth - 94)/3 扣掉内边距后仍超出可用宽度，
                // 任何屏幕宽度下第三列都会换行。
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    const spacing = 10.0;
                    final cellWidth = (constraints.maxWidth - spacing * 2) / 3;
                    return Wrap(
                      spacing: spacing,
                      runSpacing: spacing,
                      children: List.generate(words.length, (index) => Container(
                            width: cellWidth,
                            padding: const EdgeInsets.symmetric(vertical: 12),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: context.colors.primary.withValues(alpha: 0.06), borderRadius: BorderRadius.circular(12)),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text('${index + 1}. ${words[index]}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                            ),
                          )),
                    );
                  },
                ),
              ),
              const SizedBox(height: 20),
              OutlinedButton.icon(
                onPressed: () {
                  // 助记词属于最高敏感内容：走统一入口，60 秒后自动清空剪贴板。
                  copyToClipboard(context, widget.mnemonic, message: context.tr('settings.mnemonicCopyRisk'), sensitive: true);
                },
                icon: const Icon(Icons.copy_rounded),
                label: Text(context.tr('common.copy')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
