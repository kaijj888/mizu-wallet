/// 代币图标**必须本地可用**的护栏。
///
/// ## 背景
///
/// 用户三次反馈「币种的 logo 获取不到」。前两次的修法都在网络上找出路
/// （jsdelivr 镜像、GraphQL 兜底、超时看门狗），本质是"提高成功率"，
/// 不是"保证成功"。国内网络下 `bridge-assets.sui.io` / `assets.coingecko.com`
/// / `arweave.net` 任何一个整体不可达，降级链就变成"依次超时"。
///
/// 4.8.5 起把 21 个已核验资产的官方图标全部打进 APK：
/// **主流币一次网络请求都不发**，断网也照常显示。
///
/// 这个文件钉死三件事：
/// 1. 注册表里每个可兑换币都有内置图标，且文件真实存在、尺寸合理；
/// 2. 跨链版（`USDC.e`）复用主体图标，不会退化成字母块；
/// 3. `TokenAvatar` 拿到 `…::coin::COIN` 这种占位符号时，会回查注册表
///    拿到真实符号 —— 否则内置图标查不到，又滑回网络碰运气。
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/core/token_meta_service.dart';
import 'package:mizu_wallet/widgets/common.dart';

/// 从 PNG 的 IHDR 读宽高（第 16–23 字节，大端）。
(int, int)? pngSize(String path) {
  final bytes = File(path).readAsBytesSync();
  if (bytes.length < 24) return null;
  if (bytes[0] != 0x89 || bytes[1] != 0x50) return null;
  final data = ByteData.sublistView(bytes, 16, 24);
  return (data.getUint32(0), data.getUint32(4));
}

void main() {
  group('每个已核验代币都有本地图标', () {
    test('注册表 swappable 全部命中内置图标，且文件存在', () {
      final missing = <String>[];
      final badFile = <String>[];
      for (final (coinType, meta) in TokenRegistry.swappable) {
        final asset = TokenIconService.builtinIcon(meta.symbol);
        if (asset == null) {
          missing.add('${meta.symbol} ($coinType)');
          continue;
        }
        final file = File(asset);
        if (!file.existsSync() || file.lengthSync() < 1024) {
          badFile.add('$asset (${meta.symbol})');
        }
      }
      expect(missing, isEmpty,
          reason: '这些币没有内置图标，国内网络下必然显示字母块：\n${missing.join('\n')}');
      expect(badFile, isEmpty, reason: '图标文件缺失或过小：\n${badFile.join('\n')}');
    });

    test('图标尺寸不小于 128px（避免在高分屏上糊成马赛克）', () {
      final tooSmall = <String>[];
      for (final (_, meta) in TokenRegistry.swappable) {
        final asset = TokenIconService.builtinIcon(meta.symbol);
        if (asset == null) continue;
        final size = pngSize(asset);
        if (size == null) {
          tooSmall.add('$asset 不是合法 PNG');
          continue;
        }
        if (size.$1 < 128 || size.$2 < 128) {
          tooSmall.add('$asset = ${size.$1}x${size.$2}');
        }
      }
      expect(tooSmall, isEmpty, reason: tooSmall.join('\n'));
    });

    test('跨链版本复用主体图标：USDC.e / USDT.e 不退化成字母块', () {
      expect(TokenIconService.builtinIcon('USDC.e'), 'assets/coins/usdc.png');
      expect(TokenIconService.builtinIcon('USDT.e'), 'assets/coins/usdt.png');
      expect(TokenIconService.builtinIcon('usdc.e'), 'assets/coins/usdc.png');
    });

    test('未登记的野币返回 null（走网络 + 字母兜底，不假装有图）', () {
      expect(TokenIconService.builtinIcon('RANDOMCOIN'), isNull);
      expect(TokenIconService.builtinIcon(''), isNull);
    });

    test('大小写与空白不敏感', () {
      expect(TokenIconService.builtinIcon(' sui '), 'assets/coins/sui.png');
      expect(TokenIconService.builtinIcon('SuiUSDe'), 'assets/coins/suiusde.png');
      expect(TokenIconService.builtinIcon('hBTC'), 'assets/coins/hbtc.png');
    });
  });

  group('TokenAvatar：占位符号也能找回真实图标', () {
    testWidgets('coinType 是 …::coin::COIN、symbol 传 COIN 时，仍用 usdc.png',
        (tester) async {
      // 这是 send_screen 的真实调用形态：symbol 由 coinSymbol(coinType) 推出来，
      // 对 `0x…::coin::COIN` 只能得到 "COIN"。
      const wormholeUsdc =
          '0x5d4b302506645c37ff133b98c4b50a5ae14841659738d6d733d59d0d217a93bf::coin::COIN';

      await tester.pumpWidget(const MaterialApp(
        home: Scaffold(
          body: Center(
            child: TokenAvatar(symbol: 'COIN', coinType: wormholeUsdc, size: 40),
          ),
        ),
      ));
      await tester.pump();

      final images = tester.widgetList<Image>(find.byType(Image));
      expect(images, isNotEmpty, reason: '占位符号不能把内置图标挡掉');
      final asset = images.first.image;
      expect(asset, isA<AssetImage>());
      expect((asset as AssetImage).assetName, 'assets/coins/usdc.png');
    });
  });
}
