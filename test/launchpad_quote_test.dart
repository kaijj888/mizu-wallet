/// 发射台报价：量纲、储备来源、Gas/滑点透传、金额解析。
///
/// 锁住两个旧缺陷：
/// 1. 报价用「现价反推储备」循环论证 → 现在储备只由链上状态量推出；
/// 2. 卖出把人类单位当最小单位传进曲线，少 10^decimals 倍。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/core/launchpad_policy.dart';
import 'package:mizu_wallet/core/launchpad_quote.dart';

void main() {
  final coin = kDemoLaunchCoins.first;

  group('金额解析（1 SUI = 1e9 MIST，最多 9 位小数）', () {
    test('合法输入', () {
      expect(LaunchpadQuoteService.parseAmountMist('1'),
          BigInt.from(1000000000));
      expect(LaunchpadQuoteService.parseAmountMist('0.000000001'),
          BigInt.one,
          reason: '官方最小单位 1 MIST 应可输入');
      expect(LaunchpadQuoteService.parseAmountMist(' 2.5 '),
          BigInt.from(2500000000));
    });

    test('非法 / 超额 / 精度过大一律拒绝', () {
      for (final bad in [
        '',
        '0',
        '-1',
        'abc',
        '1e3',
        '1.0000000001',
        '0.0000000001',
        '50.000000001',
      ]) {
        expect(LaunchpadQuoteService.parseAmountMist(bad), isNull,
            reason: '$bad 不该被接受');
      }
      expect(LaunchpadQuoteService.parseAmountMist('50'),
          BigInt.from(LaunchpadPolicy.maxTradeMist));
    });
  });

  group('买入报价', () {
    final q = LaunchpadQuoteService.quote(
      coin: coin,
      isBuy: true,
      amountInMist: BigInt.from(1000000000),
      slippageBps: 300,
      gasBudgetMist: 5000000,
      gasSource: 'chain-sample',
    );

    test('到手为正、最小到手是到手按滑点折后且为正', () {
      expect(q.amountOut, greaterThan(BigInt.zero));
      expect(q.minAmountOut, greaterThan(BigInt.zero));
      expect(q.minAmountOut, lessThan(q.amountOut));
      expect(q.feeMist, greaterThan(BigInt.zero));
    });

    test('滑点 / Gas / 方向如实透传，不写死 5% / 0.0050 SUI', () {
      expect(q.slippageBps, 300);
      expect(q.gasBudgetMist, 5000000);
      expect(q.gasSource, 'chain-sample');
      expect(q.isBuy, isTrue);
      expect(q.minAmountOut,
          q.amountOut * BigInt.from(9700) ~/ BigInt.from(10000));
    });

    test('离线曲线估算必须如实标注 onChain=false', () {
      expect(q.isOnChain, isFalse);
      expect(q.reserves.decimals, coin.decimals);
    });
  });

  group('卖出量纲：必须乘 10^decimals', () {
    // 故意给一个比 curveSellable 大的 virtualTokenRaw，
    // 让 maxSellable 裁剪不生效，从而精确验证换算结果。
    final reserves = CurveReserves(
      virtualSuiMist: BigInt.from(30000000000),
      virtualTokenRaw: BigInt.from(1000000000000000000),
      decimals: coin.decimals,
      feeBps: 125,
      onChain: true,
    );
    final q = LaunchpadQuoteService.quote(
      coin: coin,
      isBuy: false,
      amountInMist: BigInt.from(1000000000),
      slippageBps: 500,
      gasBudgetMist: 5000000,
      gasSource: 'test',
      reserves: reserves,
    );

    test('tokenInRaw = SUI 金额 / 现价 × 10^decimals', () {
      final expected = BigInt.from(
          (1.0 / coin.priceSui * 1000000).round());
      expect(q.tokenInRaw, expected,
          reason: '旧代码少了 10^decimals，卖出报价会小 100 万倍');
      expect(q.tokenInRaw, greaterThan(BigInt.from(1000000)));
    });

    test('链上储备时 isOnChain 为 true', () {
      expect(q.isOnChain, isTrue);
      expect(q.isBuy, isFalse);
    });
  });

  group('储备来自链上状态量，不用现价反推', () {
    test('虚拟 SUI 储备 = raisedMist + 毕业阈值 × 虚拟份额', () {
      final r = CurveReserves.fromCoin(coin);
      expect(r.virtualSuiMist, greaterThan(coin.raisedMist));
      expect(r.virtualTokenRaw, greaterThan(BigInt.zero));
      expect(r.onChain, isFalse);
    });
  });
}
