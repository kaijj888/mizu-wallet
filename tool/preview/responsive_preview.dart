// 多分辨率排版巡检：同一页面在 7 种屏幕尺寸下各渲染一张图，拼成对比表。
//
// 为什么要有这个：现有 adaptation_test 只报 `RenderFlex overflow`，
// 但「挤压、留白失衡、文字被省略号吃掉、平板上一行拉得过长」都不会抛异常，
// 单测看不见。这些只能靠出图用眼睛看。
//
// 用法：
//   flutter test tool/preview/responsive_preview.dart --update-goldens
// 产物：tool/preview/out/resp_<page>_<size>.png

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/core/launchpad_repository.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/dapp_screen.dart';
import 'package:mizu_wallet/screens/explorer_screen.dart';
import 'package:mizu_wallet/screens/home_shell.dart';
import 'package:mizu_wallet/screens/launch_detail_screen.dart';
import 'package:mizu_wallet/screens/launchpad_screen.dart';
import 'package:mizu_wallet/screens/settings_screen.dart';
import 'package:mizu_wallet/screens/swap_screen.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';

import '../../test/sui_fixtures.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

Widget _wrap(Widget child) {
  final base = ThemeData.dark(useMaterial3: true);
  return MaterialApp(
    locale: const Locale('zh'),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    theme: base.copyWith(
      textTheme: base.textTheme.apply(
        fontFamily: 'NotoSC',
        fontFamilyFallback: const ['NotoSC'],
      ),
      appBarTheme: base.appBarTheme.copyWith(
        titleTextStyle: base.appBarTheme.titleTextStyle?.copyWith(
          fontFamily: 'NotoSC',
          fontFamilyFallback: const ['NotoSC'],
        ),
      ),
    ),
    home: child,
  );
}

typedef _Page = ({String name, Widget Function() build});

void main() {
  group('响应式排版巡检', () {
    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      await _loadFont('NotoSC', const [
        '/tmp/mizu_fonts/NotoSansSC-Regular.otf',
        '/tmp/mizu_fonts/NotoSansSC-Bold.otf',
        '/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc',
      ]);
      await _loadFont('MaterialIcons', const [
        '/opt/flutter_new/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      ]);
      await _loadFont('monospace', const [
        '/usr/share/fonts/truetype/noto/NotoSansMono-Regular.ttf',
      ]);
      SuiApi.instance.clientForTest = suiMockClient();
    });

    tearDownAll(() {
      SuiApi.instance.clientForTest = null;
    });

    // 覆盖「小折叠外屏 → 大平板」。412 是主流旗舰，作为基准。
    const sizes = <(String, Size)>[
      ('280x653', Size(280, 653)), // Galaxy Fold 外屏
      ('320x568', Size(320, 568)), // iPhone SE 一代
      ('360x800', Size(360, 800)), // 主流安卓
      ('412x915', Size(412, 915)), // Pixel 7
      ('600x960', Size(600, 960)), // 折叠展开
      ('800x1280', Size(800, 1280)), // 平板
      ('960x600', Size(960, 600)), // 平板横屏
    ];

    final pages = <_Page>[
      (name: 'wallet', build: () => HomeShell(controller: WalletController())),
      (
        name: 'launchpad',
        build: () => LaunchpadScreen(
              controller: WalletController(),
              repository: const DemoLaunchpadRepository(),
            )
      ),
      (
        name: 'detail',
        build: () => LaunchDetailScreen(
              controller: WalletController(),
              coin: kDemoLaunchCoins.first,
              repository: const DemoLaunchpadRepository(),
              position: kDemoPositions[kDemoLaunchCoins.first.coinType],
            )
      ),
      (name: 'swap', build: () => SwapScreen(controller: WalletController())),
      (name: 'dapp', build: () => DappScreen(controller: WalletController())),
      (name: 'explorer', build: () => ExplorerScreen(controller: WalletController())),
      (name: 'settings', build: () => SettingsScreen(controller: WalletController())),
    ];

    for (final page in pages) {
      for (final (label, size) in sizes) {
        testWidgets('resp: ${page.name} @ $label', (tester) async {
          tester.view.devicePixelRatio = 1.0;
          tester.view.physicalSize = size;
          addTearDown(tester.view.reset);
          SharedPreferences.setMockInitialValues({});

          await tester.pumpWidget(_wrap(page.build()));
          // 有些页面带常驻动画（骨架屏 / 轮询指示），pumpAndSettle 会超时。
          // 这里推进固定时长，够让入场动画落位即可。
          for (var i = 0; i < 4; i++) {
            await tester.pump(const Duration(milliseconds: 250));
          }

          // 溢出会以异常形式抛到这里；先记下来但不 fail，让整组跑完，
          // 一次拿到「哪些尺寸有问题」的完整清单。
          final err = tester.takeException();
          if (err != null) {
            // ignore: avoid_print
            print('OVERFLOW ${page.name} @ $label -> ${err.toString().split('\n').first}');
          }

          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('out/resp_${page.name}_$label.png'),
          );
        });
      }
    }
  });
}
