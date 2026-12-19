// 新增页面的窄屏 / 大字号适配回归。
// 用户说「很多地方有问题，我也是懒得说」——溢出这类问题不点名也得自己扫。
// 任何 RenderFlex overflow 都会被测出来，避免只在标准机型上好看。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/core/launchpad_repository.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/launch_create_screen.dart';
import 'package:mizu_wallet/screens/launch_detail_screen.dart';
import 'package:mizu_wallet/screens/launchpad_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/widgets/token_picker.dart';

void expectNoOverflow(WidgetTester tester) {
  final error = tester.takeException();
  if (error != null) debugDumpRenderTree();
  expect(error, isNull, reason: '窄屏下出现 RenderFlex 溢出');
}

Widget _app(Widget child) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData.dark(useMaterial3: true),
      home: child,
    );

Future<void> pumpNarrow(
  WidgetTester tester,
  Widget child, {
  double textScale = 1.3,
  Size size = const Size(320, 640),
}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MediaQuery(
      data: MediaQueryData(
          size: size, textScaler: TextScaler.linear(textScale)),
      child: _app(child),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('打狗平台主屏 320dp + 1.3x', (tester) async {
    await pumpNarrow(
      tester,
      LaunchpadScreen(
        controller: WalletController(),
        repository: const DemoLaunchpadRepository(),
      ),
    );
    expectNoOverflow(tester);
  });

  testWidgets('发射配置页 320dp + 1.3x', (tester) async {
    await pumpNarrow(tester, LaunchCreateScreen(controller: WalletController()));
    expectNoOverflow(tester);
  });

  testWidgets('发射配置页「全部展开」后 320dp + 1.3x 仍不溢出', (tester) async {
    await pumpNarrow(tester, LaunchCreateScreen(controller: WalletController()));
    // 全展开后 40 项表单才是最容易溢出的状态。
    final expandAll = find.text('全部展开', skipOffstage: false);
    if (expandAll.evaluate().isNotEmpty) {
      await tester.tap(expandAll);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
    }
    expectNoOverflow(tester);
  });

  testWidgets('币详情页（含专业 K 线）320dp + 1.3x', (tester) async {
    await pumpNarrow(
      tester,
      LaunchDetailScreen(
        controller: WalletController(),
        coin: kDemoLaunchCoins.first,
        repository: const DemoLaunchpadRepository(),
      ),
    );
    expectNoOverflow(tester);
  });

  testWidgets('兑换代币选择器 320dp + 1.3x', (tester) async {
    TokenRegistry.registerCustom(
      '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa::meme::LONGNAME',
      const TokenMeta(symbol: 'LONGNAMETOKEN', decimals: 6),
    );
    addTearDown(() => TokenRegistry.unregisterCustom(
        '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa::meme::LONGNAME'));
    await pumpNarrow(
      tester,
      Scaffold(
        body: TokenPickerSheet(
          controller: WalletController(),
          currentType: suiCoinType,
        ),
      ),
    );
    expectNoOverflow(tester);
  });
}
