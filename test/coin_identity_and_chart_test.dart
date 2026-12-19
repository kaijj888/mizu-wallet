// 「这两个 COIN 是什么 / 为什么很多币没有 K 线 / 选币没有合约地址 /
//  有余额的币不靠前、余额也不显示」的回归护栏。
//
// 用户 2026-11-07 截图里两个不同的稳定币都显示成 `COIN`：
//   - 0x5d4b30…::coin::COIN  链上 metadata = USD Coin / USDC（Wormhole USDC）
//   - 0xc06000…5d48efab7c6d::coin::COIN  整个包在链上不存在（object: null）
// 前者是展示名没走注册表，后者是历史版本写进用户本地的幽灵地址。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/core/price_history.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/widgets/token_picker.dart';

const _wormholeUsdc =
    '0x5d4b302506645c37ff133b98c4b50a5ae14841659738d6d733d59d0d217a93bf::coin::COIN';
const _wormholeUsdt =
    '0xc060006111016b8a020ad5b33834984a437aaa7d3c74c18e09a95d48aceab08c::coin::COIN';
const _ghostUsdt =
    '0xc060006111016b8a020ad5b33834984a437aaa7d3c74c18e09a95d48efab7c6d::coin::COIN';

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(body: child),
    );

void main() {
  group('一、两个 COIN 到底是什么', () {
    test('Wormhole USDC 显示 USDC.e，不再是一串 COIN', () {
      const balance = TokenBalance(coinType: _wormholeUsdc, rawBalance: '1500000');
      expect(balance.symbol, 'USDC.e');
      // 精度取自注册表（链上 metadata 就是 6），余额不能被放大 1000 倍。
      expect(balance.decimals, 6);
      expect(balance.formatted, '1.5');
    });

    test('Wormhole USDT 显示 USDT.e，与 Tether 原生版可区分', () {
      const balance = TokenBalance(coinType: _wormholeUsdt, rawBalance: '2000000');
      expect(balance.symbol, 'USDT.e');
      expect(balance.formatted, '2');
    });

    test('同符号不同资产的展示名互不相同', () {
      const native = TokenBalance(
        coinType:
            '0x375f70cf2ae4c00bf37117d0c85a2c71545e6ee05c4a5c7d282cd66a4504b068::usdt::USDT',
        rawBalance: '0',
      );
      const bridged = TokenBalance(coinType: _wormholeUsdt, rawBalance: '0');
      expect(native.symbol, isNot(bridged.symbol));
    });

    test('幽灵地址被识别为链上不存在，并按高风险处理', () {
      expect(TokenRegistry.isKnownInvalid(_ghostUsdt), isTrue);
      expect(TokenRegistry.riskOf(_ghostUsdt), 2);
      // 真实的 Wormhole USDT 不能被误判。
      expect(TokenRegistry.isKnownInvalid(_wormholeUsdt), isFalse);
      expect(TokenRegistry.riskOf(_wormholeUsdt), 0);
      // 幽灵地址不在可兑换清单里。
      expect(
        TokenRegistry.swappable.any((e) => e.$1 == _ghostUsdt),
        isFalse,
      );
    });

    test('SUI 仍然显示 SUI（不能被归一逻辑吃掉）', () {
      const sui = TokenBalance(coinType: suiCoinType, rawBalance: '1000000000');
      expect(sui.symbol, 'SUI');
      expect(sui.formatted, '1');
    });
  });

  group('二、K 线拿不到的真实原因分类', () {
    test('稳定币归为 stable：锚定 1 美元，没有 USDT 对是正常的', () {
      expect(PriceHistory.marketKind('USDC'), MarketKind.stable);
      expect(PriceHistory.marketKind('USDT'), MarketKind.stable);
      // 跨链展示名要剥后缀后再判断，否则会被当成「没有交易对」。
      expect(PriceHistory.marketKind('USDC.e'), MarketKind.stable);
      expect(PriceHistory.marketKind('USDT.e'), MarketKind.stable);
      expect(PriceHistory.marketKind('AUSD'), MarketKind.stable);
      expect(PriceHistory.marketKind('USDSUI'), MarketKind.stable);
    });

    test('有交易对的币归为 spot，封装币按标的口径', () {
      expect(PriceHistory.marketKind('SUI'), MarketKind.spot);
      expect(PriceHistory.marketKind('WAL'), MarketKind.spot);
      expect(PriceHistory.marketKind('CETUS'), MarketKind.spot);
      expect(PriceHistory.marketKind('DEEP'), MarketKind.spot);
      // xBTC / hBTC 没有自己的对，按 WBTC 取价仍然是「有行情」。
      expect(PriceHistory.marketKind('xBTC'), MarketKind.spot);
      expect(PriceHistory.marketKind('hBTC'), MarketKind.spot);
    });

    test('确实没有交易对的长尾币归为 none，不再假装能重试', () {
      expect(PriceHistory.marketKind('SEND'), MarketKind.none);
      expect(PriceHistory.marketKind('TYPUS'), MarketKind.none);
      expect(PriceHistory.marketKind('GY'), MarketKind.none);
    });

    test('三种情况各有独立文案，不再统一说「暂无 K 线数据」', () {
      final l10n = AppLocalizations.tOf('chart.noPair');
      expect(l10n, isNotEmpty);
      expect(l10n, isNot(AppLocalizations.tOf('chart.noData')));
    });
  });

  group('三、选币列表：地址与余额', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    testWidgets('已核验币也显示合约地址（长按可复制完整 coinType）', (tester) async {
      await tester.pumpWidget(_wrap(TokenPickerSheet(
        controller: WalletController(),
        currentType: suiCoinType,
      )));
      await tester.pump();

      // 短地址格式 head:8 tail:6。
      expect(
        find.textContaining('0x5d4b30', skipOffstage: false),
        findsWidgets,
        reason: 'USDC.e 必须能看到合约地址前缀，用户才能确认自己选的是哪一个',
      );
      // 旧版那行「链上核验的主流资产」用来顶替地址，现在必须让位。
      expect(
        find.text(AppLocalizations.tOf('swap.selectToken.verifiedHint'),
            skipOffstage: false),
        findsNothing,
      );
    });

    testWidgets('有余额的币排在最前，且显示余额而不是「未持有」', (tester) async {
      final controller = WalletController();
      // 直接把一份资产写进缓存：选择器只读缓存（ensureOverview 在有缓存时
      // 不发请求），测试因此不会打网络。
      const address = '0x0000000000000000000000000000000000000000000000000000000000000001';
      controller.currentAddress = address;
      await controller.cacheOverview(
        address,
        const WalletOverview(
          balances: [
            // 0.5 USDC.e —— 有余额就该靠前
            TokenBalance(coinType: _wormholeUsdc, rawBalance: '500000'),
            TokenBalance(coinType: suiCoinType, rawBalance: '0'),
          ],
          objects: [],
        ),
        net: controller.network,
      );

      await tester.pumpWidget(_wrap(TokenPickerSheet(
        controller: controller,
        currentType: suiCoinType,
      )));
      await tester.pump();

      expect(find.text(AppLocalizations.tOf('swap.selectToken.holdings'), skipOffstage: false),
          findsOneWidget);
      // 余额 0.5 真实渲染出来（旧版 trailing 只在 rawBalance != null 时显示，
      // 而持仓组的 rawBalance 恰恰总是有值 —— 但分组本身压根没出现）。
      expect(find.textContaining('0.5 USDC.e', skipOffstage: false), findsOneWidget);
      controller.currentAddress = null;
    });
  });
}
