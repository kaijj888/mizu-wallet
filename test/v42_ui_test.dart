import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/node_screen.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:mizu_wallet/widgets/wallet_avatar.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// v4.2 增量验收（UI 部分）：钱包头像、节点分组。
void main() {
  Widget wrap(Widget child) => MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: AppTheme.dark(),
        home: child,
      );

  group('钱包头像', () {
    testWidgets('能渲染，两个地址都出得来', (tester) async {
      await tester.pumpWidget(
        wrap(
          const Scaffold(
            body: Row(
              children: [
                WalletAvatar(seed: '0xaaa', size: 40),
                WalletAvatar(seed: '0xbbb', size: 40),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(WalletAvatar), findsNWidgets(2));
      expect(find.byType(CustomPaint), findsWidgets);
    });

    testWidgets('ring 模式照常渲染', (tester) async {
      await tester.pumpWidget(
        wrap(const Scaffold(body: WalletAvatar(seed: '0xaaa', size: 40, ring: true))),
      );
      await tester.pump();
      expect(find.byType(WalletAvatar), findsOneWidget);
    });
  });

  group('节点页', () {
    testWidgets('按官方 / 公共网关分组展示', (tester) async {
      SharedPreferences.setMockInitialValues({});
      SuiApi.instance.clientForTest = MockClient((request) async {
        return http.Response('{"data":{}}', 200);
      });

      // 节点列表比默认 600px 视口长，放大视口才能一次看到全部分组标题。
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(const NodeScreen(network: 'mainnet')));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 300)));
      await tester.pump();

      expect(find.text('官方直连'), findsOneWidget);
      expect(find.text('公共网关'), findsOneWidget);
      expect(find.text('Sui 官方 · Mainnet'), findsOneWidget);
      expect(find.text('Tatum · Mainnet'), findsOneWidget);

      SuiApi.instance.clientForTest = null;
    });
  });
}
