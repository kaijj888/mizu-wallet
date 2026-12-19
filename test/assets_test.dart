import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 资源打包回归：`assets/` 只包含直接文件，子目录漏声明时不会报错，
/// 只会在真机上静默显示兜底图（品牌 Logo 变成渐变块、代币图标变首字母）。
/// 这个测试保证 logo 与代币图标确实打进了包。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('品牌 Logo 与代币图标已声明在 pubspec 中', () async {
    for (final path in const [
      'assets/brand/logo.png',
      'assets/brand/logo_foreground.png',
      'assets/coins/sui.png',
      'assets/coins/usdc.png',
      'assets/coins/usdt.png',
      'assets/coins/deep.png',
      'assets/coins/navx.png',
    ]) {
      final data = await rootBundle.load(path);
      expect(data.lengthInBytes, greaterThan(0), reason: '$path 未打包进资源');
    }
  });
}
