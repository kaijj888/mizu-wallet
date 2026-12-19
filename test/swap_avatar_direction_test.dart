/// 兑换页买卖两侧的 logo 必须跟着各自的币走。
///
/// ## 为什么会有这个文件
///
/// 2026-11-08 用户截图：兑换页「卖 CETUS / 买 SUI」两行都是同一个绿色鲸鱼，
/// 点翻转变成两行都是 SUI 的水滴 —— 一句话「logo 卡 bug 了」。
///
/// 根因不是图片加载失败，而是 `_tokenSelector` 里把 `coinType` 写死成
/// `fromType`：`TokenAvatar._symbol` 会拿 coinType 回查注册表、**覆盖**传入的
/// symbol，于是买入行永远被画成卖出行。
///
/// 所以本文件钉两件事：
/// 1. **机理**：coinType 会覆盖 symbol（所以传错就一定错图，不是偶发）；
/// 2. **结构**：兑换页不允许再出现「图标 coinType 写死成某一个方向」的写法，
///    且 `_tokenSelector` 的 coinType 必须是必填参数（漏传编译期就报错，
///    不会静默回退成"某一侧"）。
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/swap_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/widgets/common.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _cetusType =
    '0x06864a6f921804860930db6ddbe2e16acdf8504495ea7481637a1c8b9a8fe54b::cetus::CETUS';

/// 取出 `Image.asset` 实际加载的图片路径。
String? _assetOf(WidgetTester tester) {
  final images = tester.widgetList<Image>(find.byType(Image));
  for (final img in images) {
    final provider = img.image;
    if (provider is AssetImage) return provider.assetName;
  }
  return null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<String?> render(WidgetTester tester, {required String symbol, required String coinType}) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(child: TokenAvatar(symbol: symbol, coinType: coinType, size: 30)),
        ),
      ),
    );
    await tester.pump();
    return _assetOf(tester);
  }

  group('机理：coinType 决定最终图标，传错必然错图', () {
    testWidgets('SUI 的 symbol 配上 CETUS 的 coinType，画出来是 CETUS 图标', (tester) async {
      final asset = await render(tester, symbol: 'SUI', coinType: _cetusType);
      expect(asset, 'assets/coins/cetus.png',
          reason: 'coinType 会覆盖 symbol —— 这正是买入行被卖出币"串味"的原因');
    });

    testWidgets('各自传对 coinType 时，两个币拿到不同图标', (tester) async {
      final sui = await render(tester, symbol: 'SUI', coinType: suiCoinType);
      expect(sui, 'assets/coins/sui.png');

      final cetus = await render(tester, symbol: 'CETUS', coinType: _cetusType);
      expect(cetus, 'assets/coins/cetus.png');

      expect(sui, isNot(cetus));
    });
  });

  group('端到端：真渲染兑换页，两行拿到不同图标', () {
    Widget app() => MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: ThemeData.dark(useMaterial3: true),
          home: SwapScreen(controller: WalletController()),
        );

    testWidgets('卖出行与买入行的 coinType 不一样', (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(app());
      await tester.pump(const Duration(milliseconds: 60));

      final avatars = tester.widgetList<TokenAvatar>(find.byType(TokenAvatar)).toList();
      expect(avatars.length, greaterThanOrEqualTo(2),
          reason: '兑换卡两行各有一个 TokenAvatar');

      // 深度优先：卖出行在前、买入行在后。
      final sell = avatars[0];
      final buy = avatars[1];
      expect(sell.coinType, suiCoinType);
      expect(buy.coinType, isNot(sell.coinType),
          reason: '买入行不能复用卖出行的 coinType —— 那会画出同一个 logo');
    });
  });

  group('结构：兑换页两侧必须各传各的 coinType', () {
    final lines = File('lib/screens/swap_screen.dart').readAsLinesSync();
    final code = lines
        .where((l) {
          final t = l.trimLeft();
          return !t.startsWith('//');
        })
        .toList();
    final whole = code.join('\n');

    test('TokenAvatar 不允许写死某一个方向的 coinType', () {
      // 只查 `TokenAvatar(...)` 括号内的实参：`formatMist(coinType: fromType)`
      // 这类完全正常的用法不能误伤（第一版就误报过）。
      final hardcoded = RegExp(
        r'TokenAvatar\([^)]*coinType\s*:\s*(fromType|toType)\s*[,)]',
        multiLine: true,
        dotAll: true,
      );
      final offenders = hardcoded.allMatches(whole).map((m) => m.group(0)!.trim()).toList();
      expect(offenders, isEmpty,
          reason: '发现 TokenAvatar 写死了 coinType（会让买卖两侧共用同一张图标）：\n${offenders.join('\n')}');
    });

    test('_tokenSelector 的 coinType 是必填参数', () {
      final sig = RegExp(r'Widget\s+_tokenSelector\([^)]*required\s+String\s+coinType');
      expect(code.any(sig.hasMatch), isTrue,
          reason: 'coinType 必须 required —— 否则漏传时只能回退到某一侧，'
              '这种错误在编译期抓不到，只会变成"logo 卡 bug"');
    });

    test('调用点按方向分流', () {
      expect(code.any((l) => l.contains('coinType: isFrom ? fromType : toType')), isTrue,
          reason: 'swao 卡片的两行必须按 isFrom 分别取 fromType / toType');
    });
  });
}
