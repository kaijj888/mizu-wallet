// 「域名分段空态」布局复现台。
//
// 用户截图：空态标题与说明跑到了分段条**上方**，被分段条盖住。
// 这里把首页 `_sectionBody()` 的结构原样搬出来（AnimatedSize + AnimatedSwitcher +
// Stack），先从「代币列表」切到「域名」，稳定后截图，看能不能复现。
//
//   flutter test tool/preview/domains_empty_preview.dart --update-goldens

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/screens/domains_screen.dart';
import 'package:mizu_wallet/state/wallet_controller.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:mizu_wallet/theme/page_transitions.dart';
import 'package:mizu_wallet/widgets/common.dart';

Future<void> _loadFont(String family, List<String> paths) async {
  final loader = FontLoader(family);
  var any = false;
  for (final p in paths) {
    final f = File(p);
    if (!f.existsSync()) continue;
    loader.addFont(Future.value(ByteData.sublistView(Uint8List.fromList(await f.readAsBytes()))));
    any = true;
  }
  if (any) await loader.load();
}

void main() {
  setUpAll(() async {
    // 家族的**名字**必须和 AppTheme 的 fontFamilyFallback 对上，否则中文全是方块。
    const noto = ['/tmp/mizu_fonts/NotoSansSC-Regular.otf', '/tmp/mizu_fonts/NotoSansSC-Bold.otf'];
    await _loadFont('Noto Sans SC', noto);
    await _loadFont('Noto Sans CJK SC', noto);
    // 测试环境的默认家族是 Ahem（全字方块）。拉丁字符走主家族、不会触发
    // fallback，所以这里把 Noto 也注册成 Roboto，英文才不会显示成方块。
    await _loadFont('Roboto', noto);
    await _loadFont('MizuSubscript', const ['assets/fonts/MizuSubscript.ttf']);
    await _loadFont('monospace', const ['/tmp/mizu_fonts/NotoSansSC-Regular.otf']);
    await _loadFont('MaterialIcons', const [
      '/opt/flutter_new/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    ]);
  });

  testWidgets('切到域名分段后空态的位置', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        // 预览环境里默认家族是 Ahem（整屏方块）。把整个 textTheme 换到 Noto，
        // 按钮文字（走 labelLarge）才会一起正常。
        theme: () {
          final base = AppTheme.dark();
          return base.copyWith(
            textTheme: base.textTheme.apply(fontFamily: 'Noto Sans SC'),
            // 按钮的 label 走 ButtonStyle.textStyle，不继承 textTheme 的家族，
            // 不显式指定就会落到 Ahem 上（整块方块）。
            filledButtonTheme: FilledButtonThemeData(
              style: FilledButton.styleFrom(
                backgroundColor: base.colorScheme.primary,
                textStyle: const TextStyle(fontFamily: 'Noto Sans SC', fontSize: 15, fontWeight: FontWeight.w800),
              ),
            ),
            textButtonTheme: TextButtonThemeData(
              style: TextButton.styleFrom(
                textStyle: const TextStyle(fontFamily: 'Noto Sans SC', fontSize: 13, fontWeight: FontWeight.w700),
              ),
            ),
          );
        }(),
        home: const _Harness(),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    await tester.pump(const Duration(milliseconds: 600));

    await expectLater(
      find.byType(CustomScrollView),
      matchesGoldenFile('out/domains_empty.png'),
    );
  });
}

class _Harness extends StatefulWidget {
  const _Harness();

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  int section = 2;
  final controller = WalletController();

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Scaffold(
      body: AppBackground(
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(AppSpace.page, 140, AppSpace.page, AppSpace.gap),
              sliver: SliverToBoxAdapter(
                child: GestureDetector(
                  onTap: () => setState(() => section = 2),
                  child: Container(
                    height: 42,
                    decoration: BoxDecoration(
                      color: tone.surfaceAlt,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    alignment: Alignment.center,
                    child: Text('TABS $section', style: TextStyle(color: tone.textSoft)),
                  ),
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(AppSpace.page, 0, AppSpace.page, 130),
              sliver: SliverToBoxAdapter(child: _body()),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body() => AnimatedSize(
        duration: const Duration(milliseconds: 280),
        curve: AppMotionCurves.flow,
        alignment: Alignment.topCenter,
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 320),
          reverseDuration: const Duration(milliseconds: 170),
          switchInCurve: AppMotionCurves.flow,
          switchOutCurve: const Interval(0.78, 1, curve: Curves.easeOut),
          layoutBuilder: (current, previous) => Stack(
            alignment: Alignment.topCenter,
            children: [...previous, ?current],
          ),
          child: KeyedSubtree(
            key: ValueKey(section),
            child: section == 0
                ? Column(
                    children: List.generate(
                      8,
                      (i) => Container(
                        height: 56,
                        margin: const EdgeInsets.only(bottom: 8),
                        color: Colors.blue.withValues(alpha: 0.12),
                      ),
                    ),
                  )
                : DomainsScreen(controller: controller, embedded: true, address: null),
          ),
        ),
      );
}
