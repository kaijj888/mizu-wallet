// 价格记法出图：验证「自绘下标」在真实 CJK 字体下是否成立。
//
// 背景：`0.0₅8086` 的 Unicode 码位（U+2080–2089）在 Noto Sans SC / CJK
// 全系 cmap 里都不存在（已用 fontTools 逐个查过），直接写字符串一定是豆腐块。
// 所以下标是 `PriceText` / `PriceGlyphs` 排出来的：字号 × 0.72、基线下移
// 0.14em。这个脚本把各档字号各渲染一遍，用眼睛确认「下标不糊、不飘、不
// 影响行高」——这类问题不会抛异常，只能看图。
//
// 用法：
//   flutter test tool/preview/price_notation_preview.dart --update-goldens
// 产物：tool/preview/out/price_notation.png

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/price_notation.dart';
import 'package:mizu_wallet/theme/app_theme.dart';
import 'package:mizu_wallet/widgets/subscript_price.dart';

Future<void> _loadFont(String family, List<String> paths) async {
  final loader = FontLoader(family);
  var any = false;
  for (final p in paths) {
    final f = File(p);
    if (!f.existsSync()) continue;
    loader.addFont(Future.value(
        ByteData.sublistView(Uint8List.fromList(await f.readAsBytes()))));
    any = true;
  }
  if (any) await loader.load();
}

/// 一组要验证的样本：meme 币各量级。
const _samples = <double>[
  0.0000080855, // FASTMOON 量级
  0.00005, // 用户举例的 0.00005 → 0.0₄5
  0.0001234, // 刚好够 4 个零
  0.012345, // 不触发下标
  3.14159,
];

Widget _row(String label, double v, TextStyle style) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 52,
            child: Text(label,
                style: const TextStyle(fontSize: 10, color: Color(0xFF8A94A6))),
          ),
          Expanded(child: PriceText(v, style: style, digits: 4)),
        ],
      ),
    );

void main() {
  setUpAll(() async {
    // 字体必须在 setUpAll 里加载：testWidgets 的 body 跑在 FakeAsync 里，
    // 在里面 `await` 真实文件 IO 会直接挂住（表现为「加载超时」）。
    await _loadFont('NotoSC', const [
      '/tmp/mizu_fonts/NotoSansSC-Regular.otf',
      '/tmp/mizu_fonts/NotoSansSC-Bold.otf',
    ]);
  });

  testWidgets('价格下标记法', (tester) async {
    await tester.binding.setSurfaceSize(const Size(420, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    const base = TextStyle(
      fontFamily: 'NotoSC',
      fontFamilyFallback: ['NotoSC'],
      color: Colors.white,
      fontFeatures: [FontFeature.tabularFigures()],
    );

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        home: ColoredBox(
          color: const Color(0xFF0B0F14),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('下标渲染 · 各档字号',
                    style: TextStyle(
                        fontFamily: 'NotoSC',
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF8A94A6))),
                const SizedBox(height: 8),
                // 详情页大价格
                for (final v in _samples.take(2))
                  _row('24px', v, base.copyWith(fontSize: 24, fontWeight: FontWeight.w900)),
                const Divider(color: Color(0xFF1E2732), height: 20),
                // 卡片价格 / 图例
                for (final v in _samples)
                  _row('13px', v, base.copyWith(fontSize: 13, fontWeight: FontWeight.w800)),
                const Divider(color: Color(0xFF1E2732), height: 20),
                // 图表轴刻度 / 读数
                for (final v in _samples)
                  _row('9.5px', v, base.copyWith(fontSize: 9.5, fontWeight: FontWeight.w600)),
                const Divider(color: Color(0xFF1E2732), height: 20),
                // 对照：旧实现的科学记数
                Text(
                  '对照 8.086e-6  /  ${PriceNotation.of(0.0000080855).plain}（Unicode 码位）',
                  style: base.copyWith(fontSize: 11, color: const Color(0xFF6B7686)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('out/price_notation.png'),
    );
  });
}
