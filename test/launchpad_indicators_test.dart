/// 真实指标计算：MA/EMA/BOLL/MACD 口径与边界。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_indicators.dart';

void main() {
  group('SMA', () {
    test('窗口不足返回 null，之后为算术均值', () {
      final r = sma([1, 2, 3, 4, 5], 3);
      expect(r.length, 5);
      expect(r[0], isNull);
      expect(r[1], isNull);
      expect(r[2], 2.0);
      expect(r[3], 3.0);
      expect(r[4], 4.0);
    });

    test('非法周期全 null', () {
      expect(sma([1, 2, 3], 0).every((e) => e == null), isTrue);
    });
  });

  group('EMA', () {
    test('前 period-1 根为 null，之后按 k=2/(p+1) 递推', () {
      final r = ema([1, 2, 3, 4, 5], 3); // k = 0.5
      expect(r[0], isNull);
      expect(r[1], isNull);
      // seed=1 → 2*0.5+1*0.5=1.5 → 3*0.5+1.5*0.5=2.25
      expect(r[2], closeTo(2.25, 1e-9));
      expect(r[3], closeTo(3.125, 1e-9));
    });
  });

  group('BOLL(20,2)', () {
    test('常数序列标准差 0 → 三轨重合', () {
      final values = List<double>.filled(25, 10);
      final b = bollinger(values, period: 20, k: 2);
      expect(b.middle[19], 10.0);
      expect(b.upper[19], 10.0);
      expect(b.lower[19], 10.0);
      expect(b.upper[0], isNull);
    });

    test('上轨 > 中轨 > 下轨', () {
      final values = List<double>.generate(25, (i) => 10 + i * 0.5);
      final b = bollinger(values, period: 20, k: 2);
      expect(b.upper[24]!, greaterThan(b.middle[24]!));
      expect(b.middle[24]!, greaterThan(b.lower[24]!));
    });
  });

  group('MACD(12,26,9)', () {
    test('数据不足 slow 周期时全 null', () {
      final r = macd(List<double>.filled(20, 5));
      expect(r.dif.every((e) => e == null), isTrue);
      expect(r.dea.every((e) => e == null), isTrue);
    });

    test('常数序列 DIF/DEA/柱均为 0', () {
      final r = macd(List<double>.filled(60, 7));
      expect(r.dif[59]!, closeTo(0, 1e-9));
      expect(r.dea[59]!, closeTo(0, 1e-9));
      expect(r.histogram[59]!, closeTo(0, 1e-9));
    });

    test('histogram = DIF - DEA', () {
      final values = List<double>.generate(80, (i) => 20 + (i % 7) * 0.3);
      final r = macd(values);
      for (var i = 0; i < values.length; i++) {
        final d = r.dif[i];
        final a = r.dea[i];
        final h = r.histogram[i];
        if (d != null && a != null && h != null) {
          expect(h, closeTo(d - a, 1e-9));
        }
      }
    });
  });

  group('IndicatorConfig', () {
    test('副图可关闭（主图占满）', () {
      const c = IndicatorConfig();
      expect(c.subChart, IndicatorSubChart.vol);
      final off = c.copyWith(clearSubChart: true);
      expect(off.subChart, isNull);
    });

    test('关闭全部叠加线', () {
      const c = IndicatorConfig();
      final none = c.copyWith(ma: false, ema: false, boll: false);
      expect(none.hasOverlay, isFalse);
    });
  });
}
