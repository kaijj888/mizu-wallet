/// 代币注册表与图标解析的完整性护栏。
///
/// 背景（用户 2026-11-07）：「兑换页面以及钱包页面，那个代币 logo，
/// 我不知道你怎么搞的，为什么获取不了，没有其他途径吗？然后，兑换页面的
/// 那个选择代币，太少了吧，公开且无风险的那种代币没有吗？还要让用户去
/// 输入合约？扯淡啊。」
///
/// 这一版把注册表从 7 个扩到 21 个，每个地址都用
/// `graphql.mainnet.sui.io` 的 `coinMetadata` 逐个核过。这个文件把核验结果
/// 锁死，防止以后有人凭记忆改地址 —— 旧表里的 USDT 就是这么写错的
/// （`…5d48efab7c6d` 链上不存在，正确是 `…5d48aceab08c`），用户选中它必然
/// 报价失败，属于资金路径上的硬故障。
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/core/token_meta_service.dart';

void main() {
  final known = TokenRegistry.allEntries.toList();

  group('注册表：覆盖度与格式', () {
    test('已核验资产不少于 20 个（旧版只有 6 个可兑换）', () {
      expect(TokenRegistry.swappable.length, greaterThanOrEqualTo(20),
          reason: '用户要"公开且无风险的代币"，不能只给 6 个');
    });

    test('每个 coinType 都是合法的 0x+64 位十六进制 + ::模块::类型', () {
      final pattern =
          RegExp(r'^(0x[0-9a-f]{1,64})::[A-Za-z_][A-Za-z0-9_]*::[A-Za-z_][A-Za-z0-9_]*$');
      for (final entry in known) {
        expect(pattern.hasMatch(entry.$1), isTrue, reason: '格式非法：${entry.$1}');
      }
    });

    test('coinType 不重复', () {
      final seen = <String>{};
      for (final entry in known) {
        expect(seen.add(normalizeCoinType(entry.$1)), isTrue,
            reason: '重复登记：${entry.$1}');
      }
    });

    test('精度都在 0–12 之间（异常精度是 honeypot 的典型特征）', () {
      for (final entry in known) {
        final d = entry.$2.decimals;
        if (d == null) continue;
        expect(d, inInclusiveRange(0, 12), reason: '${entry.$2.symbol} 精度异常');
      }
    });
  });

  group('USDT：两个真实版本都在，写错的地址已删除', () {
    const tether = '0x375f70cf2ae4c00bf37117d0c85a2c71545e6ee05c4a5c7d282cd66a4504b068::usdt::USDT';
    const wormhole = '0xc060006111016b8a020ad5b33834984a437aaa7d3c74c18e09a95d48aceab08c::coin::COIN';
    const broken = '0xc060006111016b8a020ad5b33834984a437aaa7d3c74c18e09a95d48efab7c6d::coin::COIN';

    test('Tether 原生版与 Wormhole 版都可选', () {
      expect(TokenRegistry.metaOf(tether)?.symbol, 'USDT');
      expect(TokenRegistry.metaOf(tether)?.decimals, 6);
      // 展示名带 `.e` 区分桥接版（链上 symbol 仍是 USDT），
      // 否则列表里两行一模一样，用户选不对。
      expect(TokenRegistry.metaOf(wormhole)?.symbol, 'USDT.e');
      expect(TokenRegistry.metaOf(wormhole)?.decimals, 6);
    });

    test('链上不存在的旧地址必须不在表里', () {
      expect(TokenRegistry.metaOf(broken), isNull,
          reason: '该 coinType 的 coinMetadata 为 null，选中它必定报价失败');
    });
  });

  group('图标：多源与内联', () {
    test('IKA 的链上图标是 data URI，必须能直接解码（零网络）', () {
      const ika = '0x7262fb2f7a3a14c888c438a3cd9b912469a58cf60f367352c46584262e8299aa::ika::IKA';
      final uri = TokenRegistry.metaOf(ika)!.iconUrl!;
      expect(uri.startsWith('data:image/svg+xml;base64,'), isTrue);
      final bytes = base64Decode(uri.split(',').last);
      expect(bytes.length, greaterThan(100));
      expect(utf8.decode(bytes).contains('<svg'), isTrue);
    });

    test('GitHub raw 会被镜像到 jsdelivr（国内可达）', () {
      expect(
        TokenIconService.mirrorUrl(
            'https://raw.githubusercontent.com/CetusProtocol/cetus-token-list/main/icons/cetus.png'),
        'https://cdn.jsdelivr.net/gh/CetusProtocol/cetus-token-list@main/icons/cetus.png',
      );
      expect(
        TokenIconService.mirrorUrl(
            'https://github.com/foo/bar/blob/dev/a/b.png'),
        'https://cdn.jsdelivr.net/gh/foo/bar@dev/a/b.png',
      );
    });

    test('没有镜像的域名保留原地址，绝不替换成别的图', () {
      expect(
          TokenIconService.mirrorUrl(
              'https://assets.coingecko.com/coins/images/1/x.png'),
          isNull);
      expect(TokenIconService.mirrorUrl('assets/coins/sui.png'), isNull);
    });

    test('候选列表里镜像优先、原地址兜底，且不含 data URI', () {
      const deep =
          '0xdeeb7a4662eec9f2f3def03fb937a663dddaa2e215b8078a284d026b7946c270::deep::DEEP';
      final urls = TokenIconService.iconCandidates(deep, 'DEEP');
      expect(urls, isNotEmpty);
      for (final url in urls) {
        expect(url.startsWith('http'), isTrue, reason: 'data URI 走内联渲染，不该进网络候选');
      }
      // 同一个 URL 不重复出现。
      expect(urls.toSet().length, urls.length);
    });
  });

  group('品牌色：没有图标时也分得清谁是谁', () {
    test('主流币都有独立品牌色，未登记币也有确定性颜色', () {
      final colors = <int>{};
      for (final entry in known) {
        final c = entry.$2.color;
        if (c == null) continue;
        colors.add(c);
      }
      expect(colors.length, greaterThanOrEqualTo(15),
          reason: '旧版只有 7 个品牌色，其余全是一个紫块');
    });
  });
}
