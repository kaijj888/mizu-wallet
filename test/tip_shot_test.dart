/// 优先费「手动 2 SUI → 自动 0 SUI」的可视核验截图。
///
/// 用法：`flutter test test/tip_shot_test.dart --update-goldens`
/// 产物：`test/shots/tip_manual.png`、`test/shots/tip_auto.png`
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/slippage.dart';
import 'package:mizu_wallet/l10n/app_localizations.dart';
import 'package:mizu_wallet/widgets/slippage_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  group(
    '优先费截图',
    () {
      setUpAll(() async {
        TestWidgetsFlutterBinding.ensureInitialized();
        await _loadFont('NotoSC', [
          '/tmp/mizu_fonts/NotoSansSC-Regular.otf',
          '/tmp/mizu_fonts/NotoSansSC-Bold.otf',
        ]);
        await _loadFont('MaterialIcons', [
          '/opt/flutter_new/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
        ]);
        await _loadFont('monospace', ['/usr/share/fonts/truetype/noto/NotoSansMono-Regular.ttf']);
      });

      Future<void> pumpHost(WidgetTester tester, {required bool expand}) async {
        tester.view.physicalSize = const Size(1080, 1800);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});

        const initial = SlippageConfig(
          scope: SlippageScope.swap,
          mode: SlippageMode.manual,
          fixedPercent: 15.3,
          priorityFeeSui: 2,
        );
        var config = initial;
        final theme = ThemeData.dark(useMaterial3: true);
        await tester.pumpWidget(MaterialApp(
          locale: const Locale('zh'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: theme.copyWith(
            textTheme: theme.textTheme.apply(
              fontFamily: 'NotoSC',
              fontFamilyFallback: const ['NotoSC'],
            ),
          ),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(16),
              child: StatefulBuilder(
                builder: (context, setState) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SlippageSettings(
                      config: config,
                      autoPercent: 0.7,
                      autoFloorPercent: 0.5,
                      autoCeilingPercent: 20,
                      flat: true,
                      feeFiatText: '\$1.72',
                      networkFeeText: '0.0050 SUI',
                      onChanged: (next) => setState(() => config = next),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        if (expand) {
          await tester.tap(find.text('15.3%'));
          await tester.pumpAndSettle();
        }
      }

      testWidgets('shot: 手动档（滑点 15.3% + 优先费 2 SUI）', (tester) async {
        await pumpHost(tester, expand: true);
        await expectLater(
          find.byType(SlippageSettings),
          matchesGoldenFile('shots/tip_manual.png'),
        );
      });

      testWidgets('shot: 切到自动（优先费归 0 并写明来源）', (tester) async {
        await pumpHost(tester, expand: true);
        await tester.tap(find.text('自动'));
        await tester.pumpAndSettle();
        await expectLater(
          find.byType(SlippageSettings),
          matchesGoldenFile('shots/tip_auto.png'),
        );
      });
    },
    skip: autoUpdateGoldenFiles ? false : '截图工具，仅 --update-goldens 时运行',
  );
}
