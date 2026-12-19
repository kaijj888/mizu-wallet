/// 地址溢出回归：用户截图里持有者地址整串横向撑破屏幕。
///
/// 根因：CopyableText 被塞进无界横向约束的 Row 时，内部 Expanded 会按内容
/// 固有宽度撑开，TextOverflow.ellipsis 不生效。现在组件对无界约束做了
/// ConstrainedBox 兜底，调用点也显式传 display 短地址 + Flexible。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/sui_address.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/widgets/common.dart';

void main() {
  final longAddr = '0x${'a' * 64}';

  Widget wrap(Widget child) => MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: child),
      );

  testWidgets('无界横向约束下，完整 64 hex 地址不再撑破布局', (tester) async {
    await tester.pumpWidget(wrap(
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [CopyableText(label: '地址', value: longAddr)],
        ),
      ),
    ));
    expect(tester.takeException(), isNull,
        reason: '无界约束必须走 ConstrainedBox 兜底');
    expect(find.byType(ConstrainedBox), findsWidgets);
  });

  testWidgets('有界但极窄（97px）且带 label，不再 RenderFlex 溢出', (tester) async {
    // 复现持有者行：Space 只剩 ~97px，固定 label(92)+gap+复制按钮(32)
    // 曾经撑爆 45px。现在 label 会按可用宽度收缩。
    await tester.pumpWidget(wrap(
      SizedBox(
        width: 97,
        child: CopyableText(
          label: '地址',
          value: longAddr,
          display: shortSuiAddress(longAddr, head: 8, tail: 6),
        ),
      ),
    ));
    expect(tester.takeException(), isNull,
        reason: '窄容器里固定宽度 label 必须让位');
  });

  testWidgets('有界 Row + Flexible + display 短地址，复制值仍是完整地址',
      (tester) async {
    final short = shortSuiAddress(longAddr, head: 8, tail: 6);
    await tester.pumpWidget(wrap(
      Row(
        children: [
          Flexible(
            child: CopyableText(
              label: '地址',
              value: longAddr,
              display: short,
            ),
          ),
          const Text('12.34%'),
        ],
      ),
    ));
    expect(tester.takeException(), isNull);
    // 显示短地址，但复制按钮拿到的仍是完整地址（主键/ID 不可截断）。
    expect(find.text(short), findsOneWidget);
    final copy = tester.widget<CopyButton>(find.byType(CopyButton));
    expect(copy.value, longAddr);
  });
}
