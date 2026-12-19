/// 全站小数角标记法：锁住「0.0（4）4」这类错误形式不再出现。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/price_notation.dart';

void main() {
  group('下标记法（有效数字 4 位）', () {
    test('0.00004 → 0.0₄4，且不含任何括号', () {
      final n = PriceNotation.of(0.00004);
      expect(n.subscripted, isTrue);
      expect(n.zeroCount, 4);
      expect(n.tail, '4');
      expect(n.plain, '0.0₄4');
      expect(n.plain.contains('('), isFalse);
      expect(n.plain.contains('（'), isFalse);
    });

    test('0.00000123 → 0.0₅123', () {
      final n = PriceNotation.of(0.00000123);
      expect(n.zeroCount, 5);
      expect(n.tail, '123');
      expect(n.plain, '0.0₅123');
    });

    test('linear 保留可复制的完整定点值', () {
      expect(PriceNotation.of(0.00004).linear, '0.00004');
      expect(PriceNotation.of(0.00000123).linear, '0.00000123');
    });

    test('负数带负号', () {
      final n = PriceNotation.of(-0.00004);
      expect(n.plain, '-0.0₄4');
      expect(n.accessible, '-0.00004');
    });
  });

  group('常规量级不走下标', () {
    test('0.0001（3 个 0）仍是线性小数', () {
      final n = PriceNotation.of(0.0001);
      expect(n.subscripted, isFalse);
      expect(n.linear, '0.0001');
    });

    test('0.00123 / 1.2345 / 12340', () {
      expect(PriceNotation.of(0.00123).plain, '0.00123');
      expect(PriceNotation.of(1.2345).plain, '1.2345');
      expect(PriceNotation.of(12340).plain, '12340');
    });

    test('0 / NaN / Infinity 不崩', () {
      expect(PriceNotation.of(0).plain, '0');
      expect(PriceNotation.of(double.nan).plain, '—');
      expect(PriceNotation.of(double.infinity).plain, '∞');
    });
  });

  test('便捷函数与结构化结果一致', () {
    expect(formatPriceNotation(0.00004), PriceNotation.of(0.00004).plain);
  });
}
