// 真实链上行情下的打狗页预览。
//
// 跑法：flutter test tool/preview/onchain_preview.dart --update-goldens
// 产物：tool/preview/out/onchain_*.png
//
// 这里注入的是 `DexMarketRepository`（Cetus 池子真实成交），不是演示数据。
// 出图后检查：价格/涨跌/成交额是否来自链上、K 线是否是真实形状、
// 「曲线进度」这类 DEX 池子没有的字段有没有被正确隐藏。

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/onchain/dex_market_repository.dart';
import 'package:mizu_wallet/core/onchain/market_snapshot.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/launch_detail_screen.dart';
import 'package:mizu_wallet/screens/launchpad_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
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
        fontFamilyFallback: const ['MizuSubscript', 'NotoSC'],
      ),
    ),
    home: child,
  );
}

Future<void> _pump(WidgetTester tester, Widget child, Size size) async {
  tester.view.devicePixelRatio = 2.0;
  tester.view.physicalSize = Size(size.width * 2, size.height * 2);
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  await tester.pumpWidget(_wrap(child));
  for (var i = 0; i < 4; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

void main() {
  group('真实行情预览', () {
    late DexMarketRepository repo;

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      await _loadFont('NotoSC', const [
        '/tmp/mizu_fonts/NotoSansSC-Regular.otf',
        '/tmp/mizu_fonts/NotoSansSC-Bold.otf',
      ]);
      await _loadFont('MaterialIcons', const [
        '/opt/flutter_new/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
      ]);
      await _loadFont('monospace', const [
        '/usr/share/fonts/truetype/noto/NotoSansMono-Regular.ttf',
      ]);
      // 主题里的下标兜底字体，和真机一致：没有它，`formatSui` 输出的
      // `0.0₅8086` 会渲染成豆腐块，预览就看不到真实观感。
      await _loadFont('MizuSubscript', const [
        'assets/fonts/MizuSubscript.ttf',
      ]);
      final snap = await DexMarketSnapshot.load();
      // ignore: avoid_print
      print('snapshot: ${snap.markets.length} markets, fetched ${snap.fetchedAt}');
      for (final m in snap.markets) {
        // ignore: avoid_print
        print('  ${m.symbol} price=${m.priceSui} vol=${m.volumeSui} '
            'trades=${m.tradeCount} window=${m.windowLabel} '
            'candles=${m.candles.map((k, v) => MapEntry(k, v.length))}');
      }
      repo = DexMarketRepository(snap);
    });

    testWidgets('onchain: 列表', (tester) async {
      await _pump(
        tester,
        LaunchpadScreen(controller: WalletController(), repository: repo),
        const Size(412, 915),
      );
      await expectLater(find.byType(MaterialApp),
          matchesGoldenFile('out/onchain_list.png'));
    });

    testWidgets('onchain: 详情', (tester) async {
      final coins = await repo.fetchCoins();
      expect(coins, isNotEmpty);
      await _pump(
        tester,
        LaunchDetailScreen(
          controller: WalletController(),
          coin: coins.first,
          repository: repo,
        ),
        const Size(412, 915),
      );
      await expectLater(find.byType(MaterialApp),
          matchesGoldenFile('out/onchain_detail.png'));
    });

    testWidgets('onchain: 交易活动（真实成交）', (tester) async {
      final coins = await repo.fetchCoins();
      await _pump(
        tester,
        LaunchDetailScreen(
          controller: WalletController(),
          coin: coins.first,
          repository: repo,
        ),
        const Size(412, 915),
      );
      // 二级页签在图表卡下方，先滚到可见位置再点。
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -880));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('交易活动', skipOffstage: false).first,
          warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 350));
      await expectLater(find.byType(MaterialApp),
          matchesGoldenFile('out/onchain_trades.png'));
    });

    testWidgets('onchain: 详情下半（成交记录）', (tester) async {
      final coins = await repo.fetchCoins();
      await _pump(
        tester,
        LaunchDetailScreen(
          controller: WalletController(),
          coin: coins.first,
          repository: repo,
        ),
        const Size(412, 915),
      );
      await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -900));
      await tester.pump(const Duration(milliseconds: 300));
      await expectLater(find.byType(MaterialApp),
          matchesGoldenFile('out/onchain_detail_trade.png'));
    });
  });
}
