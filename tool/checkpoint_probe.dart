// 真实网络冒烟测试：直接打生产节点，验证新加的数据层方法确实能取到数据。
//
// 跑法：
//   export PATH=/opt/flutter_new/flutter/bin:$PATH
//   cd /root/work/mizu && dart run tool/checkpoint_probe.dart
//
// 这个脚本不进 flutter test（真实网络不适合放进 CI），只作为交付前的实测依据。
// ignore_for_file: avoid_print
import 'dart:convert';

import 'package:http/http.dart' as http;

const endpoint = 'https://graphql.mainnet.sui.io/graphql';

Future<Map<String, dynamic>> gql(String query, [Map<String, dynamic> variables = const {}]) async {
  final response = await http.post(
    Uri.parse(endpoint),
    headers: const {
      'content-type': 'application/json',
      'accept': 'application/json',
      'user-agent': 'Mizu-Wallet/4.3',
    },
    body: jsonEncode({'query': query, 'variables': variables}),
  );
  final decoded = jsonDecode(response.body) as Map<String, dynamic>;
  if (decoded['errors'] is List && (decoded['errors'] as List).isNotEmpty) {
    throw StateError('GraphQL error: ${jsonEncode(decoded['errors'])}');
  }
  return (decoded['data'] as Map<String, dynamic>?) ?? const {};
}

Future<void> main() async {
  // 1) 取最新区块序号
  final latest = await gql('{ checkpoint { sequenceNumber } }');
  final sequence = (latest['checkpoint'] as Map)['sequenceNumber'] as int;
  print('最新区块序号: $sequence');

  // 2) 区块详情（字段名按 introspection 实测）
  final detail = await gql(
    r'''
      query CheckpointDetailFull($sequence: UInt53!) {
        checkpoint(sequenceNumber: $sequence) {
          sequenceNumber digest previousCheckpointDigest contentDigest artifactsDigest
          timestamp networkTotalTransactions contentBcs summaryBcs
          rollingGasSummary { computationCost storageCost storageRebate nonRefundableStorageFee }
          validatorSignatures { signature signersMap }
          epoch { epochId startTimestamp endTimestamp referenceGasPrice totalCheckpoints totalTransactions }
          transactions(first: 50) { nodes { digest sender { address } effects { status timestamp } } pageInfo { hasNextPage endCursor } }
        }
      }
    ''',
    {'sequence': sequence},
  );
  final cp = detail['checkpoint'] as Map<String, dynamic>;
  print('  digest                = ${cp['digest']}');
  print('  previousCheckpointDigest = ${cp['previousCheckpointDigest']}');
  print('  contentDigest         = ${cp['contentDigest']}');
  print('  timestamp             = ${cp['timestamp']}');
  print('  networkTotalTx        = ${cp['networkTotalTransactions']}');
  print('  contentBcs 字节数      = ${base64.decode(cp['contentBcs'] as String).length}');
  print('  summaryBcs 字节数      = ${base64.decode(cp['summaryBcs'] as String).length}');
  print('  rollingGasSummary     = ${jsonEncode(cp['rollingGasSummary'])}');
  final signers = ((cp['validatorSignatures'] as Map)['signersMap'] as List).cast<int>();
  print('  签名者位图            = ${signers.length} 个，最大下标 ${signers.reduce((a, b) => a > b ? a : b)}');
  final epoch = cp['epoch'] as Map<String, dynamic>;
  print('  epoch                 = ${epoch['epochId']}  start=${epoch['startTimestamp']}  end=${epoch['endTimestamp']}');
  final txs = (cp['transactions'] as Map)['nodes'] as List;
  print('  区块内交易数          = ${txs.length}');

  // 3) 验证者分页（名字/地址/质押量在 contents.json 里）
  final validators = <Map<String, dynamic>>[];
  String? cursor;
  var pages = 0;
  do {
    final data = await gql(
      r'''
        query CheckpointValidators($sequence: UInt53!, $cursor: String) {
          checkpoint(sequenceNumber: $sequence) {
            epoch { validatorSet { activeValidators(first: 50, after: $cursor) { nodes { atRisk contents { json } } pageInfo { hasNextPage endCursor } } } }
          }
        }
      ''',
      {'sequence': sequence, 'cursor': cursor},
    );
    final conn = (((data['checkpoint'] as Map)['epoch'] as Map)['validatorSet'] as Map)['activeValidators'] as Map;
    validators.addAll((conn['nodes'] as List).cast<Map<String, dynamic>>());
    final pageInfo = conn['pageInfo'] as Map;
    pages++;
    if (pageInfo['hasNextPage'] != true) break;
    cursor = pageInfo['endCursor'] as String?;
    if (cursor == null) break;
  } while (true);
  print('  验证者数 = ${validators.length}（$pages 页）');
  final first = (validators.first['contents'] as Map)['json'] as Map<String, dynamic>;
  print('  首个验证者 = ${first['metadata']['name']}  ${first['metadata']['sui_address']}');
  print('    voting_power=${first['voting_power']}  sui_balance=${(first['staking_pool'] as Map)['sui_balance']}  commission_rate=${first['commission_rate']}');

  var sumStake = BigInt.zero;
  var signed = 0;
  final signedSet = signers.toSet();
  for (var i = 0; i < validators.length; i++) {
    final v = (validators[i]['contents'] as Map)['json'] as Map<String, dynamic>;
    sumStake += BigInt.parse((v['staking_pool'] as Map)['sui_balance'] as String);
    if (signedSet.contains(i)) signed++;
  }
  print('  质押量合计 = $sumStake  （${sumStake ~/ BigInt.from(1000000000)} SUI）');
  print('  本区块签名验证者数 = $signed');

  // 4) 验证者总数 / 总质押量
  final totals = await gql(
    r'''
      query CheckpointValidatorTotals($sequence: UInt53!) {
        checkpoint(sequenceNumber: $sequence) {
          epoch { validatorSet { contents { json } } }
        }
      }
    ''',
    {'sequence': sequence},
  );
  final contents = ((((totals['checkpoint'] as Map)['epoch'] as Map)['validatorSet'] as Map)['contents'] as Map)['json'] as Map<String, dynamic>;
  final active = contents['active_validators'] as List;
  print('  validatorSet.contents: active_validators=${active.length}  total_stake=${contents['total_stake']}');
  print('  sum(sui_balance) == total_stake ? ${sumStake == BigInt.parse(contents['total_stake'] as String)}');

  // 5) 区块列表指标（GraphQL 别名批量）
  final alias = StringBuffer('query CheckpointMetrics {\n');
  for (var i = 0; i < 3; i++) {
    alias.writeln('  c$i: checkpoint(sequenceNumber: ${sequence - i}) { sequenceNumber contentBcs validatorSignatures { signersMap } }');
  }
  alias.writeln('}');
  final metrics = await gql(alias.toString());
  for (var i = 0; i < 3; i++) {
    final node = metrics['c$i'] as Map<String, dynamic>;
    final size = base64.decode(node['contentBcs'] as String).length;
    final signersN = ((node['validatorSignatures'] as Map)['signersMap'] as List).length;
    print('  别名 c$i: seq=${node['sequenceNumber']}  size=${size}B  signers=$signersN');
  }

  // 6) 链指标（首页顶部）
  final chain = await gql(
    r'''
      query ChainMetrics {
        epoch { epochId startTimestamp endTimestamp totalCheckpoints totalTransactions }
        checkpoint { sequenceNumber timestamp networkTotalTransactions }
        checkpoints(last: 10) { nodes { sequenceNumber timestamp networkTotalTransactions } }
        epochs(last: 2) { nodes { epochId startTimestamp endTimestamp } }
      }
    ''',
  );
  final chainEpoch = chain['epoch'] as Map<String, dynamic>;
  final chainCp = chain['checkpoint'] as Map<String, dynamic>;
  final chainNodes = (chain['checkpoints'] as Map)['nodes'] as List;
  // checkpoints(last: N) 返回升序（最旧在前），这里按序号显式排序后取首尾。
  final sorted = (chainNodes.cast<Map<String, dynamic>>().toList())
    ..sort((a, b) => (a['sequenceNumber'] as int).compareTo(b['sequenceNumber'] as int));
  final oldest = sorted.first;
  final newest = sorted.last;
  final span = DateTime.parse(newest['timestamp'] as String).difference(DateTime.parse(oldest['timestamp'] as String)).inMilliseconds / 1000;
  final seqSpan = (newest['sequenceNumber'] as int) - (oldest['sequenceNumber'] as int);
  final delta = BigInt.parse('${newest['networkTotalTransactions']}') - BigInt.parse('${oldest['networkTotalTransactions']}');
  print('  链高度 = ${chainCp['sequenceNumber']}');
  print('  出块速度 = ${(span / seqSpan).toStringAsFixed(4)} s/块（$seqSpan 块 / $span 秒）');
  print('  实时 TPS = ${(delta.toDouble() / span).toStringAsFixed(2)}');
  print('  epoch = ${chainEpoch['epochId']}  totalCheckpoints=${chainEpoch['totalCheckpoints']}');
  print('  前一 epoch = ${jsonEncode((chain['epochs'] as Map)['nodes'])}');

  print('\n全部实测通过。');
}
