// 交易详情五分区条：窄屏下的字距与选中态出图。
//
// 用户反馈「余额变化和对象变化怎么这么近」—— 五个分段等分宽度，360dp 屏
// 每段只有 64dp，`余额变化`（4 字 + 图标）刚好把段撑满，FittedBox 再把字
// 压小，于是左边三段正常、右边两段贴死还小一号。改法是分段条用短标签
// （余额 / 对象），完整说法留给分区标题。这个脚本就是用来确认改完之后的
// 实际字距，不靠感觉。
//
// 用法：
//   flutter test tool/preview/tx_tabs_preview.dart --update-goldens
// 产物：tool/preview/out/tx_tabs_<width>.png

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/detail_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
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

DetailScreen _screen() => DetailScreen(
      controller: WalletController(),
      kind: DetailKind.transaction,
      value: '9xQm2vT7kR1sLp4bY8nCz3dEw6Fh5Jg2Kp1Ln0Mm7Tt',
    );

void main() {
  setUpAll(() async {
    await _loadFont('NotoSC', const [
      '/tmp/mizu_fonts/NotoSansSC-Regular.otf',
      '/tmp/mizu_fonts/NotoSansSC-Bold.otf',
    ]);
    await _loadFont('MizuSubscript', const ['assets/fonts/MizuSubscript.ttf']);
    await _loadFont('MaterialIcons', const [
      '/opt/flutter_new/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ]);
    SuiApi.instance.clientForTest = suiMockClient();
  });

  tearDownAll(() => SuiApi.instance.clientForTest = null);

  const sizes = <(String, Size)>[
    ('320', Size(320, 568)),
    ('360', Size(360, 800)),
    ('412', Size(412, 915)),
  ];

  for (final (label, size) in sizes) {
    testWidgets('tx tabs @ $label', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_wrap(_screen()));
      await tester.pumpAndSettle(const Duration(seconds: 1));

      // 切到「余额」：选中态滑块会滑到第 4 段，正好压住最挤的那两段。
      await tester.tap(find.text('余额'));
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('out/tx_tabs_$label.png'),
      );
    });
  }
}
