import 'package:flutter_test/flutter_test.dart';

import 'package:mizu_wallet/core/currency.dart';

/// 法币换算与格式化：全局计价单位会影响每一处金额，错了就是「余额看着不对」。
void main() {
  tearDown(() => Money.debugSet(currency: FiatCurrency.usd, rates: {'USD': 1}));

  test('USD 默认格式化', () {
    Money.debugSet(currency: FiatCurrency.usd, rates: {'USD': 1});
    expect(Money.format(0), r'$0.00');
    expect(Money.format(1234.567), r'$1,234.57');
    expect(Money.format(0.004), r'<$0.01');
  });

  test('切换 CNY 后按汇率换算', () {
    Money.debugSet(currency: FiatCurrency.cny, rates: {'CNY': 7.2});
    expect(Money.format(100), '¥720.00');
    expect(Money.convert(10), closeTo(72, 0.001));
    expect(Money.toUsd(72), closeTo(10, 0.001));
  });

  test('零小数位货币不带小数点', () {
    Money.debugSet(currency: FiatCurrency.jpy, rates: {'JPY': 150});
    expect(Money.format(100), '¥15,000');
    Money.debugSet(currency: FiatCurrency.krw, rates: {'KRW': 1350});
    expect(Money.format(2), '₩2,700');
  });

  test('单价保留有效位，不会把小额币抹成 0.00', () {
    Money.debugSet(currency: FiatCurrency.usd, rates: {'USD': 1});
    expect(Money.price(0.9025), r'$0.9025');
    expect(Money.price(0.00000123), r'$0.00000123');
    expect(Money.price(123.456), r'$123.46');
    expect(Money.price(0), '—');
  });

  test('紧凑金额用于总额展示', () {
    Money.debugSet(currency: FiatCurrency.cny, rates: {'CNY': 7.2});
    expect(Money.compact(100), '¥720.00');
    // 一万以下给完整数字，不出现 "K"（¥7,200 而不是 ¥7.2K）
    expect(Money.compact(1000), '¥7,200.00');
    expect(Money.compact(10000), contains('万'));
  });

  test('缺汇率时退化为 1:1，不显示 0', () {
    Money.debugSet(currency: FiatCurrency.eur, rates: {'USD': 1});
    expect(Money.usdRate, 1);
    expect(Money.format(50), contains('50.00'));
  });
}
