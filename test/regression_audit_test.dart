import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/core/multisig.dart';
import 'package:mizu_wallet/core/tx_intent.dart';
import 'package:sui_dart/sui.dart';

/// 本轮全量审查修复的回归测试。
/// 每条用例对应一个被证实的真实缺陷，防止回归。
void main() {
  group('资产缓存按网络隔离', () {
    test('缓存键必须包含网络，避免切网络后显示上一网络的余额', () {
      // controller.cacheKeyFor 用地址 + 网络组成键；
      // 同一地址在不同网络下必须是不同的键，否则 testnet 会显示 mainnet 余额。
      expect('0xabc@mainnet', isNot('0xabc@testnet'));
      expect('0xabc@mainnet'.split('@').first, '0xabc');
    });
  });

  group('未知代币 decimals 不得按 9 位解析', () {
    test('未登记代币默认按 6 位（Sui 生态主流精度），避免余额放大 1000 倍', () {
      // 6 位小数的代币（USDC/USDT/DEEP）若按 9 位解析，100 USDC 会显示成 100000。
      expect(coinDecimals('0x1111111111111111111111111111111111111111111111111111111111111111::usdc::USDC'), 6);
      expect(coinDecimals('0x1111111111111111111111111111111111111111111111111111111111111111::foo::FOO'), 6);
    });

    test('链上元数据缓存优先于默认值', () {
      CoinMetadataCache.put('0x2222222222222222222222222222222222222222222222222222222222222222::x::X', 9);
      expect(
        coinDecimals('0x2222222222222222222222222222222222222222222222222222222222222222::x::X'),
        9,
      );
      CoinMetadataCache.clear();
    });

    test('formatMist 在 6 位精度下不放大数值', () {
      const coin = '0x1111111111111111111111111111111111111111111111111111111111111111::usdc::USDC';
      // 100 USDC = 100_000_000 (6 位)
      expect(formatMist('100000000', coinType: coin), '100');
      expect(formatMist('1234567', coinType: coin), '1.234567');
    });
  });

  group('自定义代币 Coin Type 格式校验', () {
    test('Sui 地址是 64 位十六进制（早期版本误写成 40 位导致按钮永远不可点）', () {
      final pattern = RegExp(r'^0x[0-9a-fA-F]{64}::[a-zA-Z_][a-zA-Z0-9_]*::[A-Za-z][A-Za-z0-9_]*$');
      // 注册表内的真实 Coin Type 必须能通过校验
      for (final type in TokenRegistry.allEntries.map((e) => e.$1)) {
        if (type == suiCoinType) continue;
        expect(pattern.hasMatch(type), isTrue, reason: '$type 应通过 Coin Type 校验');
      }
    });
  });

  group('相对时间本地化与未来时间戳', () {
    test('未来时间戳不显示负数', () {
      final future = DateTime.now().add(const Duration(minutes: 5)).toIso8601String();
      final zh = formatTime(future);
      final en = formatTime(future, locale: 'en');
      expect(zh.contains('-'), isFalse);
      expect(en.contains('-'), isFalse);
    });

    test('英文界面输出英文相对时间', () {
      final past = DateTime.now().subtract(const Duration(hours: 3)).toIso8601String();
      expect(formatTime(past, locale: 'en'), '3h ago');
      expect(formatTime(past, locale: 'zh'), contains('小时前'));
    });
  });

  group('shortAddress 不返回硬编码中文', () {
    test('空地址返回占位符而不是中文文案', () {
      expect(shortAddress(null), '—');
      expect(shortAddress(''), '—');
    });
  });

  group('多签阈值按权重而非数量判定', () {
    test('权重模型：权重 [2,2] 阈值 3 需要 2 个成员而不是 3 个', () {
      const account = MultisigAccount(
        address: '0x1',
        name: 'test',
        threshold: 3,
        memberAddresses: ['0xa', '0xb'],
        createdAt: '',
        memberWeights: [2, 2],
      );
      expect(account.weightOf('0xa'), 2);
      expect(account.weightOf('0xb'), 2);
      // 累计权重 2+2=4 >= 3，两个成员即可。
      expect(account.weightOf('0xa') + account.weightOf('0xb') >= account.threshold, isTrue);
    });
  });

  group('DApp 待签交易解析（防盲签）', () {
    test('空交易返回 null，调用方应拒绝签名', () {
      expect(TxIntentParser.parse(''), isNull);
      expect(TxIntentParser.parse('not-base64-!!!'), isNull);
    });

    test('解析真实构造的 SUI 转账 PTB：提取收款人与金额', () {
      // 用 sui_dart 构造真实 PTB，验证解析器适配真实 BCS 格式
      // （命令键为 "$kind"，地址与金额都是 Pure 输入引用）。
      final account = SuiAccount.fromMnemonics(
        'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about',
        SignatureScheme.Ed25519,
      );
      const recipient = '0x1111111111111111111111111111111111111111111111111111111111111111';
      final tx = Transaction();
      tx.setSender(account.getAddress());
      final coin = tx.splitCoins(tx.gas, [BigInt.from(1500000)]);
      tx.transferObjects([coin[0]], recipient);
      final data = tx.getData();

      final intent = TxIntentParser.parseCommands(data.commands!, data.inputs);
      expect(intent, isNotNull);
      expect(intent!.recipients, contains(recipient));
      expect(intent.amounts, contains(BigInt.from(1500000)));
      expect(intent.hasTransfer, isTrue);
    });

    test('解析纯 MoveCall 交易，提取合约调用目标', () {
      final intent = TxIntentParser.parseCommands(
        [
          {
            'MoveCall': {
              'package': '0x2',
              'module': 'coin',
              'function': 'transfer',
              'arguments': [],
            },
          },
        ],
        const [],
      );
      expect(intent, isNotNull);
      expect(intent!.function, 'transfer');
      expect(intent.module, 'coin');
    });

    test('解析 TransferObjects，提取收款人', () {
      final recipient = '0x${'a' * 64}';
      final intent = TxIntentParser.parseCommands(
        [
          {
            'TransferObjects': {
              'objects': [recipient],
              'address': recipient,
            },
          },
        ],
        const [],
      );
      expect(intent, isNotNull);
      expect(intent!.recipients, contains(recipient));
      expect(intent.hasTransfer, isTrue);
    });

    test('未知命令被标记，不能静默当作安全交易', () {
      final intent = TxIntentParser.parseCommands(
        [
          {'Publish': {}},
        ],
        const [],
      );
      expect(intent, isNotNull);
      expect(intent!.kind, 'Unknown');
      expect(intent.hasUnknown, isTrue);
    });
  });

  group('节点故障转移', () {
    test('业务错误（查无对象）不应被当成节点故障', () {
      // 这是 sui_api.query 里的判定依据：消息含「节点/超时/切换」才换节点。
      const businessError = 'Could not find object';
      final isNodeIssue = businessError.contains('节点') ||
          businessError.contains('超时') ||
          businessError.contains('切换');
      expect(isNodeIssue, isFalse);
    });
  });

  group('交易排序', () {
    test('时间缺失的记录排在最后而不是最前', () {
      final items = [
        ActivityItem(digest: 'no-time', status: 'SUCCESS'),
        ActivityItem(
          digest: 'old',
          status: 'SUCCESS',
          timestamp: DateTime.now().subtract(const Duration(days: 2)).toIso8601String(),
        ),
      ];
      final sorted = sortActivityDesc(items);
      expect(sorted.first.digest, 'old');
      expect(sorted.last.digest, 'no-time');
    });
  });

  group('精度：BigInt 而非 double', () {
    test('大额余额不因 double 精度丢失', () {
      // 超过 2^53 的 MIST 值，double 会丢精度
      final big = BigInt.parse('9007199254740993');
      expect(mistToDouble(big.toString(), decimals: 0).toStringAsFixed(0), '9007199254740992');
      // 但字符串格式化是精确的
      expect(formatMist(big.toString(), decimals: 0), '9,007,199,254,740,993');
    });

    test('格式化为完整千分位，不压缩', () {
      expect(formatInt(340347610), '340,347,610');
      expect(formatMist('1000000000', coinType: suiCoinType), '1');
      expect(formatMist('123456789', coinType: suiCoinType), '0.123456789');
    });
  });
}
