import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/contracts.dart';

/// 把所有内置模板的 Move 源码落盘到 /tmp/tmpl_test/`<id>`.move，
/// 供 tool/build_movec.sh 用真实 move 编译器逐个验证。
///
/// 为什么需要这个：模板源码是「发给用户直接编译」的产物，
/// 写错了用户编译失败就是废品。必须在 CI 里真编译一遍。
void main() {
  test('导出所有模板源码', () {
    final outDir = Directory('/tmp/tmpl_test');
    if (!outDir.existsSync()) outDir.createSync(recursive: true);
    for (final template in ContractTemplates.all) {
      final source = ContractTemplates.source(template, values: const {
        'module': 'testmod',
        'symbol': 'MIZU',
        'name': 'Mizu Coin',
        'decimals': '6',
      });
      File('${outDir.path}/${template.id}.move').writeAsStringSync(source);
      // ignore: avoid_print
      print('EXPORTED ${template.id}.move ${source.length}');
    }
    expect(ContractTemplates.all.length, greaterThanOrEqualTo(16));
  });

  test('每个模板都声明了可调调用参数', () {
    for (final template in ContractTemplates.all) {
      final params = ContractTemplates.paramsFor(template.id);
      expect(params, isNotEmpty, reason: '模板 ${template.id} 没有声明调用参数');
      for (final p in params) {
        expect(p.label, isNotEmpty);
        expect(p.defaultValue, isNotEmpty);
      }
    }
  });
}
