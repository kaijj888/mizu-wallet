// 打狗平台界面截图，用于人工检查布局与美观。
//
// 用法：
//   flutter test test/launchpad_shot_test.dart --update-goldens
// 产物落在 test/shots/launchpad_*.png。
// 这是「本地看一眼」的工具，不进全量测试（golden 会因字体渲染抖动）。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_demo_data.dart';
import 'package:mizu_wallet/core/launchpad_repository.dart';
import 'package:mizu_wallet/core/models.dart';
import 'package:mizu_wallet/core/slippage.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/dapp_screen.dart';
import 'package:mizu_wallet/screens/launch_create_screen.dart';
import 'package:mizu_wallet/screens/launch_detail_screen.dart';
import 'package:mizu_wallet/screens/launchpad_screen.dart';
import 'package:mizu_wallet/screens/swap_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/widgets/common.dart';
import 'package:mizu_wallet/widgets/slippage_settings.dart';
import 'package:mizu_wallet/widgets/token_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// golden 测试默认用 Ahem 字体，中文全是豆腐块。这里从系统字体文件
/// 加载真实的中文字形（仅截图工具用，不写进 pubspec，不进 APK）。
/// golden 环境默认连 MaterialIcons 都不加载，图标全渲染成空心方块。
/// 从 Flutter SDK 缓存里加载真实图标字体，让截图能反映设备上的样子。
Future<void> _loadIconFont() async {
  const path = '/opt/flutter_new/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
  final file = File(path);
  if (!file.existsSync()) return;
  final loader = FontLoader('MaterialIcons');
  loader.addFont(Future.value(
      ByteData.sublistView(Uint8List.fromList(await file.readAsBytes()))));
  await loader.load();
}

/// `AppType.mono` 用 `fontFamily: 'monospace'`。真机有系统等宽字体，
/// golden 环境默认没有，会把短地址渲染成豆腐块 / 白条。这里加载一份，
/// 让截图能真实反映地址显示效果（仅截图工具用，不进 APK）。
Future<void> _loadMonoFont() async {
  const path = '/usr/share/fonts/truetype/noto/NotoSansMono-Regular.ttf';
  final file = File(path);
  if (!file.existsSync()) return;
  final loader = FontLoader('monospace');
  loader.addFont(Future.value(
      ByteData.sublistView(Uint8List.fromList(await file.readAsBytes()))));
  await loader.load();
}

Future<void> _loadCjkFont() async {
  const dir = '/tmp/mizu_fonts';
  for (final entry in {
    'NotoSC': [
      '$dir/NotoSansSC-Regular.otf',
      '$dir/NotoSansSC-Bold.otf',
    ],
  }.entries) {
    final loader = FontLoader(entry.key);
    for (final path in entry.value) {
      final file = File(path);
      if (!file.existsSync()) continue;
      final bytes = Uint8List.fromList(await file.readAsBytes());
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }
}

Widget _wrap(Widget child) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: ThemeData.dark(useMaterial3: true).copyWith(
        textTheme: ThemeData.dark(useMaterial3: true).textTheme.apply(
              fontFamily: 'NotoSC',
              fontFamilyFallback: const ['NotoSC'],
            ),
      ),
      home: child,
    );

Future<void> _pump(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3.0;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  await tester.pumpWidget(_wrap(child));
  await tester.pump();
  await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 120)));
  await tester.pumpAndSettle();
}

void main() {
  // 这是「本地看一眼」的截图工具，正确用法是显式带 `--update-goldens`。
  // 全量 `flutter test` 时整组跳过：一来 golden 会随 UI 微调频繁抖动，
  // 二来中文字体来自本机 /tmp，换环境后比对必然失败。
  // 用框架自带的 autoUpdateGoldenFiles 判定，不需要自定义环境变量。
  group(
    '打狗平台界面截图',
    () {
      setUpAll(() async {
        TestWidgetsFlutterBinding.ensureInitialized();
        await _loadCjkFont();
        await _loadIconFont();
        await _loadMonoFont();
      });

      testWidgets('shot: 打狗平台主屏（新币分区）', (tester) async {
        await _pump(tester, Scaffold(
          body: LaunchpadScreen(
            controller: WalletController(),
            repository: const DemoLaunchpadRepository(),
          ),
        ));
        await expectLater(
          find.byType(LaunchpadScreen),
          matchesGoldenFile('shots/launchpad_home.png'),
        );
      });

      testWidgets('shot: 发射配置页', (tester) async {
        await _pump(tester, LaunchCreateScreen(controller: WalletController()));
        await expectLater(
          find.byType(LaunchCreateScreen),
          matchesGoldenFile('shots/launchpad_create.png'),
        );
      });

      testWidgets('shot: 币详情页', (tester) async {
        await _pump(tester, LaunchDetailScreen(
          controller: WalletController(),
          coin: kDemoLaunchCoins.first,
          repository: const DemoLaunchpadRepository(),
          position: kDemoPositions[kDemoLaunchCoins.first.coinType],
        ));
        await expectLater(
          find.byType(LaunchDetailScreen),
          matchesGoldenFile('shots/launchpad_detail.png'),
        );
      });

      // 下面三张专门给用户点名的两处问题做可视验证：
      // ① 快捷金额可自定义 / 滑点可设置；② 安全检查三态；③ 地址不再溢出。
      Future<void> pumpDetail(WidgetTester tester) => _pump(
            tester,
            LaunchDetailScreen(
              controller: WalletController(),
              coin: kDemoLaunchCoins.first,
              repository: const DemoLaunchpadRepository(),
              position: kDemoPositions[kDemoLaunchCoins.first.coinType],
            ),
          );

      testWidgets('shot: 买卖面板（快捷金额自定义 + 滑点设置）', (tester) async {
        await pumpDetail(tester);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -760));
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(LaunchDetailScreen),
          matchesGoldenFile('shots/launchpad_detail_trade.png'),
        );
      });

      // 报价后的面板：验证 Gas / 滑点 / 价格冲击 / 最小到手都是**真实计算值**，
      // 不是写死的 0.0050 SUI / 5.0%。
      testWidgets('shot: 报价详情（Gas 与滑点为真实值，非写死）', (tester) async {
        await pumpDetail(tester);
        // 下单面板是半屏弹层：从吸底「买入」打开，不再靠滚动去找内联表单。
        await tester.tap(find.text('买入').first);
        await tester.pumpAndSettle();

        final amountField = find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.hintText == '输入 SUI 数量',
        );
        expect(amountField, findsWidgets);
        await tester.enterText(amountField.first, '1.5');
        await tester.pumpAndSettle();
        await tester.tap(find.text('获取报价'));
        await tester.pumpAndSettle();

        await expectLater(
          find.byType(LaunchDetailScreen),
          matchesGoldenFile('shots/launchpad_detail_quote.png'),
        );
      });

      testWidgets('shot: 签名前安全校验（三态，未执行不画绿勾）', (tester) async {        await pumpDetail(tester);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -1450));
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(LaunchDetailScreen),
          matchesGoldenFile('shots/launchpad_detail_checks.png'),
        );
      });

      testWidgets('shot: 持有者（图表页二级分区，地址不溢出）', (tester) async {
        await pumpDetail(tester);
        // 二级 Tab 在 K 线下方，先滚下去让它进入布局（sliver 懒加载）。
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -420));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('launch-subtab-1')));
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(LaunchDetailScreen),
          matchesGoldenFile('shots/launchpad_holders.png'),
        );
      });

      // ---- v4.8.1：对齐 OKX 的四个主 Tab（用户截图驱动）----
      testWidgets('shot: OKX 布局·图表页（二级分区在图表下方）', (tester) async {
        await pumpDetail(tester);
        await expectLater(
          find.byType(LaunchDetailScreen),
          matchesGoldenFile('shots/launchpad_okx_chart.png'),
        );
      });

      testWidgets('shot: OKX 布局·基础信息（数据态）', (tester) async {
        await pumpDetail(tester);
        await tester.tap(find.descendant(
          of: find.byKey(const ValueKey<String>('launch-main-tabs')),
          matching: find.text('基础信息'),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.text('数据').first);
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(LaunchDetailScreen),
          matchesGoldenFile('shots/launchpad_okx_basics.png'),
        );
      });

      testWidgets('shot: OKX 布局·流动性', (tester) async {
        await pumpDetail(tester);
        await tester.tap(find.descendant(
          of: find.byKey(const ValueKey<String>('launch-main-tabs')),
          matching: find.text('流动性'),
        ));
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(LaunchDetailScreen),
          matchesGoldenFile('shots/launchpad_okx_liquidity.png'),
        );
      });

      // 兑换页滑点面板：自动 / 手动两张卡的内容居中（用户："整体偏左了"）。
      // 与打狗页共用 `_modeCard`，这张图即两页的共同证据。
      testWidgets('shot: 兑换页滑点面板（自动/手动两卡居中）', (tester) async {
        await _pump(tester, SwapScreen(controller: WalletController()));
        // 折叠摘要行本身就是展开发开关（点「手动」那一行，不是 MAX 按钮）。
        await tester.tap(find
            .ancestor(of: find.text('手动'), matching: find.byType(InkWell))
            .first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await expectLater(
          find.byType(SwapScreen),
          matchesGoldenFile('shots/swap_slippage_panel.png'),
        );
      });

      // 切到自动后的样子：自动值 + 来源说明 + 手动值已保留（用户 2026-11-07
      // 反馈"切自动上面的值没变"）。这张图是"自动档现在会解释自己"的证据。
      // 用户三次咬住「手动改参数 → 切自动 → 值没变」。
      // 这张图把「从 50.8% 变成 0.7%」并排摆出来：切换动作留下的可见证据。
      testWidgets('shot: 滑点 手动 50.8% → 自动 0.7%（切换后数值必变）',
          (tester) async {
        var config = const SlippageConfig(
          scope: SlippageScope.swap,
          mode: SlippageMode.manual,
          fixedPercent: 50.8,
        );
        await tester.pumpWidget(_wrap(
          Scaffold(
            body: SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: StatefulBuilder(
                  builder: (context, setState) => SlippageSettings(
                    config: config,
                    autoPercent: 0.7,
                    autoFloorPercent: 0.5,
                    autoCeilingPercent: 20,
                    flat: true,
                    onChanged: (next) => setState(() => config = next),
                  ),
                ),
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.text('50.8%'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('自动'));
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(SlippageSettings),
          matchesGoldenFile('shots/slippage_manual_to_auto.png'),
        );
      });

      testWidgets('shot: 兑换页滑点·自动档（值会变且有来源说明）', (tester) async {
        await _pump(tester, SwapScreen(controller: WalletController()));
        await tester.tap(find
            .ancestor(of: find.text('手动'), matching: find.byType(InkWell))
            .first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('自动'));
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(SwapScreen),
          matchesGoldenFile('shots/swap_slippage_auto.png'),
        );
      });

      // 「动态」整页在 v4.8.2 删除（用户要求）；成交改在图表页二级分区里看，
      // 这里改成截「交易活动」分区，同时覆盖新的 `$ / SUI` 分段开关。
      testWidgets('shot: OKX 布局·交易活动（含美元/SUI 分段开关）', (tester) async {
        await pumpDetail(tester);
        await tester.drag(find.byType(CustomScrollView), const Offset(0, -420));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('launch-subtab-3')));
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(LaunchDetailScreen),
          matchesGoldenFile('shots/launchpad_okx_trades.png'),
        );
      });

      testWidgets('shot: 应用页（自建区块浏览器入口）', (tester) async {
        await _pump(tester, Scaffold(body: DappScreen(controller: WalletController())));
        await expectLater(
          find.byType(DappScreen),
          matchesGoldenFile('shots/launchpad_dapp_explorer_entry.png'),
        );
      });

      testWidgets('shot: 兑换代币选择器（持有 + 内置 + 自定义）', (tester) async {
        TokenRegistry.registerCustom(
          '0xaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa::meme::MYTOK',
          const TokenMeta(symbol: 'MYTOK', decimals: 6),
        );
        // 带一份持仓：证明「我持有的」分组在最上面，且每行都印了合约地址。
        // 用户 2026-11-07：「有余额的为什么不靠前显示，然后余额也没有显示」。
        final controller = WalletController();
        const address =
            '0x0000000000000000000000000000000000000000000000000000000000000001';
        controller.currentAddress = address;
        // 直接写内存缓存，不走 cacheOverview —— 它要 SharedPreferences，
        // golden 环境没有插件通道会一直挂着。
        final cacheKey = controller.cacheKeyFor(address, controller.network);
        controller.overviewCache[cacheKey] = const WalletOverview(
            balances: [
              TokenBalance(
                coinType:
                    '0x5d4b302506645c37ff133b98c4b50a5ae14841659738d6d733d59d0d217a93bf::coin::COIN',
                rawBalance: '1284500000',
              ),
              TokenBalance(
                coinType:
                    '0xc060006111016b8a020ad5b33834984a437aaa7d3c74c18e09a95d48aceab08c::coin::COIN',
                rawBalance: '32000000',
              ),
              TokenBalance(coinType: suiCoinType, rawBalance: '2450000000'),
            ],
          objects: [],
        );
        controller.overviewCacheTime[cacheKey] = DateTime.now();
        await _pump(tester, Scaffold(
          body: TokenPickerSheet(
            controller: controller,
            currentType: suiCoinType,
          ),
        ));
        await expectLater(
          find.byType(TokenPickerSheet),
          matchesGoldenFile('shots/launchpad_token_picker.png'),
        );
        controller.currentAddress = null;
      });

      testWidgets('shot: 独立路由页面（无 Scaffold）不再出现黄色双下划线', (tester) async {
        // 复现用户截图的场景：页面被 push 出去、本身没有 Scaffold。
        // 以前这里每个副标题下面都会有一条刺眼的黄色双下划线。
        await _pump(tester, AppBackground(
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const PageIntro(
                    title: '区块浏览器',
                    subtitle: 'Sui Mainnet · 实时区块与交易',
                  ),
                  const SizedBox(height: 28),
                  const SectionTitle('最新区块', subtitle: '最新在左 · 左右滑动'),
                  const SizedBox(height: 20),
                  const SectionTitle('链上概览', subtitle: '横向滑动查看'),
                  const SizedBox(height: 20),
                  const SectionTitle('最新交易', subtitle: '10 笔 · 实时更新'),
                ],
              ),
            ),
          ),
        ));
        await expectLater(
          find.byType(AppBackground),
          matchesGoldenFile('shots/launchpad_no_underline.png'),
        );
      });
    },
    skip: autoUpdateGoldenFiles ? false : '截图工具，仅 --update-goldens 时运行',
  );
}
