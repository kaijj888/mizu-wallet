import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/models.dart';

/// 回归测试：SUI 的**真实精度是 9 位（MIST）**，不是 6 位。
///
/// 用户截图实证：余额 0.001986682 SUI，兑换页却显示 0.00，
/// 而且「最小额都不能输入」。
///
/// 根因：某些路径把 SUI 当成 6 位小数处理，
/// 于是 0.001986682 被截断成 0.001986，数字对不上账；
/// 更糟的是输入校验直接判定「格式无效」，把按钮禁用了。
void main() {
  group('SUI 精度', () {
    test('短地址 → 9 位', () {
      expect(coinDecimals(suiCoinType), 9);
      expect(coinDecimals('0x2::sui::SUI'), 9);
    });

    test('完整零填充地址 → 也是 9 位（归一化必须生效）', () {
      const full = '0x0000000000000000000000000000000000000000000000000000000000000002::sui::SUI';
      expect(normalizeCoinType(full), suiCoinType);
      expect(coinDecimals(full), 9);
    });

    test('格式化 1986682 MIST = 0.001986682 SUI', () {
      expect(formatMist('1986682', coinType: suiCoinType), '0.001986682');
    });

    test('格式化不会把 SUI 金额截断成 6 位', () {
      // 6 位截断会得到 0.001986 —— 和链上余额对不上账。
      final text = formatMist('1986682', coinType: suiCoinType, maxDecimals: 9);
      expect(text, '0.001986682');
      expect(text, isNot('0.001986'));
    });

    test('普通代币仍是 6 位', () {
      const usdc =
          '0xdba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC';
      expect(coinDecimals(usdc), 6);
    });
  });
}
