// ignore_for_file: avoid_print
//
// 手工验证兑换提供方的真实报价：直接打线上接口，看四个提供方是否都拿得到数。
// 运行：dart run tool/probe_quotes.dart
import 'package:mizu_wallet/core/swap_quotes.dart';

const sui = '0x2::sui::SUI';
const usdc = '0xdba34672e30cb065b1f93e3ab55318768fd6fef66c15942c9f7cb846e2f900e7::usdc::USDC';

Future<void> main() async {
  final venues = await SwapQuoteService.instance.fetch(
    fromType: sui,
    toType: usdc,
    amountRaw: '1000000000', // 1 SUI
    toDecimals: 6,
    fromDecimals: 9,
    spotRate: null,
    force: true,
  );
  print('提供方数量：${venues.length}');
  for (final venue in venues) {
    print('─' * 60);
    print('${venue.name}（${venue.kind}）  可用=${venue.available}');
    print('  输出量：${venue.amountOut}');
    print('  路径：${venue.hops.join(' → ')}');
    print('  网络费：${venue.feeSui} SUI');
    print('  滑点建议：${venue.slippagePercent}%');
    print('  说明：${venue.note}');
  }
}
