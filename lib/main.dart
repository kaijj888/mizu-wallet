import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/currency.dart';
import 'core/launchpad_config.dart';
import 'core/onchain/market_snapshot.dart';
import 'l10n/app_localizations.dart';
import 'state/wallet_controller.dart';

/// 最近一次未捕获异常（设置页"最近错误报告"可查看）。
/// 记录本地，帮助用户直接反馈错误文本。
Future<void> _recordCrash(String text) async {
  try {
    final preferences = await SharedPreferences.getInstance();
    final previous = preferences.getString('mizu_crash_log') ?? '';
    final entry = '${DateTime.now().toIso8601String().substring(0, 19)}\n$text';
    // 只保留最近两条，防止无限膨胀
    final parts = previous.split('\n———\n');
    final keep = parts.length <= 1 ? entry : '${parts.last}\n———\n$entry';
    await preferences.setString('mizu_crash_log', keep.length > 4000 ? keep.substring(keep.length - 4000) : keep);
  } catch (_) {
    // 记录失败静默忽略
  }
}

void main() {
  runZonedGuarded(() async {
    WidgetsFlutterBinding.ensureInitialized();
    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
    SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      systemNavigationBarColor: Colors.transparent,
    ));

    // 框架异常：照常上报 + 落盘
    FlutterError.onError = (details) {
      FlutterError.presentError(details);
      _recordCrash(details.exception.toString());
    };
    // 未捕获的异步异常：落盘，绝不静默丢失
    PlatformDispatcher.instance.onError = (error, stack) {
      _recordCrash('async: $error');
      return true;
    };
    // 任何页面 build 出错时，显示友好错误卡而非灰屏
    ErrorWidget.builder = (details) => _FriendlyErrorPage(details: details);

    // 法币设置与汇率要在首帧前就位，否则首页会先按 USD 渲染再跳变。
    await Money.load();
    unawaited(Money.refreshRates());

    // 发射台官方 core 包配置要在首帧前读入：否则重启后 isConfigured 恒为
    // false，用户保存的配置不生效，链上数据源永远是死代码。
    await LaunchpadConfig.instance.load();

    // 真实行情快照（打包在 assets 里，由链上 SwapEvent 聚合而来）。
    // 加载失败不能让 App 起不来：打狗页会退回离线预览，其它页面不受影响。
    try {
      DexMarkets.snapshot = await DexMarketSnapshot.load();
    } catch (e) {
      debugPrint('onchain snapshot unavailable: $e');
    }

    final controller = WalletController();
    await controller.initialize();
    runApp(MizuApp(controller: controller));
  }, (error, stack) {
    debugPrint('Unhandled zone error: $error');
    _recordCrash('zone: $error');
  });
}

class _FriendlyErrorPage extends StatefulWidget {
  const _FriendlyErrorPage({required this.details});
  final FlutterErrorDetails details;
  @override
  State<_FriendlyErrorPage> createState() => _FriendlyErrorPageState();
}

class _FriendlyErrorPageState extends State<_FriendlyErrorPage> {
  bool showDetail = false;

  @override
  Widget build(BuildContext context) {
    final dark = MediaQuery.platformBrightnessOf(context) == Brightness.dark;
    final bg = dark ? const Color(0xFF05070D) : const Color(0xFFF4F6FA);
    final fg = dark ? Colors.white : const Color(0xFF0B0D12);
    final summary = widget.details.exception.toString();
    return Material(
      color: bg,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.error_outline_rounded, color: Colors.orange.shade300, size: 46),
                const SizedBox(height: 16),
                Text(AppLocalizations.tOf('error.pageBroken'), textAlign: TextAlign.center,
                    style: TextStyle(color: fg, fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 8),
                Text(AppLocalizations.tOf('error.pageBrokenHint'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: fg.withValues(alpha: 0.65), fontSize: 12.5, height: 1.5)),
                const SizedBox(height: 18),
                OutlinedButton(
                  onPressed: () => setState(() => showDetail = !showDetail),
                  child: Text(
                    AppLocalizations.tOf(showDetail ? 'error.hideDetails' : 'error.showDetails'),
                    style: TextStyle(color: fg),
                  ),
                ),
                if (showDetail) ...[
                  const SizedBox(height: 14),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 220),
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: fg.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: SingleChildScrollView(
                      child: Text(summary,
                          style: TextStyle(color: fg.withValues(alpha: 0.8), fontSize: 11, fontFamily: 'monospace')),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
