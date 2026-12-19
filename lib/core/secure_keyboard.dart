import '../widgets/sheets.dart';
import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';

/// 密码输入统一走系统输入法 + 遮盖显示（应用已开启 FLAG_SECURE 防截屏）。
/// 历史上的自绘安全键盘已按用户要求移除。
abstract final class SecureKeyboard {
  /// 底部弹层形式请求密码。返回 null 表示用户取消。
  static Future<String?> ask(
    BuildContext context, {
    required String title,
    String? subtitle,
    String confirmLabel = '',
  }) async {
    final controller = TextEditingController();
    // 明文密码控制器必须在弹窗关闭后释放：
    // 忘记 dispose 会让密码一直留在内存里，也让输入框监听器泄漏。
    try {
      return await showLiquidSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: context.isDark ? AppColors.card : Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(sheetContext).viewInsets.bottom),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        title,
                        style: sheetContext.text.titleLarge?.copyWith(fontWeight: FontWeight.w900),
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      icon: const Icon(Icons.close_rounded),
                    ),
                  ],
                ),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(
                      subtitle,
                      style: TextStyle(fontSize: 12, height: 1.5, color: sheetContext.colors.onSurfaceVariant),
                    ),
                  ),
                TextField(
                  controller: controller,
                  autofocus: true,
                  obscureText: true,
                  enableSuggestions: false,
                  autocorrect: false,
                  keyboardType: TextInputType.visiblePassword,
                  decoration: InputDecoration(
                    hintText: sheetContext.tr('kb.enterPassword'),
                    prefixIcon: const Icon(Icons.lock_outline_rounded),
                  ),
                  onSubmitted: (value) => Navigator.pop(sheetContext, value),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        child: Text(sheetContext.tr('common.cancel')),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () => Navigator.pop(sheetContext, controller.text),
                        child: Text(confirmLabel.isEmpty ? sheetContext.tr('common.confirm') : confirmLabel),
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
    } finally {
      // 明文密码控制器必须在弹窗关闭后释放：
      // 忘记 dispose 会让密码一直留在内存里，也让输入框监听器泄漏。
      controller.dispose();
    }
  }
}
