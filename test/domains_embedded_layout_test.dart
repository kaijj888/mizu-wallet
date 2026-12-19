// 内嵌域名页的布局回归。
//
// 事故：首页把 `DomainsScreen(embedded: true)` 塞进 `SliverToBoxAdapter`（主轴无界），
// 而它当时外面套着 `AppBackground` —— 那是个「Stack + 两个 Positioned.fill」的
// 全屏背景，必须有界。无界时 debug 直接 assert，release 则把内容摆到「无限高的
// 中心」，空态标题跑到分段条上方、说明被分段条盖住（用户截图）。
//
// 这里把首页的 sliver 结构搬过来，断言两件事：
//   1. 不抛布局异常；
//   2. 空态整块都在分段条下方（不是压在它上面）。

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/domains_screen.dart';
import 'package:mizu_wallet/screens/domain_register_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/theme/app_theme.dart';

Widget _wrap(Widget body) => MaterialApp(
      locale: const Locale('zh'),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      theme: AppTheme.dark(),
      home: Scaffold(body: body),
    );

void main() {
  testWidgets('内嵌空态落在分段条下方，且不触发无界高度断言', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    const tabsKey = ValueKey('tabs');
    // address 传 null：不发网络请求，直接进空态。
    final screen = DomainsScreen(controller: WalletController(), embedded: true, address: null);

    await tester.pumpWidget(
      _wrap(
        CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 120, 16, 8),
              sliver: SliverToBoxAdapter(
                child: SizedBox(
                  key: tabsKey,
                  height: 42,
                  child: const Center(child: Text('代币 / NFT / 域名')),
                ),
              ),
            ),
            SliverToBoxAdapter(child: screen),
          ],
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull, reason: '无界高度下不能有布局异常');

    // 空态标题必须整体位于分段条下沿之下。
    final tabsBottom = tester.getBottomLeft(find.byKey(tabsKey)).dy;
    final title = find.text('还没有 .sui 域名');
    expect(title, findsOneWidget);
    expect(
      tester.getTopLeft(title).dy,
      greaterThan(tabsBottom),
      reason: '空态标题跑到分段条上方了 —— 内嵌时又套了全屏背景容器',
    );

    // 三步说明与注册按钮都在，且都在标题下方。
    // 步骤文案刻意不和页头那个「注册」按钮重名，否则断言分不清点的是哪个。
    for (final step in ['注册域名', '设解析地址', '设为主域名']) {
      expect(find.text(step), findsOneWidget, reason: '缺少步骤「$step」');
    }
    expect(find.text('注册 .sui 域名'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('注册 .sui 域名')).dy,
      greaterThan(tester.getTopLeft(title).dy),
    );
  });

  testWidgets('空态里的注册按钮进的是内置注册页，不是浏览器', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    final controller = WalletController();
    await tester.pumpWidget(
      _wrap(DomainsScreen(controller: controller, embedded: true, address: null)),
    );
    await tester.pump();

    await tester.tap(find.text('注册 .sui 域名'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(DomainRegisterScreen), findsOneWidget);
  });
}
