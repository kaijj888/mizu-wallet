// README 展示图：统一深色主题、真实字体、无 debug 角标、@2x 分辨率。
//
// 之前一批预览图有两类问题：有的没套 AppTheme.dark()（打成浅色），
// 有的没把 textTheme 指向已加载字体（按钮/标题变成 Ahem 灰块）。
// 这份脚本专门给仓库门面出图，截图里的字必须是正常字形。
//
// 用法：
//   flutter test tool/preview/readme_shots_preview.dart --update-goldens
// 产物：tool/preview/out/readme_*.png (780×1688)

// ignore_for_file: invalid_use_of_visible_for_testing_member

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_config.dart';
import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/core/launchpad_prefs.dart';
import 'package:mizu_wallet/core/launchpad_repository.dart';
import 'package:mizu_wallet/core/onchain/live_swap_feed.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/dapp_screen.dart';
import 'package:mizu_wallet/screens/explorer_screen.dart';
import 'package:mizu_wallet/screens/launch_detail_screen.dart';
import 'package:mizu_wallet/screens/launchpad_screen.dart';
import 'package:mizu_wallet/screens/swap_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../test/sui_fixtures.dart';

Future<void> _loadFont(String family, List<String> paths) async {
  final loader = FontLoader(family);
  var any = false;
  for (final p in paths) {
    final f = File(p);
    if (!f.existsSync()) continue;
    loader.addFont(Future.value(
        ByteData.sublistView(Uint8List.fromList(await f.readAsBytes()))));
    any = true;
  }
  if (any) await loader.load();
}

Widget _themed(Widget home) {
  final base = AppTheme.dark();
  final themed = base.textTheme
      .apply(fontFamily: 'NotoSC', fontFamilyFallback: const ['NotoSC']);
  ButtonStyle? fix(ButtonStyle? style) => style?.copyWith(
        textStyle: WidgetStatePropertyAll(
          (style.textStyle?.resolve(const <WidgetState>{}) ?? const TextStyle())
              .copyWith(fontFamily: 'NotoSC', fontFamilyFallback: const ['NotoSC']),
        ),
      );
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    locale: const Locale('zh'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: base.copyWith(
      textTheme: themed,
      appBarTheme: base.appBarTheme.copyWith(titleTextStyle: themed.titleLarge),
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
    ),
    home: home,
  );
}

Future<void> _shoot(WidgetTester tester, String name, Widget page) async {
  tester.view.physicalSize = const Size(780, 1688);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_themed(page));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
  await expectLater(
      find.byType(MaterialApp), matchesGoldenFile('out/readme_$name.png'));
  // 卸页面停掉轮询 Timer，避免 testWidgets 报 pending timer。
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(milliseconds: 50));
  LiveSwapHub.instance.stop();
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await _loadFont('NotoSC', const [
      '/tmp/mizu_fonts/NotoSansSC-Regular.otf',
      '/tmp/mizu_fonts/NotoSansSC-Bold.otf',
    ]);
    await _loadFont('Roboto', const [
      '/tmp/mizu_fonts/NotoSansSC-Regular.otf',
      '/tmp/mizu_fonts/NotoSansSC-Bold.otf',
    ]);
    await _loadFont('MaterialIcons', const [
      '/opt/flutter_new/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ]);
    await _loadFont('monospace', const [
      '/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf',
    ]);
  });

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LaunchpadConfig.instance.configureForTest();
    LaunchpadPrefs.instance.configureForTest(
      quickAmounts: LaunchpadPrefs.defaultQuickAmounts,
      slippageBps: 500,
    );
    SuiApi.instance.clientForTest = suiMockClient();
    LiveSwapHub.instance.dispose();
  });

  tearDown(() {
    SuiApi.instance.clientForTest = null;
    LiveSwapHub.instance.dispose();
  });

  testWidgets('readme: swap', (tester) async {
    await _shoot(tester, 'swap', SwapScreen(controller: WalletController()));
  });

  testWidgets('readme: explorer', (tester) async {
    await _shoot(
        tester, 'explorer', ExplorerScreen(controller: WalletController()));
  });

  testWidgets('readme: launchpad', (tester) async {
    await _shoot(
      tester,
      'launchpad',
      LaunchpadScreen(
        controller: WalletController(),
        repository: const DemoLaunchpadRepository(),
      ),
    );
  });

  testWidgets('readme: launch_detail', (tester) async {
    await _shoot(
      tester,
      'launch_detail',
      LaunchDetailScreen(
        controller: WalletController(),
        coin: kDemoLaunchCoins.first,
        repository: const DemoLaunchpadRepository(),
      ),
    );
  });

  testWidgets('readme: dapp', (tester) async {
    await _shoot(tester, 'dapp', DappScreen(controller: WalletController()));
  });
}
