// 「市场深度」多池子的回归。
//
// 用户截图：一个池子 5763 SUI，问「流动性池只有这一个吗」。
// 旧实现只取 liquidity 最大的那个池子，用户会以为整个币就这么点深度。
// 这里锁住：合计深度 = 所有活池子之和，明细能展开，口径写在卡下面。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mizu_wallet/core/cetus_pools.dart';
import 'package:mizu_wallet/core/token_profile.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:mizu_wallet/widgets/token_info_cards.dart';

const _coin = '0xabc::typus::TYPUS';

CetusPoolInfo _pool(String id, double sui, double fee, {String liq = '1000'}) => CetusPoolInfo(
      poolId: id,
      coinType: _coin,
      reserveSui: sui,
      reserveToken: 1000000,
      feeRate: fee,
      liquidity: BigInt.parse(liq),
    );

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: AppTheme.dark(),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  testWidgets('多个池子：显示合计而不是只看主池，且能展开明细', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final pools = [
      _pool('0xbig', 5763, 0.0025, liq: '900'),
      _pool('0xmid', 1200, 0.01, liq: '300'),
      _pool('0xdead', 0, 0.0025, liq: '0'),
    ];

    await tester.pumpWidget(
      _wrap(
        TokenMarketCard(
          profile: const TokenProfile(liquiditySui: 5763, feeBps: 25, poolId: '0xbig'),
          pools: pools,
        ),
      ),
    );
    await tester.pump();

    expect(find.text('合计流动性'), findsOneWidget);
    // 5763 + 1200 = 6963 → 万以下按整数显示。
    expect(find.textContaining('6963'), findsOneWidget);
    // 3 个池子里有 1 个干涸：计数只算能成交的，干涸单列一行说清楚。
    expect(find.text('Cetus 上 2 个 SUI 交易对'), findsOneWidget);
    expect(find.text('1 个（不计入合计）'), findsOneWidget);
    expect(find.text('展开 2 个池子'), findsOneWidget);
    // 收起时看不到明细里的第二只池子地址。
    expect(find.text('0xmid'), findsNothing);

    await tester.tap(find.text('展开 2 个池子'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // 主池地址上面那行（CopyableText）也在，展开后同一条会出现两次。
    expect(find.text('0xbig'), findsWidgets);
    expect(find.text('0xmid'), findsOneWidget);
    // 干涸池子不进明细（只留上面那一行计数），否则 13 个池子的币会刷屏。
    expect(find.text('0xdead'), findsNothing);
    expect(find.text('已干涸'), findsOneWidget);
    expect(find.text('主池'), findsWidgets);
    expect(find.text('收起池子明细'), findsOneWidget);
  });

  testWidgets('只有一个池子时不摆「合计/池子数」，别把简单事说复杂', (tester) async {
    await tester.pumpWidget(
      _wrap(
        TokenMarketCard(
          profile: const TokenProfile(liquiditySui: 5763, feeBps: 25, poolId: '0xbig'),
          pools: [_pool('0xbig', 5763, 0.0025)],
        ),
      ),
    );
    await tester.pump();

    expect(find.text('合计流动性'), findsNothing);
    expect(find.text('展开 1 个池子'), findsNothing);
    expect(find.textContaining('5763'), findsOneWidget);
  });
}
