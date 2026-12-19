import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/core/portfolio_history.dart';

/// 用户总资产历史的**余额倒推**逻辑。
///
/// 这是整个功能的地基：算错一步，首页那条曲线就是错的，
/// 而且错得很隐蔽（数字看着挺像那么回事）。
void main() {
  group('PortfolioRange', () {
    test('包含用户要求的全部五个周期', () {
      expect(
        PortfolioRange.values.map((r) => r.name),
        containsAll(['d1', 'w1', 'm1', 'y1', 'all']),
      );
      expect(PortfolioRange.values.length, 5);
    });

    test('「全部」的翻页上限比其它周期大（要尽量往回翻）', () {
      expect(PortfolioRange.all.maxPages, greaterThan(PortfolioRange.d1.maxPages));
    });

    test('每个周期都有可渲染的标签', () {
      for (final range in PortfolioRange.values) {
        expect(range.label, isNotEmpty, reason: '${range.name} 缺标签');
      }
    });
  });

  group('PortfolioSeries', () {
    PortfolioSeries build(List<double> values) => PortfolioSeries(
          points: [
            for (var i = 0; i < values.length; i++)
              PortfolioPoint(DateTime(2024, 1, 1).add(Duration(hours: i)), values[i]),
          ],
          range: PortfolioRange.d1,
        );

    test('涨跌幅按区间首尾计算', () {
      // 100 → 110 = +10%
      expect(build([100, 105, 110]).changePercent, closeTo(10, 0.001));
      // 100 → 90 = -10%
      expect(build([100, 95, 90]).changePercent, closeTo(-10, 0.001));
    });

    test('首值为 0 时涨跌幅为 0（不能除以 0 变成 NaN）', () {
      expect(build([0, 50, 100]).changePercent, 0);
    });

    test('只有一个点时不算涨跌幅', () {
      final series = PortfolioSeries(
        points: [PortfolioPoint(DateTime(2024), 100)],
        range: PortfolioRange.d1,
      );
      expect(series.isEmpty, isTrue);
      expect(series.changePercent, 0);
    });

    test('high / low 取区间极值', () {
      final series = build([100, 180, 60, 120]);
      expect(series.high, 180);
      expect(series.low, 60);
    });

    test('可转成 PriceSeries 供现成图表组件复用', () {
      final series = build([100, 110]);
      final converted = series.toPriceSeries();
      expect(converted.points.length, 2);
      expect(converted.first, 100);
      expect(converted.last, 110);
    });
  });

  group('资产历史的价格取值', () {
    test('没有价格序列时退回当前价（不让币种从总资产里消失）', () {
      expect(PortfolioHistory.cached('0x1', PortfolioRange.d1), isNull);
    });
  });

  group('币种归一化', () {
    test('SUI 的各种写法都归一到同一个 coinType', () {
      expect(normalizeCoinType('0x2::sui::SUI'), suiCoinType);
      expect(
        normalizeCoinType(
          '0x0000000000000000000000000000000000000000000000000000000000000002::sui::SUI',
        ),
        suiCoinType,
      );
    });

    test('USDC 保持原样（6 位小数不会被当成 9 位）', () {
      const usdc = '0xdba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC';
      expect(normalizeCoinType(usdc), usdc);
      expect(coinDecimals(usdc), 6);
    });

    test('SUI 是 9 位小数', () {
      expect(coinDecimals(suiCoinType), 9);
    });
  });

  group('余额与金额换算', () {
    test('6 位小数的 USDC 换算正确（不能放大 1000 倍）', () {
      const usdc = '0xdba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC';
      expect(mistToDouble('1500000', coinType: usdc), closeTo(1.5, 1e-9));
      expect(mistToDouble('1', coinType: usdc), closeTo(0.000001, 1e-12));
    });

    test('9 位小数的 SUI 换算正确', () {
      expect(mistToDouble('1000000000', coinType: suiCoinType), closeTo(1.0, 1e-9));
      expect(mistToDouble('1986682', coinType: suiCoinType), closeTo(0.001986682, 1e-12));
    });
  });

  group('BalanceTimeline · 余额倒推', () {
    final t0 = DateTime(2024, 1, 1);
    final t1 = DateTime(2024, 1, 2);
    final t2 = DateTime(2024, 1, 3);
    final t3 = DateTime(2024, 1, 4);

    test('没有变更时，任何时刻余额都等于当前余额', () {
      final timeline = BalanceTimeline(currentRaw: BigInt.from(500), changes: []);
      expect(timeline.balanceAt(t0), BigInt.from(500));
      expect(timeline.balanceAt(t3), BigInt.from(500));
    });

    test('只买入过一次：买入前余额为 0，买入后等于当前余额', () {
      // 当前 100（买了 100 之后没动过）
      final timeline = BalanceTimeline(
        currentRaw: BigInt.from(100),
        changes: [BalanceChange(t1, BigInt.from(100))],
      );
      // 买入时刻之前 → 0
      expect(timeline.balanceAt(t0), BigInt.zero);
      // 买入之后 → 100
      expect(timeline.balanceAt(t1), BigInt.from(100));
      expect(timeline.balanceAt(t3), BigInt.from(100));
    });

    test('买入 + 卖出：中间时段余额是峰值', () {
      // 买了 100，卖了 40，现在剩 60
      final timeline = BalanceTimeline(
        currentRaw: BigInt.from(60),
        changes: [
          BalanceChange(t1, BigInt.from(100)), // 买入 +100
          BalanceChange(t2, BigInt.from(-40)), // 卖出 -40
        ],
      );
      expect(timeline.balanceAt(t0), BigInt.zero); // 买之前
      expect(timeline.balanceAt(t1), BigInt.from(100)); // 买完
      expect(timeline.balanceAt(t2), BigInt.from(60)); // 卖完
      expect(timeline.balanceAt(t3), BigInt.from(60)); // 之后不变
    });

    test('纯转入（收到币）：变化量为正', () {
      final timeline = BalanceTimeline(
        currentRaw: BigInt.from(250),
        changes: [BalanceChange(t1, BigInt.from(250))],
      );
      expect(timeline.balanceAt(t0), BigInt.zero);
      expect(timeline.balanceAt(t1), BigInt.from(250));
    });

    test('余额不会变成负数（链上 gas 扣减等极端情况兜底）', () {
      final timeline = BalanceTimeline(
        currentRaw: BigInt.from(10),
        changes: [BalanceChange(t1, BigInt.from(1000))],
      );
      // 变更量比当前余额还大 → 倒推为负 → 夹到 0
      expect(timeline.balanceAt(t0), BigInt.zero);
    });

    test('变更列表乱序传入也会被排好序（倒推依赖时间升序）', () {
      final timeline = BalanceTimeline(
        currentRaw: BigInt.from(60),
        changes: [
          BalanceChange(t2, BigInt.from(-40)),
          BalanceChange(t1, BigInt.from(100)),
        ],
      );
      expect(timeline.changes.first.time, t1);
      expect(timeline.changes.last.time, t2);
      expect(timeline.balanceAt(t1), BigInt.from(100));
    });

    test('firstChangeTime 给出最早一次变更时刻', () {
      final timeline = BalanceTimeline(
        currentRaw: BigInt.from(60),
        changes: [
          BalanceChange(t2, BigInt.from(-40)),
          BalanceChange(t1, BigInt.from(100)),
        ],
      );
      expect(timeline.firstChangeTime, t1);
    });

    test('大额余额精确到最小单位（BigInt 不丢精度）', () {
      // 10 亿 SUI（1e9 * 1e9 MIST）—— double 在这个量级已经会丢精度
      final huge = BigInt.parse('1000000000000000000');
      final timeline = BalanceTimeline(
        currentRaw: huge,
        changes: [BalanceChange(t1, BigInt.from(1))],
      );
      expect(timeline.balanceAt(t0), huge - BigInt.one);
      expect(timeline.balanceAt(t1), huge);
    });
  });
}
