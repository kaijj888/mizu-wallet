import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:mizu_wallet/core/sui_api.dart';

import 'sui_fixtures.dart';

/// 解析层回归测试：用「官方 GraphQL 真实响应形状」的离线样本喂给 SuiApi，
/// 确保字段改名 / 多一层嵌套 / 数字用字符串传输这类问题能被立刻发现。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    SuiApi.instance.clientForTest = suiMockClient();
  });

  tearDown(() {
    SuiApi.instance.clientForTest = null;
  });

  test('networkStats 解析 epoch / checkpoint / TPS 序列', () async {
    final stats = await SuiApi.instance.networkStats(network: 'mainnet');
    expect(stats.epoch, 1297);
    expect(stats.checkpoint, 123456789);
    expect(stats.gasPrice, '750');
    expect(stats.totalTransactions, BigInt.parse('9876543210'));
    // 第二个 checkpoint 0.3 秒内 3 笔 → 10 TPS
    expect(stats.tps, closeTo(10, 0.01));
    expect(stats.tpsHistory.length, 1);
    expect(stats.epochStart, isNotNull);
  });

  test('transactions 解析方法名与余额变动', () async {
    final page = await SuiApi.instance.transactions(network: 'mainnet');
    expect(page.items, hasLength(1));
    final item = page.items.single;
    expect(item.status, 'SUCCESS');
    expect(item.moveCalls, hasLength(1));
    expect(item.moveCalls.single.function, 'swap_exact_input');
    expect(item.moveCalls.single.module, 'router');
    expect(item.methodLabel, contains('router::swap_exact_input'));
    // 余额变动：SUI 支出为负、USDC 收入为正，且被归一化到完整 coin type
    expect(item.changes, hasLength(2));
    expect(item.changes.first.amount, BigInt.parse('-12000000000'));
    expect(item.changes.last.coinType, contains('::coin::COIN'));
    expect(page.hasMore, isTrue);
    expect(page.cursor, 'cursor-1');
  });

  test('checkpoints 按序号倒序返回并带出块内交易数', () async {
    final page = await SuiApi.instance.checkpoints(network: 'mainnet');
    expect(page.items.map((e) => e.sequence), [200, 199]);
    expect(page.items.first.transactionCount, 2);
    expect(page.items.last.transactionCount, 1);
    expect(page.hasMore, isTrue);
  });
}
