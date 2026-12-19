import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'common.dart';
import 'sheets.dart';

/// "最近错误报告"：仅当本地存在崩溃记录时显示。
/// 用户可直接复制错误文本反馈给开发者。
class CrashReportTile extends StatefulWidget {
  const CrashReportTile({super.key});
  @override
  State<CrashReportTile> createState() => _CrashReportTileState();
}

class _CrashReportTileState extends State<CrashReportTile> {
  String? _log;

  @override
  void initState() {
    super.initState();
    // SharedPreferences 读取可能失败（如存储不可用）：
    // 未捕获的异常会成为未处理 Future 错误，必须兜住。
    SharedPreferences.getInstance().then((preferences) {
      final log = preferences.getString('mizu_crash_log');
      if (log != null && log.isNotEmpty && mounted) setState(() => _log = log);
    }).catchError((Object _) {
      // 读不到崩溃日志不影响主流程。
    });
  }

  Future<void> _clear() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.remove('mizu_crash_log');
    if (mounted) setState(() => _log = null);
  }

  void _showDetail() {
    showLiquidSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: context.isDark ? AppColors.card : Colors.white,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.tr('crash.title'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
              const SizedBox(height: 14),
              Container(
                constraints: const BoxConstraints(maxHeight: 320),
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: context.colors.onSurface.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: SingleChildScrollView(
                  child: SelectableText(_log ?? '',
                      style: const TextStyle(fontSize: 11.5, height: 1.5, fontFamily: 'monospace')),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: _log ?? ''));
                        ScaffoldMessenger.of(sheetContext).showSnackBar(
                          SnackBar(content: Text(context.tr('crash.copied'))),
                        );
                      },
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: Text(context.tr('crash.copy')),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(sheetContext);
                        _clear();
                      },
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      label: Text(context.tr('crash.clear')),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_log == null) return const SizedBox.shrink();
    return GlassCard(
      padding: EdgeInsets.zero,
      child: ListTile(
        leading: const Icon(Icons.bug_report_rounded, color: AppColors.warning),
        title: Text(context.tr('crash.tile'), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
        subtitle: Text(context.tr('crash.tileDesc'), style: const TextStyle(fontSize: 11.5)),
        trailing: const Icon(Icons.chevron_right_rounded),
        onTap: _showDetail,
      ),
    );
  }
}
