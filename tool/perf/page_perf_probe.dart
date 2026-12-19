// 大页面「首帧成本 / 滚动帧成本」探针。
//
// 用途：用户反馈「其他大页面又卡、动画又跟狗屎一样」。抱怨不能靠猜，
// 先量出来到底贵在哪：一帧里建了多少 Element、滚动每帧多少毫秒。
//
// 跑法：flutter test tool/perf/page_perf_probe.dart
// 输出：`PERF|页面|elements=..|firstMs=..|scrollP50=..|scrollP90=..`
//
// 指标口径：
// - elements：settle 后整棵树的 Element 数。一次性全建 vs 懒加载差在这里。
// - firstMs：pumpWidget + 首帧的墙钟耗时（build+layout+paint，测试环境无 GPU，
//   绝对值比真机乐观，但同一台机器前后对比有效）。
// - scrollP50/P90：连续拖动的每帧耗时中位数 / 90 分位。P90 才是「卡一下」。
//
// 所有页面测量前先跑一次预热（同一进程里 JIT 与字体缓存只暖一次），
// 否则排在最前的页面会凭空多出 300ms，看起来像它最慢。
library;

// 探针脚本，跑在 flutter test 环境里，允许使用 test-only API。
// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_config.dart';
import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/core/launchpad_prefs.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/dapp_screen.dart';
import 'package:mizu_wallet/screens/explorer_screen.dart';
import 'package:mizu_wallet/screens/launch_detail_screen.dart';
import 'package:mizu_wallet/screens/launchpad_screen.dart';
import 'package:mizu_wallet/screens/multisig_screen.dart';
import 'package:mizu_wallet/screens/settings_screen.dart';
import 'package:mizu_wallet/screens/swap_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LaunchpadConfig.instance.configureForTest();
    LaunchpadPrefs.instance.configureForTest(
      quickAmounts: LaunchpadPrefs.defaultQuickAmounts,
      slippageBps: 500,
    );
  });

  Widget wrap(Widget page) => MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: page,
      );

  Future<void> warm(WidgetTester tester) async {
    await tester.pumpWidget(wrap(SettingsScreen(controller: WalletController())));
    await tester.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 6; i++) {
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -40),
          warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> probe(WidgetTester tester, String name, Widget page) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await warm(tester);

    final build = Stopwatch()..start();
    await tester.pumpWidget(wrap(page));
    await tester.pump();
    build.stop();
    await tester.pump(const Duration(milliseconds: 320));
    final first = tester.allElements.length;

    // 用一次真实 fling 触发惯性滚动，再逐帧计时。
    // 旧写法每帧都 drag 一次（每次都 down/move/up），测到的是手势开销
    // 而不是滚动本身，P90 会被噪声顶高。
    await tester.fling(find.byType(Scrollable).first, const Offset(0, -300), 1400,
        warnIfMissed: false);
    final frames = <double>[];
    for (var i = 0; i < 40; i++) {
      final sw = Stopwatch()..start();
      await tester.pump(const Duration(milliseconds: 16));
      sw.stop();
      // 前 4 帧含惯性启动与首批建树，排除掉。
      if (i >= 4) frames.add(sw.elapsedMicroseconds / 1000);
    }
    frames.sort();
    double pick(double q) => frames[(frames.length * q).clamp(0, frames.length - 1).toInt()];

    // ignore: avoid_print
    print('PERF|$name|elements=$first|firstMs=${build.elapsedMilliseconds}'
        '|scrollP50=${pick(0.5).toStringAsFixed(2)}'
        '|scrollP90=${pick(0.9).toStringAsFixed(2)}'
        '|max=${frames.last.toStringAsFixed(2)}');
  }

  testWidgets('dapp', (t) async => probe(t, 'dapp', DappScreen(controller: WalletController())));
  testWidgets('swap', (t) async => probe(t, 'swap', SwapScreen(controller: WalletController())));
  testWidgets('explorer', (t) async => probe(t, 'explorer', ExplorerScreen(controller: WalletController())));
  testWidgets('launchpad', (t) async => probe(t, 'launchpad', LaunchpadScreen(controller: WalletController())));
  testWidgets('launchDetail',
      (t) async => probe(t, 'launchDetail', LaunchDetailScreen(controller: WalletController(), coin: kDemoLaunchCoins.first)));
  testWidgets('multisig', (t) async => probe(t, 'multisig', MultisigScreen(controller: WalletController())));
  testWidgets('settings', (t) async => probe(t, 'settings', SettingsScreen(controller: WalletController())));
}
