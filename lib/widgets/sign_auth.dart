import 'package:flutter/material.dart';

import '../core/pattern_lock.dart';
import '../core/secure_keyboard.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import 'sheets.dart';

/// 统一的「签名前确认」入口。
///
/// 转账、兑换、dApp、合约调用、多签补签全部走这里，而不是各自弹一个密码框：
/// 只要有一个入口自己收密码，用户设的「签名用指纹 / 图案」就等于没设。
///
/// 按当前钱包（或指定成员钱包）的**签名用途**决定问什么，并且一律带回落：
/// 指纹被取消或被系统作废 → 还有图案就用图案 → 再不行退到密码输入。
/// 任何一个环节都不能把用户堵在「签不了也退不出」的死角。
abstract final class SignAuth {
  /// 用户在图案弹层里明确选了「改用密码」。
  ///
  /// 不能直接返回 null：null 在调用方等于「用户放弃这笔操作」，
  /// 而这里要表达的是「换一条路继续签」。
  static const _usePassword = '__mizu_sign_use_password__';

  static Future<String?> ask(
    BuildContext context,
    WalletController controller, {
    required String title,
    String? subtitle,
    String? confirmLabel,
    /// 多签补签时是「成员钱包的地址」；为空表示当前钱包。
    String? address,
  }) async {
    final kind = await controller.methodFor(CredentialUsage.sign, address);
    if (!context.mounted) return null;

    switch (kind) {
      case CredentialKind.password:
        return SecureKeyboard.ask(context, title: title, subtitle: subtitle, confirmLabel: confirmLabel ?? '');

      case CredentialKind.biometric:
        final password = await controller.biometricSignPassword(address);
        if (password != null && password.isNotEmpty) return password;
        if (!context.mounted) return null;
        // 指纹被系统作废（换了录入的手指）时这条路永远过不去；
        // 用户取消则说明他想换一种方式。两种都往下走，不堵死。
        final invalid = controller.isBiometricInvalid(address);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr(invalid ? 'unlock.bioInvalid' : 'bio.cancelled'))),
        );
        final shortcuts = await controller.shortcutsFor(address: address);
        if (!context.mounted) return null;
        if (shortcuts.contains(CredentialKind.pattern)) {
          final drawn = await _askPattern(context, controller, address: address, title: title, subtitle: subtitle);
          if (drawn == null) return null;
          if (drawn != _usePassword) return drawn;
          if (!context.mounted) return null;
        }
        return SecureKeyboard.ask(context, title: title, subtitle: subtitle, confirmLabel: confirmLabel ?? '');

      case CredentialKind.pattern:
        final drawn = await _askPattern(context, controller, address: address, title: title, subtitle: subtitle);
        if (drawn == null) return null;
        if (drawn == _usePassword && context.mounted) {
          // 图案凭据损坏 / 用户就是想用密码：同样不能把人堵死在这里。
          return SecureKeyboard.ask(context, title: title, subtitle: subtitle, confirmLabel: confirmLabel ?? '');
        }
        return drawn;
    }
  }

  static Future<String?> _askPattern(
    BuildContext context,
    WalletController controller, {
    required String title,
    String? subtitle,
    String? address,
  }) {
    return showLiquidSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: context.isDark ? AppColors.card : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => _PatternConfirmSheet(
        controller: controller,
        address: address,
        title: title,
        subtitle: subtitle,
      ),
    );
  }
}

class _PatternConfirmSheet extends StatefulWidget {
  const _PatternConfirmSheet({
    required this.controller,
    required this.title,
    this.address,
    this.subtitle,
  });

  final WalletController controller;
  final String title;
  final String? subtitle;
  final String? address;

  @override
  State<_PatternConfirmSheet> createState() => _PatternConfirmSheetState();
}

class _PatternConfirmSheetState extends State<_PatternConfirmSheet> {
  final PatternLockController _lock = PatternLockController();
  bool _verifying = false;
  bool _wrong = false;

  Future<void> _onCompleted(List<int> path) async {
    if (_verifying) return;
    _lock.lock();
    setState(() {
      _verifying = true;
      _wrong = false;
    });
    try {
      final password = await widget.controller.patternPassword(path, widget.address);
      if (!mounted) return;
      if (password != null && password.isNotEmpty) {
        _lock.accept(hold: const Duration(milliseconds: 260));
        Navigator.pop(context, password);
        return;
      }
      _lock.reject();
      setState(() => _wrong = true);
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  @override
  void dispose() {
    _lock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text(widget.title,
                    style: context.text.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
              ),
              if (widget.subtitle != null) ...[
                const SizedBox(height: 4),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(widget.subtitle!,
                      style: TextStyle(fontSize: 12, height: 1.5, color: context.colors.onSurfaceVariant)),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                _wrong
                    ? context.tr('unlock.patternWrong')
                    : _verifying
                        ? context.tr('unlock.verifyingPattern')
                        : context.tr('sign.drawToConfirm'),
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: _wrong
                      ? context.tone.danger
                      : _verifying
                          ? context.tone.accent
                          : context.tone.textSoft,
                ),
              ),
              const SizedBox(height: 12),
              PatternLock(
                controller: _lock,
                enabled: !_verifying,
                onCompleted: _onCompleted,
                dotSize: 250,
              ),
              if (_verifying) ...[
                const SizedBox(height: 8),
                SizedBox(
                  width: 180,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(2),
                    child: LinearProgressIndicator(
                      minHeight: 2.5,
                      backgroundColor: context.tone.line,
                      color: context.tone.accent,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 6),
              // 永远留一条退路：图案凭据一旦损坏（例如在别处改过密码），
              // 没有这个按钮，用户会卡在「画不对也退不出」的死角。
              TextButton(
                onPressed: _verifying ? null : () => Navigator.pop(context, SignAuth._usePassword),
                child: Text(context.tr('sign.usePassword')),
              ),
            ],
          ),
        ),
      );
}
