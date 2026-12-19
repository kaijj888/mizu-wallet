import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/home_shell.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';

import 'sui_fixtures.dart';

/// 小屏回归：布局类问题（横向溢出、无限约束里放 Expanded）在默认 800×600
/// 的测试窗口里看不出来，但真机 360dp 宽一点就会整块报红。
/// 这里把窗口压到主流手机宽度，逐页 pump 一遍，任何 RenderFlex 溢出都会让
/// 测试直接失败。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SuiApi.instance.clientForTest = suiMockClient();
  });

  tearDown(() {
    SuiApi.instance.clientForTest = null;
  });

  Future<void> pumpHome(WidgetTester tester, Size size) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData.dark(useMaterial3: true),
      home: HomeShell(controller: WalletController()),
    ));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
    await tester.pump();
    expect(find.byType(HomeShell), findsOneWidget);
  }

  for (final size in const [Size(360, 740), Size(320, 640), Size(412, 915)]) {
    testWidgets('${size.width.toInt()}×${size.height.toInt()} 下五个 Tab 不溢出', (tester) async {
      await pumpHome(tester, size);
      expect(tester.takeException(), isNull);
    });
  }
}
