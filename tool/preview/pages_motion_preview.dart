// 大页面「切换动画」离屏验帧。
//
// 目的：读代码看不出动效对不对（位移方向、重影、滑块超界都只在中间帧暴露）。
// 这里把切换过程按 60/120/240/400ms 逐帧截图，人眼过一遍。
//
// 用法：flutter test tool/preview/pages_motion_preview.dart --update-goldens
// 产物：tool/preview/out/pages_*.png
library;

// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/core/launchpad_repository.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/dapp_screen.dart';
import 'package:mizu_wallet/screens/launch_detail_screen.dart';
import 'package:mizu_wallet/screens/launchpad_screen.dart';
import 'package:mizu_wallet/screens/swap_screen.dart';
import 'package:mizu_wallet/screens/home_shell.dart';
import 'package:mizu_wallet/screens/wallet_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _loadFont(String family, List<String> paths) async {
  final loader = FontLoader(family);
  var any = false;
  for (final p in paths) {
    final f = File(p);
    if (!f.existsSync()) continue;
    any = true;
    loader.addFont(Future.value(ByteData.sublistView(Uint8List.fromList(await f.readAsBytes()))));
  }
  if (any) await loader.load();
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await _loadFont('Roboto', [
      '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      '/tmp/mizu_fonts/NotoSansSC-Regular.otf',
    ]);
    await _loadFont('MaterialIcons', [
      '/opt/flutter_new/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ]);
    await _loadFont('monospace', ['/usr/share/fonts/truetype/noto/NotoSansMono-Regular.ttf']);
  });

  Future<void> pumpPage(
    WidgetTester tester,
    Widget page, {
    int settleMs = 600,
    GlobalKey<NavigatorState>? navKey,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navKey,
      debugShowCheckedModeBanner: false,
      // 主题里的 labelLarge / titleLarge 没显式指定字族，测试环境默认字体
      // 只有 Ahem，会把按钮和 AppBar 标题渲染成豆腐块。把整棵 textTheme
      // 指向已加载的 Roboto（内含中文字形），截图才反映真机观感。
      theme: () {
        final base = AppTheme.dark();
        final themed = base.textTheme.apply(fontFamily: 'Roboto');
        // AppBar 的 titleTextStyle 是构建主题时从**旧** textTheme 拷过去的，
        // 只换 textTheme 不会影响它 —— 标题会继续用测试环境的 Ahem 画成实心块。
        // 按钮的 `styleFrom(textStyle: TextStyle(...))` 是裸 TextStyle，
        // 不带 fontFamily，Text 会落到 DefaultTextStyle —— 测试环境里那是
        // Ahem，于是按钮文字变成一排便当块。真机不受影响，但交付图不能这样。
        ButtonStyle? fix(ButtonStyle? style) => style?.copyWith(
              textStyle: WidgetStatePropertyAll(
                (style.textStyle?.resolve(const <WidgetState>{}) ?? const TextStyle())
                    .copyWith(fontFamily: 'Roboto'),
              ),
            );

        return base.copyWith(
          textTheme: themed,
          appBarTheme: base.appBarTheme.copyWith(
            titleTextStyle: themed.titleLarge,
          ),
          filledButtonTheme: FilledButtonThemeData(
            style: fix(base.filledButtonTheme.style),
          ),
          elevatedButtonTheme: ElevatedButtonThemeData(
            style: fix(base.elevatedButtonTheme.style),
          ),
          outlinedButtonTheme: OutlinedButtonThemeData(
            style: fix(base.outlinedButtonTheme.style),
          ),
          textButtonTheme: TextButtonThemeData(
            style: fix(base.textButtonTheme.style),
          ),
        );
      }(),
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: page,
    ));
    await tester.pump();
    if (settleMs > 0) await tester.pump(Duration(milliseconds: settleMs));
  }

  /// 点一组时间点各截一帧。
  Future<void> strip(WidgetTester tester, String name, List<int> steps) async {
    var elapsed = 0;
    for (final ms in steps) {
      await tester.pump(Duration(milliseconds: ms - elapsed));
      elapsed = ms;
      await expectLater(find.byType(MaterialApp), matchesGoldenFile('out/pages_${name}_$ms.png'));
    }
  }

  testWidgets('底部 Tab：钱包 → 兑换（淡入上浮，不缩放）', (tester) async {
    await pumpPage(tester, HomeShell(controller: WalletController()));
    final shell = tester.state<HomeShellState>(find.byType(HomeShell));
    shell.selectTab(1);
    await strip(tester, 'hometab', [0, 60, 120, 180, 240]);
  });

  testWidgets('页面转场：首页 → 兑换（水平推入）', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await pumpPage(
      tester,
      WalletScreen(
        controller: WalletController(),
        onOpenActivity: () {},
      ),
      navKey: nav,
    );

    nav.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => SwapScreen(controller: WalletController()),
      ),
    );
    // 第一帧提交导航，第二帧才是转场首帧。
    await tester.pump();
    await tester.pump();
    await strip(tester, 'page_push', [0, 60, 130, 200, 300]);
  });

  testWidgets('详情页主 Tab：图表 → 流动性', (tester) async {
    await pumpPage(
      tester,
      LaunchDetailScreen(
        controller: WalletController(),
        coin: kDemoLaunchCoins.first,
        repository: const DemoLaunchpadRepository(),
      ),
    );
    await tester.tap(find.descendant(
      of: find.byKey(const ValueKey<String>('launch-main-tabs')),
      matching: find.text('流动性'),
    ));
    await strip(tester, 'detail_tab', [0, 70, 140, 260, 420]);
  });

  testWidgets('应用页首屏：卡片错峰入场', (tester) async {
    await pumpPage(tester, DappScreen(controller: WalletController()), settleMs: 0);
    await strip(tester, 'dapp_in', [0, 90, 180, 300, 480]);
  });

  testWidgets('打狗首页：新币 → 即将打满', (tester) async {
    await pumpPage(
      tester,
      LaunchpadScreen(
        controller: WalletController(),
        repository: const DemoLaunchpadRepository(),
      ),
    );
    await tester.tap(find.descendant(
      of: find.byKey(const ValueKey<String>('launchpad-tabs')),
      matching: find.text('即将打满'),
    ));
    await strip(tester, 'launchpad_tab', [0, 80, 160, 300, 460]);
  });

  testWidgets('兑换页：报价行翻页', (tester) async {
    await pumpPage(tester, SwapScreen(controller: WalletController()), settleMs: 0);
    await strip(tester, 'swap_in', [0, 110, 240, 400]);
  });
}
