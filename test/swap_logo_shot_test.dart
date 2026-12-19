/// 兑换页两行 logo 的可视核验截图。
///
/// 用法：`flutter test test/swap_logo_shot_test.dart --update-goldens`
/// 产物：`test/shots/swap_two_side_logos.png`
///
/// 背景：2026-11-08 用户截图显示兑换页买卖两行是同一个图标
/// （卖 CETUS / 买 SUI 都是绿色鲸鱼），根因是 `_tokenSelector` 里
/// `coinType` 写死成 `fromType`。这个文件只负责把界面截出来，
/// 断言在 `test/swap_avatar_direction_test.dart`。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/swap_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _loadFont(String family, List<String> paths) async {
  final loader = FontLoader(family);
  var any = false;
  for (final p in paths) {
    final f = File(p);
    if (!f.existsSync()) continue;
    loader.addFont(Future.value(ByteData.sublistView(Uint8List.fromList(await f.readAsBytes()))));
    any = true;
  }
  if (any) await loader.load();
}

void main() {
  group(
    '兑换页 logo 截图',
    () {
      setUpAll(() async {
        TestWidgetsFlutterBinding.ensureInitialized();
        await _loadFont('NotoSC', [
          '/tmp/mizu_fonts/NotoSansSC-Regular.otf',
          '/tmp/mizu_fonts/NotoSansSC-Bold.otf',
        ]);
        await _loadFont('MaterialIcons', [
          '/opt/flutter_new/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
        ]);
        await _loadFont('monospace', ['/usr/share/fonts/truetype/noto/NotoSansMono-Regular.ttf']);
      });

      testWidgets('shot: 兑换页买卖两行（图标必须各是各的）', (tester) async {
        tester.view.physicalSize = const Size(1080, 2340);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});

        final theme = ThemeData.dark(useMaterial3: true);
        await tester.pumpWidget(MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: theme.copyWith(
            textTheme: theme.textTheme.apply(
              fontFamily: 'NotoSC',
              fontFamilyFallback: const ['NotoSC'],
            ),
          ),
          home: SwapScreen(controller: WalletController()),
        ));
        await tester.pump();
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 150)));
        await tester.pumpAndSettle();

        await expectLater(
          find.byType(SwapScreen),
          matchesGoldenFile('shots/swap_two_side_logos.png'),
        );
      });

      // 复现用户那张截图：卖出 CETUS / 买入 SUI，两行图标必须是两只不同的币。
      testWidgets('shot: 卖出 CETUS / 买入 SUI', (tester) async {
        tester.view.physicalSize = const Size(1080, 2340);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});

        final theme = ThemeData.dark(useMaterial3: true);
        await tester.pumpWidget(MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: theme.copyWith(
            textTheme: theme.textTheme.apply(
              fontFamily: 'NotoSC',
              fontFamilyFallback: const ['NotoSC'],
            ),
          ),
          home: SwapScreen(controller: WalletController()),
        ));
        await tester.pump();
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 150)));
        await tester.pumpAndSettle();

        // 打开卖出侧选择器
        await tester.tap(find.text('SUI').first);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));

        // 在列表里找 CETUS（可能要先滚一屏）
        var cetus = find.text('CETUS');
        if (cetus.evaluate().isEmpty) {
          await tester.drag(find.byType(ListView).last, const Offset(0, -400));
          await tester.pump(const Duration(milliseconds: 300));
          cetus = find.text('CETUS');
        }
        await tester.tap(cetus.first);
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 600));
        // 新出现的 asset 图片要走真实的异步解码，fake clock 里 pump 多久都
        // 解不出来 —— 第一版截图里 CETUS 那格是空白，就是这个原因（不是缺陷）。
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
        await tester.pump(const Duration(milliseconds: 200));

        await expectLater(
          find.byType(SwapScreen),
          matchesGoldenFile('shots/swap_cetus_sui.png'),
        );
      });
    },
    skip: autoUpdateGoldenFiles ? false : '截图工具，仅 --update-goldens 时运行',
  );
}
