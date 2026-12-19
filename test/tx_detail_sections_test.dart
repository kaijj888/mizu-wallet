import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/core/sui_api.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/detail_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'sui_fixtures.dart';

/// 交易详情对齐 OKX 浏览器的回归护栏。
///
/// 用户原话：
/// 「我点开了一个我们制作钱包的某个交易详情，和 okx 的浏览器里面的交易详情，
///   你可以自己看看」
///
/// OKX 浏览器的交易详情是**五个分区**：
/// 概览 / 输入 / 交易 / 余额变化 / 对象变化。
///
/// 这条护栏锁住四件事：
/// 1. **分区标签栏存在** —— 五个分区一个不少，用户不用往下划好几屏；
/// 2. **分区可切换** —— 点「余额变化」真的切到余额变化；
/// 3. **输入分区能显示 PTB 输入** —— 六种输入类型各自可辨；
/// 4. **余额变化按代币分组** —— 一个代币一行，而不是每个地址一行。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    // 用离线样本替换真实节点：断言渲染链路，不发起任何网络请求。
    SuiApi.instance.clientForTest = suiMockClient();
  });

  tearDown(() {
    SuiApi.instance.clientForTest = null;
  });

  group('交易详情五分区（对齐 OKX 浏览器）', _sectionUiTests);
  group('PTB 输入解析', _inputParsingTests);
  group('余额变化按代币分组', _balanceGroupTests);
}

// ---------------------------------------------------------------------------
// UI：分区标签栏 + 切换
// ---------------------------------------------------------------------------

void _sectionUiTests() {
  testWidgets('五个分区标签都在，默认停在「概览」', (tester) async {
    await _pumpDetail(tester);

    // 分段条只有 5 段等分宽度，标签用短形式（余额 / 对象）；完整说法
    // 「余额变化」「对象变化」留给下面的分区标题。
    for (final label in ['概览', '输入', '交易', '余额', '对象']) {
      expect(
        find.text(label),
        findsOneWidget,
        reason: 'OKX 浏览器的五个分区必须齐全，缺一个「$label」用户就找不到',
      );
    }

    // 默认分区是「概览」：概览里的「交易信息」标题应该可见。
    expect(find.text('交易信息'), findsOneWidget);
    // 而「输入」分区的内容不该同时出现。
    expect(find.text('3 项输入'), findsNothing);
  });

  testWidgets('点「输入」切到输入分区并列出 PTB 输入', (tester) async {
    await _pumpDetail(tester);
    await _tapSection(tester, '输入');

    // 样本里有 6 条输入。
    expect(find.text('6 项输入'), findsOneWidget);
    // 六种输入类型各有一个可辨识的标签（列表在下方，逐个滚到可见）。
    for (final label in ['纯值', 'Move 值', '自有对象', '共享对象', '接收中对象', '余额提取']) {
      await _scrollTo(tester, label);
      expect(find.text(label), findsOneWidget, reason: '输入类型「$label」必须可辨识');
    }
    // 概览的内容应该已经让位给输入分区。
    expect(find.text('交易信息'), findsNothing);
  });

  testWidgets('点「余额」切到余额变化分区，按代币分组', (tester) async {
    await _pumpDetail(tester);
    await _tapSection(tester, '余额');

    // 样本里 SUI 一个代币、COIN 一个代币 → 2 组。
    expect(find.text('2 个代币'), findsOneWidget);
    // 分组标题用 symbol 展示。
    expect(find.text('SUI'), findsWidgets);
  });

  testWidgets('点「交易」切到指令分区', (tester) async {
    await _pumpDetail(tester);
    await _tapSection(tester, '交易');

    // 「调用的方法」既是分区小标题也是卡片行头，出现两次是合理的。
    await _scrollTo(tester, '调用的方法');
    expect(find.text('调用的方法'), findsWidgets);
  });

  testWidgets('点「对象」切到对象分区', (tester) async {
    await _pumpDetail(tester);
    await _tapSection(tester, '对象');

    await _scrollTo(tester, 'NFT / 对象');
    expect(find.text('NFT / 对象'), findsOneWidget);
  });
}

// ---------------------------------------------------------------------------
// 解析：PTB inputs
// ---------------------------------------------------------------------------

void _inputParsingTests() {
  test('六种输入类型各解析出正确的关键字段', () async {
    final tx = await SuiApi.instance.transactionDetail('0xdigest');
    expect(tx, isNotNull);
    final inputs = tx!.inputs;
    expect(inputs, hasLength(6));

    // Pure：字节长度写进 detail。
    expect(inputs[0].type, 'Pure');
    expect(inputs[0].detail, '8 B');

    // MoveValue：类型 repr。
    expect(inputs[1].type, 'MoveValue');
    expect(inputs[1].typeName, 'u64');

    // OwnedOrImmutable：对象地址。
    expect(inputs[2].type, 'OwnedOrImmutable');
    expect(inputs[2].address, contains('0xbbb'));

    // SharedInput：地址 + 可变标记 + 初始版本。
    expect(inputs[3].type, 'SharedInput');
    expect(inputs[3].address, contains('0xccc'));
    expect(inputs[3].mutable, isTrue);
    expect(inputs[3].initialSharedVersion, 42);

    // Receiving：对象地址。
    expect(inputs[4].type, 'Receiving');
    expect(inputs[4].address, contains('0xddd'));

    // BalanceWithdraw：coin type。
    expect(inputs[5].type, 'BalanceWithdraw');
    expect(inputs[5].typeName, '0x2::sui::SUI');
  });

  test('未知输入类型也要保留下来（宁可少一行也不要错一行）', () async {
    final tx = TransactionDetail(
      digest: '0xd',
      status: 'SUCCESS',
      inputs: const [TxInput(type: 'SomeFutureInputType')],
    );
    expect(tx.inputs, hasLength(1));
    expect(tx.inputs.single.type, 'SomeFutureInputType');
  });
}

// ---------------------------------------------------------------------------
// 分组：余额变化按代币聚合
// ---------------------------------------------------------------------------

void _balanceGroupTests() {
  test('同一代币的多个地址变化合并成一个分组', () {
    final tx = TransactionDetail(
      digest: '0xd',
      status: 'SUCCESS',
      changes: [
        TxChange(
          owner: '0xa',
          coinType: '0x2::sui::SUI',
          amount: BigInt.from(-100),
        ),
        TxChange(
          owner: '0xb',
          coinType: '0x2::sui::SUI',
          amount: BigInt.from(100),
        ),
        TxChange(
          owner: '0xa',
          coinType: '0x9::usdc::USDC',
          amount: BigInt.from(500),
        ),
      ],
    );

    final groups = tx.balanceGroups;
    expect(groups, hasLength(2));

    // 按绝对净变化降序：USDC(+500) 在前，SUI(0) 在后。
    expect(groups.first.coinType, '0x9::usdc::USDC');
    expect(groups.first.net, BigInt.from(500));
    expect(groups.first.changes, hasLength(1));

    expect(groups.last.coinType, '0x2::sui::SUI');
    expect(groups.last.net, BigInt.zero);
    // 净额为 0 的代币仍然成组（两个地址互相抵消也是一条有用信息）。
    expect(groups.last.changes, hasLength(2));
  });

  test('零变化不进入分组', () {
    final tx = TransactionDetail(
      digest: '0xd',
      status: 'SUCCESS',
      changes: [
        TxChange(owner: '0xa', coinType: '0x2::sui::SUI', amount: BigInt.zero),
      ],
    );
    expect(tx.balanceGroups, isEmpty);
  });
}

// ---------------------------------------------------------------------------
// 脚手架
// ---------------------------------------------------------------------------

Future<void> _pumpDetail(WidgetTester tester) async {
  // 竖屏手机尺寸（1080×2340 @3x = 360×780 dp）。
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);

  final controller = WalletController();
  await tester.pumpWidget(
    MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData.dark(useMaterial3: true),
      home: DetailScreen(
        controller: controller,
        kind: DetailKind.transaction,
        value: '9xQm2vT7kR1sLp4bY8nCz3dEw6Fh5Jg2Kp1Ln0Mm7Tt',
      ),
    ),
  );
  // 等待异步加载完成。
  await tester.pumpAndSettle(const Duration(seconds: 1));
}

Future<void> _tapSection(WidgetTester tester, String label) async {
  await tester.tap(find.text(label));
  await tester.pumpAndSettle();
}

/// 把目标文案滚进可视区。
///
/// 详情页内容较长（输入有 6 条、对象变化有 NFT 列表），
/// 未构建的节点 `find.text` 找不到 —— 必须先滚。
///
/// ⚠️ 这里不用 `scrollUntilVisible`：它内部会对目标 finder 调
/// `element(finder)`，要求**唯一匹配**；而「调用的方法」这类文案在 UI 里
/// 会出现两次（分区小标题 + 卡片行头），会抛「Too many elements」。
Future<void> _scrollTo(WidgetTester tester, String label) async {
  final finder = find.text(label);
  var guard = 0;
  while (finder.evaluate().isEmpty && guard < 40) {
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -240));
    await tester.pump(const Duration(milliseconds: 120));
    guard++;
  }
  await tester.pumpAndSettle();
}
