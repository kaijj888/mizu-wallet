// ignore_for_file: avoid_print
import 'dart:io';
import 'package:mizu_wallet/core/contracts.dart';

void main() {
  final dir = Directory('/tmp/tpl');
  if (dir.existsSync()) dir.deleteSync(recursive: true);
  dir.createSync(recursive: true);
  for (final template in ContractTemplates.all) {
    final source = ContractTemplates.source(template);
    File('/tmp/tpl/${template.id}.move').writeAsStringSync(source);
    print('${template.id}: ${source.length} bytes');
  }
}
