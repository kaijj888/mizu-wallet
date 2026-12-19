/// 打狗计价：`$/SUI` 开关、断网回退 SUI、绝不写死汇率。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/currency.dart';
import 'package:mizu_wallet/core/launchpad_currency.dart';

void main() {
  final cur = LaunchpadCurrency.instance;

  setUp(() {
    Money.debugSet(currency: FiatCurrency.usd, rates: {'USD': 1});
  });

  group('无 SUI/USD 报价 → 强制回退 SUI', () {
    test('选了 \$ 但没有可信报价，生效单位仍是 SUI', () {
      cur.configureForTest(unit: LaunchPriceUnit.fiat, suiUsd: null);
      expect(cur.selectedUnit, LaunchPriceUnit.fiat);
      expect(cur.effectiveUnit, LaunchPriceUnit.sui);
      expect(cur.isFallback, isTrue);
      expect(cur.suiUsd, isNull);
    });

    test('回退时不换算、直接显示 SUI 数值', () {
      cur.configureForTest(unit: LaunchPriceUnit.fiat, suiUsd: null);
      final text = cur.format(1234, withSymbol: false);
      expect(text, isNot(contains('\$')));
      expect(text, contains('K'), reason: '紧凑显示 1.2K');
    });

    test('0 / 负数报价一律判为不可信', () {
      // configureForTest 收到非正数时也应视为无报价。
      cur.configureForTest(unit: LaunchPriceUnit.fiat, suiUsd: 0);
      // 0 被当作「清除」处理（suiUsd 参数非 null 但 <= 0 时由 hasSuiUsd 兜底）。
      expect(cur.hasSuiUsd, isFalse);
    });
  });

  group('有真实 SUI/USD 报价 → 按全局法币换算', () {
    test('选 \$ 时生效单位是法币', () {
      cur.configureForTest(unit: LaunchPriceUnit.fiat, suiUsd: 2.0);
      expect(cur.hasSuiUsd, isTrue);
      expect(cur.effectiveUnit, LaunchPriceUnit.fiat);
      expect(cur.isFallback, isFalse);
      expect(cur.unitLabel, '\$');
    });

    test('10 SUI × \$2 = \$20.00', () {
      cur.configureForTest(unit: LaunchPriceUnit.fiat, suiUsd: 2.0);
      expect(cur.format(10, withSymbol: true), '\$20.00');
    });

    test('选 SUI 时不换算', () {
      cur.configureForTest(unit: LaunchPriceUnit.sui, suiUsd: 2.0);
      expect(cur.effectiveUnit, LaunchPriceUnit.sui);
      expect(cur.format(10), contains('SUI'));
    });
  });

  test('全局法币切换生效（跟随 Money，不写死 USD）', () {
    Money.debugSet(currency: FiatCurrency.cny, rates: {'USD': 1, 'CNY': 7});
    cur.configureForTest(unit: LaunchPriceUnit.fiat, suiUsd: 1.0);
    // 10 SUI × $1 × 7 = ¥70。符号跟随全局 CNY。
    expect(cur.format(10), contains('¥'));
  });
}
