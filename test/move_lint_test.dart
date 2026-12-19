import 'package:flutter_test/flutter_test.dart';

import 'package:mizu_wallet/core/contracts.dart';
import 'package:mizu_wallet/core/move_lint.dart';

void main() {
  group('Move 结构检查', () {
    test('内置模板全部能通过结构检查', () {
      for (final template in ContractTemplates.all) {
        final source = ContractTemplates.source(template);
        final result = lintMoveSource(source);
        expect(
          result.isClean,
          isTrue,
          reason: '${template.name} 有结构问题：'
              '${result.issues.map((i) => 'L${i.line} ${i.message}').join('; ')}',
        );
      }
    });

    test('缺少 module 声明会报错', () {
      final result = lintMoveSource('public struct Foo has key { id: UID }');
      expect(result.hasError, isTrue);
      expect(result.issues.any((i) => i.message.contains('module')), isTrue);
    });

    test('花括号不配平会报错', () {
      final result = lintMoveSource('module a::b { public fun f() { }');
      expect(result.hasError, isTrue);
      expect(result.issues.any((i) => i.message.contains('}')), isTrue);
    });

    test('结构体缺少 abilities 会提示', () {
      final result = lintMoveSource('module a::b { public struct Foo { id: UID } }');
      expect(result.issues.any((i) => i.message.contains('能力声明')), isTrue);
    });

    test('注释里的括号不参与配对', () {
      final result = lintMoveSource('''
module a::b {
  // 这里写 { 也不该影响检查
  /* 块注释 { */
  public struct Foo has key, store { id: UID }
}
''');
      expect(result.hasError, isFalse);
    });

    test('统计函数 / 结构体数量', () {
      final result = lintMoveSource('''
module a::b {
  public struct Foo has key { id: UID }
  entry fun mint(ctx: &mut TxContext) { }
  public fun burn() { }
}
''');
      expect(result.stats['结构体'], 1);
      expect(result.stats['函数'], 2);
      expect(result.stats['entry'], 1);
    });
  });
}
