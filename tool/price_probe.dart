// ignore_for_file: avoid_print
//
// 手工验证行情服务：`dart run tool/price_probe.dart`
// 不参与 App 构建，只给开发期排查「某个币为什么没价格」用。
import 'package:mizu_wallet/core/price_service.dart';

Future<void> main() async {
  final watch = Stopwatch()..start();
  final prices = await PriceService.fetchAll();
  watch.stop();
  print('耗时 ${watch.elapsedMilliseconds}ms，共 ${prices.length} 个币种');
  for (final entry in prices.entries) {
    final type = entry.key;
    final short = type.length > 18 ? '${type.substring(0, 10)}…${type.substring(type.length - 6)}' : type;
    print('${entry.value.usd.toStringAsFixed(6).padLeft(14)}  '
        '${entry.value.change24h.toStringAsFixed(2).padLeft(7)}%  '
        '${(entry.value.source ?? '-').padLeft(9)}  $short');
  }
}
