import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/models.dart';
import '../core/suins.dart';
import '../widgets/liquid_tabs.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// 收款页：一块深色品牌卡（白底二维码居中）+ 可复制地址。
///
/// 二维码在深色底上直接画会「糊成一团」，所以固定是「深色卡片 + 白色圆角
/// 承托 + 纯黑码点」，对比度拉满；尺寸按可用宽度自适应，320dp 也不会裁切。
///
/// 如果这个地址有默认 SuiNS 域名（`alice.sui`），页面会多出一张域名卡，
/// 并允许把二维码内容切成域名 —— 别人扫码后只需要解析一次就能转账。
class ReceiveScreen extends StatefulWidget {
  const ReceiveScreen({super.key, required this.address, this.network = 'mainnet'});
  final String address;
  final String network;

  @override
  State<ReceiveScreen> createState() => _ReceiveScreenState();
}

class _ReceiveScreenState extends State<ReceiveScreen> {
  /// 反向解析出来的默认域名，没有就是 null（页面自动少一块，不留空位）。
  String? _domain;

  /// 二维码里放域名而不是 0x 地址。
  bool _qrUsesName = false;

  String get address => widget.address;

  String get _qrData => _qrUsesName && _domain != null ? _domain! : address;

  @override
  void initState() {
    super.initState();
    // 反向解析只为展示，失败静默降级成纯地址页。
    SuiNs.reverse(address, network: widget.network).then((domain) {
      if (!mounted || domain == null) return;
      setState(() => _domain = domain);
    });
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('receive.title'))),
      body: AppBackground(
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(AppSpace.page, 12, AppSpace.page, 32),
            child: Column(
              children: [
                Text(
                  context.tr('receive.subtitle'),
                  textAlign: TextAlign.center,
                  style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w900),
                ),
                const SizedBox(height: 6),
                Text(
                  context.tr('receive.onlySui'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 12.5, color: tone.textSoft, height: 1.5),
                ),
                const SizedBox(height: 18),
                // 有域名时把「二维码里放什么」做成显式切换：
                // 藏在域名卡里的按钮用户不会去找。
                if (_domain != null) ...[
                  LiquidTabs<bool>(
                    value: _qrUsesName,
                    height: 34,
                    onChanged: (useName) => setState(() => _qrUsesName = useName),
                    tabs: [
                      LiquidTab(value: false, label: context.tr('receive.qrUseAddressTab')),
                      LiquidTab(value: true, label: context.tr('receive.qrUseNameTab')),
                    ],
                  ),
                  const SizedBox(height: 14),
                ],
                _qrCard(context),
                const SizedBox(height: 18),
                if (_domain != null) ...[
                  _nameCard(context),
                  const SizedBox(height: 12),
                ],
                _addressCard(context),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: () {
                    HapticFeedback.lightImpact();
                    final usingName = _qrUsesName && _domain != null;
                    copyToClipboard(
                      context,
                      usingName ? _domain! : address,
                      message: context.tr(usingName ? 'receive.nameCopied' : 'receive.copied'),
                    );
                  },
                  icon: const Icon(Icons.copy_rounded, size: 18),
                  label: Text(context.tr('receive.copyAddress')),
                  style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 54)),
                ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.verified_user_outlined, size: 14, color: tone.textFaint),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        context.tr('receive.localQr'),
                        style: TextStyle(fontSize: 11, color: tone.textFaint),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 深色品牌卡：品牌标识 + 白色二维码承托 + 收币提示。
  Widget _qrCard(BuildContext context) {
    final tone = context.tone;
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth.isFinite ? constraints.maxWidth : 320.0;
        // 卡片内边距 18 + 白底内边距 12，二维码再大就会在 320dp 上被裁掉。
        final qrSize = (available - 36 - 24).clamp(168.0, 236.0);
        final usingName = _qrUsesName && _domain != null;
        return Container(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
          decoration: BoxDecoration(
            gradient: tone.heroGradient,
            borderRadius: BorderRadius.circular(AppRadius.xl),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: tone.isDark ? 0.35 : 0.12),
                blurRadius: 28,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: Column(
            children: [
              Row(
                children: [
                  const MizuLogo(size: 24),
                  const SizedBox(width: 8),
                  const Text(
                    'Mizu',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 0.2),
                  ),
                  const Spacer(),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                    ),
                    child: Text(
                      usingName ? 'SuiNS' : 'SUI',
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Colors.white70, letterSpacing: 0.6),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(AppRadius.lg),
                ),
                child: QrImageView(
                  data: _qrData,
                  version: QrVersions.auto,
                  size: qrSize,
                  errorCorrectionLevel: QrErrorCorrectLevel.H,
                  backgroundColor: Colors.white,
                  gapless: true,
                  eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: AppColors.ink),
                  dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: AppColors.ink),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.info_outline_rounded, size: 13, color: Colors.white70),
                  const SizedBox(width: 5),
                  Flexible(
                    child: Text(
                      context.tr(usingName ? 'receive.nameQrHint' : 'receive.onlySui'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 11, height: 1.4, color: Colors.white70),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  /// SuiNS 域名卡：名字 → 地址的关系摊开写清楚，并允许把二维码切成域名。
  Widget _nameCard(BuildContext context) {
    final tone = context.tone;
    return GlassCard(
      radius: AppRadius.lg,
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: tone.success.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(AppRadius.xs),
                ),
                child: Text(
                  'SuiNS',
                  style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w900, letterSpacing: 0.4, color: tone.success),
                ),
              ),
              const SizedBox(width: 7),
              Text(
                context.tr('receive.yourName'),
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: tone.textFaint),
              ),
              const Spacer(),
              CopyButton(value: _domain!, tooltip: context.tr('receive.copyName')),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _domain!,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: -0.3),
          ),
          const SizedBox(height: 4),
          Text(
            context.trArgs('receive.namePointsTo', {'address': shortAddress(address, head: 10, tail: 8)}),
            style: TextStyle(fontSize: 11.5, height: 1.45, color: tone.textSoft),
          ),
        ],
      ),
    );
  }

  /// 地址卡：等宽字体换行展示 + 右侧一键复制，点整块也能复制。
  Widget _addressCard(BuildContext context) {
    final tone = context.tone;
    return GlassCard(
      radius: AppRadius.lg,
      padding: const EdgeInsets.fromLTRB(16, 12, 10, 14),
      onTap: () {
        HapticFeedback.selectionClick();
        copyToClipboard(context, address, message: context.tr('receive.copied'));
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                context.tr('receive.yourAddress'),
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: tone.textFaint),
              ),
              const Spacer(),
              CopyButton(value: address, tooltip: context.tr('receive.copyAddress')),
            ],
          ),
          const SizedBox(height: 6),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: SelectableText(
              address,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                height: 1.65,
                letterSpacing: 0.2,
                color: tone.text,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
