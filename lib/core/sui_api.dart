import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';
import 'models.dart';

/// 节点/网关类故障：可以自动切换节点重试。
const _nodeIssueCodes = <String>{
  'error.nodeBusy',
  'error.nodeUnavailable',
  'error.nodeVersionMismatch',
  'error.nodeQuotaLimited',
  'error.connectionTimeout',
  'error.networkInterrupted',
};

/// Sui 网关调用失败。
///
/// 文案以 i18n key 承载（`error.*`），由 [message] 按当前语言渲染；
/// 远端返回的原始业务报错用 [SuiApiException.raw] 携带，不做翻译。
class SuiApiException implements Exception {
  const SuiApiException(this.code, {this.args = const {}}) : rawMessage = '';

  /// 远端返回的原始报错（不翻译）。
  const SuiApiException.raw(this.rawMessage) : code = '', args = const {};

  /// 错误码（i18n key）。
  final String code;

  /// 文案里的占位符参数。
  final Map<String, String> args;

  /// 远端原文（仅 [SuiApiException.raw] 有值）。
  final String rawMessage;

  /// 提示文案（按当前语言渲染）。
  String get message => rawMessage.isNotEmpty ? rawMessage : AppLocalizations.tOf(code, args);

  /// 是否属于节点故障（可用于自动切换节点重试）。
  bool get isNodeIssue => _nodeIssueCodes.contains(code);

  @override
  String toString() => message;
}

class SuiNode {
  const SuiNode({
    required this.id,
    required this.name,
    required this.url,
    this.builtIn = false,
    this.latency,
    this.healthy,
    this.tier = NodeTier.public,
    this.note = '',
    this.needsApiKey = false,
    this.signupUrl,
  });
  final String id;
  final String name;
  final String url;
  final bool builtIn;
  final int? latency;
  final bool? healthy;

  /// 节点分组，节点页按这个分段展示。
  final NodeTier tier;

  /// 一句话说明这个节点是什么来路。
  final String note;

  /// 该服务商的免费额度是否需要自己申请 API Key。
  ///
  /// 需要 Key 的服务商我们**不内置具体地址**（地址里含个人 token），
  /// 而是给出注册链接，用户自己在「自定义节点」里填。
  final bool needsApiKey;

  /// 需要 API Key 时，指向该服务商的注册/控制台页面。
  final String? signupUrl;

  SuiNode copyWith({int? latency, bool? healthy}) => SuiNode(
        id: id,
        name: name,
        url: url,
        builtIn: builtIn,
        latency: latency ?? this.latency,
        healthy: healthy ?? this.healthy,
        tier: tier,
        note: note,
        needsApiKey: needsApiKey,
        signupUrl: signupUrl,
      );
}

/// 节点分组：官方直连最稳，公共网关作为备份。
enum NodeTier {
  official,
  public,
  custom,
}

/// 需要 API Key 的国际服务商目录。
///
/// 收录标准来自 **Sui 官方文档的 RPC Providers 表格**
/// （https://docs.sui.io/develop/accessing-data/rpc-providers），
/// 只列官方点名认可的服务商，避免塞一堆野路子端点。
///
/// 这些服务商的地址里含个人 token，无法内置，只能给出注册入口，
/// 由用户在「自定义节点」里填自己的地址。
class SuiProvider {
  const SuiProvider({
    required this.name,
    required this.signupUrl,
    required this.docsUrl,
    required this.note,
    this.supportsGraphql = true,
    this.freeTier = true,
  });

  final String name;

  /// 注册 / 控制台地址。
  final String signupUrl;

  /// 官方文档地址。
  final String docsUrl;

  /// 一句话说明（含免费额度情况）。
  final String note;

  /// 是否提供 GraphQL 接口。
  final bool supportsGraphql;

  /// 是否有免费额度。
  final bool freeTier;
}

class SuiApi {
  SuiApi._();
  static final instance = SuiApi._();
  http.Client _client = http.Client();

  /// 请求 UA。声明自己是真实的 Sui 钱包客户端，便于服务商识别与限流。
  static const _userAgent = 'Mizu-Wallet/4.3 (Sui; Android)';

  /// 测试注入点：widget 测试里替换为 MockClient；传 null 还原真实客户端。
  // ignore: avoid_setters_without_getters
  set clientForTest(http.Client? client) => _client = client ?? http.Client();

  static const endpoints = {
    'mainnet': 'https://graphql.mainnet.sui.io/graphql',
    'testnet': 'https://graphql.testnet.sui.io/graphql',
    'devnet': 'https://graphql.devnet.sui.io/graphql',
  };

  /// 内置节点池。
  ///
  /// 分三类：
  /// 1. **官方直连** —— Mysten Labs 自家的 GraphQL 集群，带 `?pop=` 参数
  ///    可以指定到亚太 / 美洲 / 欧洲入口。同一份数据，多个 POP，延迟差别很大。
  /// 2. **公共网关** —— 第三方服务商托管的 Sui GraphQL。全部实测能返回
  ///    与官方**同一个 chainIdentifier**（`4btiuiMPvEENst`），说明是同一条链。
  /// 3. **需要 API Key 的服务商** —— 见 [SuiProvider]，只给注册入口。
  ///
  /// 注意：Sui 官方的 **JSON-RPC 公共端点已经关停**
  /// （testnet 2025-07-06 那周、mainnet 2025-07-20 那周），
  /// 端点会返回 `JSON-RPC on public fullnodes has been deprecated`。
  /// 所以本 App 只走 GraphQL，不要再加 JSON-RPC 分支。
  static List<SuiNode> builtInNodes(String network) {
    if (network == 'testnet') {
      return const [
        SuiNode(
          id: 'official',
          name: 'Sui 官方 · Testnet',
          url: 'https://graphql.testnet.sui.io/graphql',
          builtIn: true,
          tier: NodeTier.official,
          note: 'Mysten Labs 官方直连',
        ),
        SuiNode(
          id: 'official-apac',
          name: 'Sui 官方 · Testnet 亚太 POP',
          url: 'https://graphql.testnet.sui.io/graphql?pop=apac',
          builtIn: true,
          tier: NodeTier.official,
          note: '官方亚太入口',
        ),
        SuiNode(
          id: 'official-amer',
          name: 'Sui 官方 · Testnet 美洲 POP',
          url: 'https://graphql.testnet.sui.io/graphql?pop=amer',
          builtIn: true,
          tier: NodeTier.official,
          note: '官方美洲入口',
        ),
        SuiNode(
          id: 'official-emea',
          name: 'Sui 官方 · Testnet 欧洲 POP',
          url: 'https://graphql.testnet.sui.io/graphql?pop=emea',
          builtIn: true,
          tier: NodeTier.official,
          note: '官方欧洲入口',
        ),
        SuiNode(
          id: 'tatum',
          name: 'Tatum · Testnet',
          url: 'https://sui-testnet.gateway.tatum.io/graphql',
          builtIn: true,
          tier: NodeTier.public,
          note: '公共网关 · 备份',
        ),
        SuiNode(
          id: 'rpcpool',
          name: 'RPCPool · Testnet',
          url: 'https://testnet.sui.rpcpool.com/graphql',
          builtIn: true,
          tier: NodeTier.public,
          note: '公共节点池 · 备份',
        ),
        SuiNode(
          id: 'one-ro',
          name: '01.ro · Testnet',
          url: 'https://sui-testnet.01.ro/graphql',
          builtIn: true,
          tier: NodeTier.public,
          note: '公共节点 · 备份',
        ),
      ];
    }
    if (network == 'devnet') {
      return const [
        SuiNode(
          id: 'official',
          name: 'Sui 官方 · Devnet',
          url: 'https://graphql.devnet.sui.io/graphql',
          builtIn: true,
          tier: NodeTier.official,
          note: 'Mysten Labs 官方直连',
        ),
        SuiNode(
          id: 'tatum',
          name: 'Tatum · Devnet',
          url: 'https://sui-devnet.gateway.tatum.io/graphql',
          builtIn: true,
          tier: NodeTier.public,
          note: '公共网关 · 备份',
        ),
      ];
    }
    // Mainnet：官方 4 个 POP + 6 家实测可用的公共网关。
    // 公共网关这一组每一家都返回过与官方一致的 chainIdentifier。
    return const [
      SuiNode(
        id: 'official',
        name: 'Sui 官方 · Mainnet',
        url: 'https://graphql.mainnet.sui.io/graphql',
        builtIn: true,
        tier: NodeTier.official,
        note: 'Mysten Labs 官方直连',
      ),
      SuiNode(
        id: 'official-apac',
        name: 'Sui 官方 · 亚太 POP',
        url: 'https://graphql.mainnet.sui.io/graphql?pop=apac',
        builtIn: true,
        tier: NodeTier.official,
        note: '官方亚太入口',
      ),
      SuiNode(
        id: 'official-amer',
        name: 'Sui 官方 · 美洲 POP',
        url: 'https://graphql.mainnet.sui.io/graphql?pop=amer',
        builtIn: true,
        tier: NodeTier.official,
        note: '官方美洲入口',
      ),
      SuiNode(
        id: 'official-emea',
        name: 'Sui 官方 · 欧洲 POP',
        url: 'https://graphql.mainnet.sui.io/graphql?pop=emea',
        builtIn: true,
        tier: NodeTier.official,
        note: '官方欧洲入口',
      ),
      SuiNode(
        id: 'rpcpool',
        name: 'RPCPool · Mainnet',
        url: 'https://mainnet.sui.rpcpool.com/graphql',
        builtIn: true,
        tier: NodeTier.public,
        note: '公共节点池 · 备份',
      ),
      SuiNode(
        id: 'tatum',
        name: 'Tatum · Mainnet',
        url: 'https://sui-mainnet.gateway.tatum.io/graphql',
        builtIn: true,
        tier: NodeTier.public,
        note: '公共网关 · 备份',
      ),
      SuiNode(
        id: 'one-ro',
          name: '01.ro · Mainnet',
        url: 'https://sui.01.ro/graphql',
        builtIn: true,
        tier: NodeTier.public,
        note: '公共节点 · 备份',
      ),
      SuiNode(
        id: 'blockpi',
        name: 'BlockPI · Mainnet',
        url: 'https://sui-mainnet.blockpi.network/v1/graphql',
        builtIn: true,
        tier: NodeTier.public,
        note: '公共网关 · 需 API Key',
        needsApiKey: true,
        signupUrl: 'https://blockpi.io/chain/sui',
      ),
      SuiNode(
        id: 'nodereal',
        name: 'NodeReal · Mainnet',
        url: 'https://sui-mainnet.nodereal.io/',
        builtIn: true,
        tier: NodeTier.public,
        note: '公共网关 · 需 API Key',
        needsApiKey: true,
        signupUrl: 'https://nodereal.io/',
      ),
      SuiNode(
        id: 'publicnode',
        name: 'PublicNode · Mainnet',
        url: 'https://sui-mainnet.publicnode.com/graphql',
        builtIn: true,
        tier: NodeTier.public,
        note: '公共网关 · 需 API Key',
        needsApiKey: true,
        signupUrl: 'https://publicnode.com/',
      ),
      SuiNode(
        id: 'quicknode',
        name: 'QuickNode · Mainnet',
        url: 'https://sui-mainnet.quicknode.com/graphql',
        builtIn: true,
        tier: NodeTier.public,
        note: '商业节点 · 需 API Key',
        needsApiKey: true,
        signupUrl: 'https://dashboard.quicknode.com/',
      ),
      SuiNode(
        id: 'alchemy',
        name: 'Alchemy · Mainnet',
        url: 'https://sui-mainnet.g.alchemy.com/v2/demo',
        builtIn: true,
        tier: NodeTier.public,
        note: '商业节点 · 需 API Key',
        needsApiKey: true,
        signupUrl: 'https://dashboard.alchemy.com/',
      ),
    ];
  }

  /// 需要自行申请 API Key 的国际服务商目录。
  ///
  /// 全部来自 Sui 官方文档的 RPC Providers 表格
  /// （https://docs.sui.io/develop/accessing-data/rpc-providers），
  /// 只收录官方点名认可的服务商。
  static const List<SuiProvider> providers = [
    SuiProvider(
      name: 'QuickNode',
      signupUrl: 'https://dashboard.quicknode.com/',
      docsUrl: 'https://docs.quicknode.com/sui/sui-graphql',
      note: '商业节点 · 有免费试用额度',
    ),
    SuiProvider(
      name: 'BlockPi',
      signupUrl: 'https://blockpi.io/chain/sui',
      docsUrl: 'https://docs.blockpi.io/',
      note: '每 30 天 5000 万 RU 免费额度',
    ),
    SuiProvider(
      name: 'Alchemy',
      signupUrl: 'https://dashboard.alchemy.com/',
      docsUrl: 'https://www.alchemy.com/docs/sui',
      note: '商业节点 · 有免费额度',
    ),
    SuiProvider(
      name: 'NodeReal',
      signupUrl: 'https://nodereal.io/',
      docsUrl: 'https://docs.nodereal.io/',
      note: '公共节点 · 免费额度有限',
    ),
    SuiProvider(
      name: 'PublicNode',
      signupUrl: 'https://publicnode.com/',
      docsUrl: 'https://publicnode.com/',
      note: '公共节点 · 免费注册',
    ),
    SuiProvider(
      name: 'Chainstack',
      signupUrl: 'https://app.chainstack.com/',
      docsUrl: 'https://docs.chainstack.com/',
      note: '商业节点 · 支持归档查询',
    ),
    SuiProvider(
      name: 'Ankr',
      signupUrl: 'https://www.ankr.com/rpc/',
      docsUrl: 'https://www.ankr.com/docs/rpc/sui/',
      note: '商业节点 · 免费额度有限',
    ),
    SuiProvider(
      name: 'Thirdweb',
      signupUrl: 'https://thirdweb.com/',
      docsUrl: 'https://thirdweb.com/',
      note: '公共节点 · 免费注册',
    ),
    SuiProvider(
      name: 'P2P.org',
      signupUrl: 'https://p2p.org/',
      docsUrl: 'https://docs.p2p.org/',
      note: '公共节点 · 提供归档服务',
    ),
    SuiProvider(
      name: 'Natsai',
      signupUrl: 'https://natsai.xyz/',
      docsUrl: 'https://docs.natsai.xyz/',
      note: '公共节点 · 免费注册',
    ),
    SuiProvider(
      name: 'GetBlock',
      signupUrl: 'https://getblock.io/',
      docsUrl: 'https://getblock.io/docs/',
      note: '商业节点 · 支持多链',
    ),
    SuiProvider(
      name: 'Dwellir',
      signupUrl: 'https://dwellir.com/',
      docsUrl: 'https://docs.dwellir.com/',
      note: '公共节点 · 提供归档服务',
    ),
    SuiProvider(
      name: 'Triton One',
      signupUrl: 'https://triton.one/',
      docsUrl: 'https://docs.triton.one/',
      note: '商业节点 · 提供归档服务',
    ),
    SuiProvider(
      name: 'ZAN',
      signupUrl: 'https://zan.top/',
      docsUrl: 'https://docs.zan.top/',
      note: '公共节点 · 亚洲节点较多',
    ),
    SuiProvider(
      name: 'NodeInfra',
      signupUrl: 'https://nodeinfra.com/',
      docsUrl: 'https://docs.nodeinfra.com/',
      note: '公共节点 · 支持 GraphQL',
    ),
    SuiProvider(
      name: 'Inodra',
      signupUrl: 'https://www.inodra.com/',
      docsUrl: 'https://docs.inodra.com/',
      note: '公共节点 · 支持 GraphQL',
    ),
    SuiProvider(
      name: 'Blockvision',
      signupUrl: 'https://blockvision.org/',
      docsUrl: 'https://docs.blockvision.org/',
      note: '商业节点 · 提供归档查询',
    ),
  ];

  /// 走当前选定节点执行一条 GraphQL 查询，返回 `data` 段。
  ///
  /// 给需要自己组装查询的模块用（例如 gas 估算要翻多个分页）。
  /// 走同一条故障转移链，节点挂了会自动换下一个。
  ///
  /// 注意：[query] 已经剥掉了 HTTP 响应外层的 `{"data": …}`，
  /// 这里**不能**再取一次 `['data']`，否则永远是空 Map。
  Future<Map<String, dynamic>> rawQuery(
    String operation,
    Map<String, dynamic> variables, {
    String network = 'mainnet',
    Duration timeout = const Duration(seconds: 14),
  }) async {
    return query(operation, variables, network: network, timeout: timeout);
  }

  Future<Map<String, dynamic>> query(
    String operation,
    Map<String, dynamic> variables, {
    String network = 'mainnet',
    String? endpoint,
    Duration timeout = const Duration(seconds: 14),
  }) async {    final official = endpoints[network] ?? endpoints['mainnet']!;
    var selectedUrl = endpoint;
    if (selectedUrl == null) {
      try {
        final preferences = await SharedPreferences.getInstance();
        final selectedId = preferences.getString('selected_node_$network');
        if (selectedId != null && selectedId != 'official') {
          for (final node in builtInNodes(network)) {
            if (node.id == selectedId) selectedUrl = node.url;
          }
          if (selectedUrl == null) {
            final custom = await customNodes();
            for (final node in custom) {
              if (node.id == selectedId) selectedUrl = node.url;
            }
          }
        }
      } catch (_) {
        // 节点选择读取失败不阻塞查询：直接用官方节点。
      }
    }
    // 故障转移链：首选节点 → 官方 → 其余内置节点 → 自定义节点。
    final candidates = <String>[];
    if (selectedUrl != null) candidates.add(selectedUrl);
    if (!candidates.contains(official)) candidates.add(official);
    for (final node in builtInNodes(network)) {
      if (!candidates.contains(node.url)) candidates.add(node.url);
    }
    if (selectedUrl == null) {
      for (final node in await customNodes()) {
        if (!candidates.contains(node.url)) candidates.add(node.url);
      }
    }
    Object? lastError;
    for (var attempt = 0; attempt < candidates.length; attempt++) {
      final requestUrl = candidates[attempt];
      final isLast = attempt == candidates.length - 1;
      final uri = Uri.tryParse(requestUrl);
      if (uri == null || uri.scheme != 'https') continue;
      try {
        final response = await _client
            .post(
              uri,
              headers: const {
                'content-type': 'application/json',
                'accept': 'application/json',
                // 部分国际网关（BlockPI / PublicNode 等）在缺少浏览器 UA 时
                // 直接回 403 Forbidden。带上正常 UA 是必要的，不是伪装。
                'user-agent': _userAgent,
              },
              body: jsonEncode({'query': operation, 'variables': variables}),
            )
            .timeout(timeout);
        if (response.statusCode == 429) {
          throw const SuiApiException('error.nodeBusy');
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw const SuiApiException('error.nodeUnavailable');
        }
        final body = jsonDecode(response.body) as Map<String, dynamic>;
        if (body['errors'] is List && (body['errors'] as List).isNotEmpty) {
          final message = ((body['errors'] as List).first as Map)['message'].toString();
          if (message.contains('Unknown field') || message.contains('expected selection')) {
            throw const SuiApiException('error.nodeVersionMismatch');
          }
          if (message.contains('Exceeded the maximum number') ||
              message.contains('backing store')) {
            // 当前节点单请求查询配额受限：换下一个节点重试。
            throw const SuiApiException('error.nodeQuotaLimited');
          }
          // 业务错误（如查无对象）不换节点重试，直接抛出。
          throw SuiApiException.raw(message);
        }
        return body['data'] as Map<String, dynamic>? ?? <String, dynamic>{};
      } on SuiApiException catch (error) {
        // 节点故障（限流 / 不可用 / 版本不一致 / 配额）才换节点重试；
        // 业务错误直接抛出，不做无意义的节点轮询。
        if (!error.isNodeIssue) rethrow;
        lastError = error;
        if (isLast) rethrow;
      } on TimeoutException catch (error) {
        lastError = error;
        if (isLast) {
          throw const SuiApiException('error.connectionTimeout');
        }
      } catch (error) {
        lastError = error;
        if (isLast) {
          throw const SuiApiException('error.networkInterrupted');
        }
      }
    }
    if (lastError is SuiApiException) throw lastError;
    throw const SuiApiException('error.networkInterrupted');
  }

  /// 查询活跃验证者数量。ValidatorSet 不再提供 totalCount，
  /// 需按游标分页数一遍（每页上限 50）。
  Future<int> validatorCount({String network = 'mainnet'}) async {
    var count = 0;
    String? cursor;
    for (var page = 0; page < 4; page++) {
      final operation = '''
        query Validators(\$cursor: String) {
          epoch { validatorSet { activeValidators(first: 50, after: \$cursor) { nodes { atRisk } pageInfo { hasNextPage endCursor } } } }
        }
      ''';
      final data = await query(operation, {'cursor': cursor}, network: network);
      final connection = (((data['epoch'] as Map?)?['validatorSet'] as Map?)?['activeValidators']) as Map?;
      if (connection == null) break;
      count += ((connection['nodes'] as List?) ?? []).length;
      final pageInfo = connection['pageInfo'] as Map<String, dynamic>? ?? {};
      if (pageInfo['hasNextPage'] != true) return count;
      cursor = pageInfo['endCursor'] as String?;
      if (cursor == null) return count;
    }
    return count;
  }

  Future<NetworkStats> networkStats({String network = 'mainnet'}) async {
    const operation = r'''
      query NetworkOverview {
        epoch {
          epochId referenceGasPrice startTimestamp
          fundSize
          protocolConfigs { protocolVersion }
        }
        checkpoint { sequenceNumber networkTotalTransactions }
        checkpoints(last: 10) {
          nodes { timestamp transactions { nodes { digest } } }
        }
      }
    ''';
    final data = await query(operation, const {}, network: network);
    // 验证者数与主查询并行拉取，失败时静默为 0，不影响首页渲染。
    final validators = validatorCount(network: network).catchError((_) => 0);
    final epoch = data['epoch'] as Map<String, dynamic>? ?? {};
    final checkpoint = data['checkpoint'] as Map<String, dynamic>? ?? {};
    final checkpoints = (((data['checkpoints'] as Map?)?['nodes']) as List? ?? [])
        .cast<Map<String, dynamic>>();

    var tps = 0.0;
    final history = <double>[];
    if (checkpoints.length > 1) {
      // Per-checkpoint TPS series: tx count / seconds since previous checkpoint.
      for (var i = 1; i < checkpoints.length; i++) {
        final prev = DateTime.tryParse(asStringOrNull(checkpoints[i - 1]['timestamp']) ?? '');
        final curr = DateTime.tryParse(asStringOrNull(checkpoints[i]['timestamp']) ?? '');
        final count = (((checkpoints[i]['transactions'] as Map?)?['nodes']) as List? ?? []).length;
        if (prev != null && curr != null) {
          final seconds = curr.difference(prev).inMilliseconds / 1000.0;
          history.add(seconds > 0 ? count / seconds : 0);
        }
      }
      if (history.isNotEmpty) {
        // 最近窗口均值作为实时 TPS
        final window = history.length > 8 ? history.sublist(history.length - 8) : history;
        tps = window.reduce((a, b) => a + b) / window.length;
      }
    }

    double? stakedPercent;
    final fund = asBigInt(epoch['fundSize']);
    if (fund > BigInt.zero) {
      const totalSupply = 10000000000.0; // 10B SUI
      stakedPercent = (fund / BigInt.from(1000000000)) / totalSupply * 100;
    }
    final validatorTotal = await validators;

    return NetworkStats(
      epoch: asInt(epoch['epochId']),
      checkpoint: asInt(checkpoint['sequenceNumber']),
      gasPrice: asStringOrNull(epoch['referenceGasPrice']) ?? '0',
      totalTransactions: asBigInt(checkpoint['networkTotalTransactions']),
      tps: tps,
      updatedAt: DateTime.now(),
      tpsHistory: history,
      // validatorCount 由独立分页查询获得；失败不影响首页其它数据。
      validatorCount: validatorTotal,
      epochStart: asStringOrNull(epoch['startTimestamp']),
      epochDurationMs: 86400000,
      stakedPercent: stakedPercent,
    );
  }

  /// 近 24h 基准区块缓存：定位一次后 10 分钟内复用，避免每次轮询都做插值。
  static final Map<String, ({DateTime at, BigInt total})> _baselineCache = {};

  /// 活跃地址采样缓存（采样 300 笔要 6 个请求，不能每 12 秒跑一次）。
  static final Map<String, ({DateTime at, int active, double rate, int sampled})> _sampleCache = {};

  /// 验证者数缓存：要按游标翻页数一遍，成本比其它指标高一个数量级。
  static final Map<String, ({DateTime at, int count})> _validatorCache = {};

  /// 区块浏览器顶部概览。
  ///
  /// 每一步都独立降级：
  /// - 主查询失败 → 全部为 null，页面显示 `—`；
  /// - 24h 基准区块定位失败 → 24h 交易量/涨跌为 null；
  /// - 活跃地址采样失败 → 保留上一次采样，没有则 null。
  /// 任何一步都不会抛出到 UI。
  Future<NetworkOverview> networkOverview({
    String network = 'mainnet',
    double? suiPrice,
    double? suiChange24h,
  }) async {
    Map<String, dynamic>? data;
    try {
      data = await query(_overviewQuery, const {}, network: network);
    } catch (_) {
      data = null;
    }

    int epoch = 0;
    var gasPrice = '0';
    BigInt? totalTx;
    var tps = 0.0;
    double? tpsAverage;
    double? avgTxPerBlock;
    BigInt? txCount24h;
    double? txCountChange;
    var validators = 0;

    if (data != null) {
      try {
        final epochJson = data['epoch'] as Map<String, dynamic>? ?? const {};
        final checkpoint = data['checkpoint'] as Map<String, dynamic>? ?? const {};
        epoch = asInt(epochJson['epochId']);
        gasPrice = asStringOrNull(epochJson['referenceGasPrice']) ?? '0';
        totalTx = asBigInt(checkpoint['networkTotalTransactions']);
        if (totalTx == BigInt.zero) totalTx = null;

        final nodes = (((data['checkpoints'] as Map?)?['nodes']) as List? ?? []).cast<Map<String, dynamic>>();
        // 实时 TPS：相邻区块的累计交易数之差 / 时间差，比数「区块里有几笔交易」更准。
        final perBlock = <double>[];
        for (var i = 1; i < nodes.length; i++) {
          final prevTime = DateTime.tryParse(asStringOrNull(nodes[i - 1]['timestamp']) ?? '');
          final currTime = DateTime.tryParse(asStringOrNull(nodes[i]['timestamp']) ?? '');
          final delta = asBigInt(nodes[i]['networkTotalTransactions']) - asBigInt(nodes[i - 1]['networkTotalTransactions']);
          if (prevTime == null || currTime == null || delta <= BigInt.zero) continue;
          final seconds = currTime.difference(prevTime).inMilliseconds / 1000.0;
          if (seconds <= 0) continue;
          perBlock.add(delta.toDouble());
          tpsAverage = ((tpsAverage ?? 0) + delta.toDouble() / seconds);
        }
        if (perBlock.isNotEmpty) {
          avgTxPerBlock = perBlock.reduce((a, b) => a + b) / perBlock.length;
          tpsAverage = (tpsAverage ?? 0) / perBlock.length;
          // 最近 2 个窗口的瞬时 TPS 作为「实时」值，避免整段窗口过于平滑。
          final tail = perBlock.length > 2 ? perBlock.sublist(perBlock.length - 2) : perBlock;
          var sum = 0.0;
          var secondsSum = 0.0;
          for (var i = nodes.length - tail.length; i < nodes.length; i++) {
            final prevTime = DateTime.tryParse(asStringOrNull(nodes[i - 1]['timestamp']) ?? '');
            final currTime = DateTime.tryParse(asStringOrNull(nodes[i]['timestamp']) ?? '');
            if (prevTime == null || currTime == null) continue;
            final seconds = currTime.difference(prevTime).inMilliseconds / 1000.0;
            if (seconds <= 0) continue;
            sum += asBigInt(nodes[i]['networkTotalTransactions']).toDouble() -
                asBigInt(nodes[i - 1]['networkTotalTransactions']).toDouble();
            secondsSum += seconds;
          }
          if (secondsSum > 0) tps = sum / secondsSum;
        }

        // 前一日：上一个「完整」epoch 的交易数（Sui 主网 epoch 恰好 24h）。
        BigInt? previousDay;
        for (final node in (((data['epochs'] as Map?)?['nodes']) as List? ?? []).cast<Map<String, dynamic>>()) {
          if (asStringOrNull(node['endTimestamp']) == null) continue;
          previousDay = asBigInt(node['totalTransactions']);
        }

        final sequence = asInt(checkpoint['sequenceNumber']);
        final now = DateTime.tryParse(asStringOrNull(checkpoint['timestamp']) ?? '');
        if (sequence > 0 && now != null) {
          // 出块间隔优先用本 epoch 的平均值（epoch 恰好 24h，样本量大），
          // 只有拿不到 epoch 统计时才退化成最近 6 个区块的间隔。
          var perCheckpoint = 0.0;
          final epochStart = DateTime.tryParse(asStringOrNull(epochJson['startTimestamp']) ?? '');
          final epochCheckpoints = asInt(epochJson['totalCheckpoints']);
          if (epochStart != null && epochCheckpoints > 0) {
            final elapsed = now.difference(epochStart).inMilliseconds / 1000.0;
            if (elapsed > 0) perCheckpoint = elapsed / epochCheckpoints;
          }
          if (perCheckpoint <= 0 && nodes.length > 1) {
            final oldest = nodes.first;
            final oldestSeq = asInt(oldest['sequenceNumber']);
            final oldestTime = DateTime.tryParse(asStringOrNull(oldest['timestamp']) ?? '');
            final span = oldestSeq > 0 && oldestTime != null ? now.difference(oldestTime).inMilliseconds / 1000.0 : 0.0;
            if (oldestSeq > 0 && sequence > oldestSeq) perCheckpoint = span / (sequence - oldestSeq);
          }
          if (perCheckpoint > 0 && totalTx != null) {
            final baseline = await _totalAtOffset(
              sequence: sequence,
              time: now,
              secondsPerCheckpoint: perCheckpoint,
              offset: const Duration(hours: 24),
              network: network,
            );
            if (baseline != null && totalTx > baseline) {
              txCount24h = totalTx - baseline;
              if (previousDay != null && previousDay > BigInt.zero) {
                txCountChange = (txCount24h - previousDay).toDouble() / previousDay.toDouble() * 100;
              }
            }
          }
        }

        final cachedValidators = _validatorCache[network];
        if (cachedValidators != null && DateTime.now().difference(cachedValidators.at).inMinutes < 5) {
          validators = cachedValidators.count;
        } else {
          try {
            validators = await validatorCount(network: network);
            if (validators > 0) _validatorCache[network] = (at: DateTime.now(), count: validators);
          } catch (_) {
            validators = cachedValidators?.count ?? 0;
          }
        }
      } catch (_) {
        // 解析异常：保留已拿到的部分，其余显示 `—`。
      }
    }

    final sample = await _activeSample(network);

    return NetworkOverview(
      suiPrice: suiPrice,
      suiChange24h: suiChange24h,
      txCount24h: txCount24h,
      txCountChange: txCountChange,
      activeAddresses: sample?.active,
      successRate: sample?.rate,
      sampleSize: sample?.sampled ?? 0,
      totalTx: totalTx,
      tps: tps,
      tpsAverage: tpsAverage,
      avgTxPerBlock: avgTxPerBlock,
      epoch: epoch,
      gasPrice: gasPrice,
      validatorCount: validators,
      updatedAt: DateTime.now(),
    );
  }

  static const _overviewQuery = r'''
    query ExplorerOverview {
      epoch { epochId referenceGasPrice startTimestamp totalCheckpoints }
      checkpoint { sequenceNumber networkTotalTransactions timestamp }
      checkpoints(last: 6) { nodes { sequenceNumber timestamp networkTotalTransactions } }
      epochs(last: 2) { nodes { epochId endTimestamp totalTransactions } }
    }
  ''';

  /// 采样最近 300 笔交易，估算活跃地址数与成功率。
  ///
  /// 节点的单页上限是 50 笔，所以最多翻 6 页；整体 8 秒截止，
  /// 拿不满 300 笔就用已拿到的样本（UI 会写明实际采样笔数）。
  Future<({int active, double rate, int sampled})?> _activeSample(String network) async {
    final cached = _sampleCache[network];
    if (cached != null && DateTime.now().difference(cached.at).inSeconds < 120) {
      return (active: cached.active, rate: cached.rate, sampled: cached.sampled);
    }
    const operation = r'''
      query ActiveSample($before: String) {
        transactions(last: 50, before: $before) {
          nodes { digest sender { address } effects { status } }
          pageInfo { hasPreviousPage startCursor }
        }
      }
    ''';
    final digests = <String>{};
    final senders = <String>{};
    var success = 0;
    String? cursor;
    final deadline = DateTime.now().add(const Duration(seconds: 8));
    for (var page = 0; page < 6; page++) {
      if (DateTime.now().isAfter(deadline)) break;
      try {
        final data = await query(
          operation,
          {'before': cursor},
          network: network,
          timeout: const Duration(seconds: 6),
        );
        final connection = data['transactions'] as Map<String, dynamic>?;
        if (connection == null) break;
        for (final node in (connection['nodes'] as List? ?? []).cast<Map<String, dynamic>>()) {
          final digest = asStringOrNull(node['digest']) ?? '';
          if (digest.isEmpty || !digests.add(digest)) continue;
          final sender = asStringOrNull((node['sender'] as Map?)?['address']);
          if (sender != null && sender.isNotEmpty) senders.add(sender);
          if (asStringOrNull((node['effects'] as Map?)?['status']) == 'SUCCESS') success++;
        }
        final pageInfo = connection['pageInfo'] as Map<String, dynamic>? ?? const {};
        if (pageInfo['hasPreviousPage'] != true) break;
        final next = asStringOrNull(pageInfo['startCursor']);
        if (next == null || next == cursor) break;
        cursor = next;
      } catch (_) {
        break;
      }
    }
    if (digests.isEmpty) {
      return cached == null ? null : (active: cached.active, rate: cached.rate, sampled: cached.sampled);
    }
    final result = (active: senders.length, rate: success / digests.length, sampled: digests.length);
    _sampleCache[network] = (at: DateTime.now(), active: result.active, rate: result.rate, sampled: result.sampled);
    return result;
  }

  /// 定位 [offset] 之前最近的区块，返回其累计交易数。
  ///
  /// CheckpointFilter 不支持按时间过滤，所以先用最近区块的出块速度做线性
  /// 外推，再按真实时间戳迭代 2~3 次收敛（误差通常 < 1 分钟）。
  Future<BigInt?> _totalAtOffset({
    required int sequence,
    required DateTime time,
    required double secondsPerCheckpoint,
    required Duration offset,
    required String network,
  }) async {
    final key = '$network|${offset.inHours}';
    final cached = _baselineCache[key];
    if (cached != null && DateTime.now().difference(cached.at).inMinutes < 10) return cached.total;
    if (sequence <= 0 || secondsPerCheckpoint <= 0) return null;

    const operation = r'''
      query CheckpointAt($seq: UInt53!) {
        checkpoints(last: 1, filter: {beforeCheckpoint: $seq}) {
          nodes { sequenceNumber timestamp networkTotalTransactions }
        }
      }
    ''';
    final target = time.subtract(offset).millisecondsSinceEpoch;
    var guess = sequence - (offset.inSeconds / secondsPerCheckpoint).round();
    Map<String, dynamic>? node;
    try {
      for (var attempt = 0; attempt < 4; attempt++) {
        final anchor = guess < 1 ? 1 : (guess > sequence ? sequence : guess);
        final data = await query(
          operation,
          {'seq': anchor},
          network: network,
          timeout: const Duration(seconds: 8),
        );
        final nodes = (((data['checkpoints'] as Map?)?['nodes']) as List? ?? []);
        if (nodes.isEmpty) break;
        node = (nodes.first as Map).cast<String, dynamic>();
        final stamp = DateTime.tryParse(asStringOrNull(node['timestamp']) ?? '');
        if (stamp == null) break;
        final drift = target - stamp.millisecondsSinceEpoch;
        if (drift.abs() <= 60000) break;
        guess = asInt(node['sequenceNumber']) + (drift / 1000 / secondsPerCheckpoint).round();
      }
    } catch (_) {
      return cached?.total;
    }
    if (node == null) return cached?.total;
    final total = asBigInt(node['networkTotalTransactions']);
    if (total <= BigInt.zero) return cached?.total;
    _baselineCache[key] = (at: DateTime.now(), total: total);
    return total;
  }

  Future<PageResult<CheckpointItem>> checkpoints({
    String? before,
    int count = 10,
    String network = 'mainnet',
  }) async {
    const operation = r'''
      query Checkpoints($count: Int!, $before: String) {
        checkpoints(last: $count, before: $before) {
          nodes {
            sequenceNumber digest timestamp networkTotalTransactions
            # 必须显式写 first —— 不写的话 GraphQL 用默认分页大小 20，
            # 区块浏览器里每个区块就只显示 20 笔交易（实测某区块真实 29 笔）。
            transactions(first: 50) {
              nodes { digest }
              pageInfo { hasNextPage endCursor }
            }
          }
          pageInfo { hasPreviousPage startCursor }
        }
      }
    ''';
    final data = await query(operation, {'count': count, 'before': before}, network: network);
    final connection = data['checkpoints'] as Map<String, dynamic>;
    final items = (connection['nodes'] as List).cast<Map<String, dynamic>>().map((item) {
      final transactions = (item['transactions'] as Map?)?['nodes'] as List? ?? [];
      return CheckpointItem(
        sequence: asInt(item['sequenceNumber']),
        digest: asStringOrNull(item['digest']) ?? '',
        timestamp: asStringOrNull(item['timestamp']),
        transactionCount: transactions.length,
        totalTransactions: asStringOrNull(item['networkTotalTransactions']),
      );
    }).toList(growable: false);
    final page = connection['pageInfo'] as Map<String, dynamic>;
    // 区块按序号倒序（最新在前），避免节点分页返回顺序抖动。
    final ordered = items.toList()..sort((a, b) => b.sequence.compareTo(a.sequence));
    return PageResult(
      items: ordered,
      cursor: page['startCursor'] as String?,
      hasMore: page['hasPreviousPage'] as bool? ?? false,
    );
  }

  Future<PageResult<ActivityItem>> transactions({
    String? address,
    String? before,
    int count = 10,
    String network = 'mainnet',
  }) async {
    const operation = r'''
      query Transactions($count: Int!, $before: String, $filter: TransactionFilter) {
        transactions(last: $count, before: $before, filter: $filter) {
          nodes {
            digest sender { address }
            kind {
              __typename
              ... on ProgrammableTransaction {
                commands(first: 6) {
                  nodes {
                    __typename
                    ... on MoveCallCommand {
                      function { name module { name package { address } } }
                    }
                  }
                }
              }
            }
            effects {
              status timestamp checkpoint { sequenceNumber }
              gasEffects { gasSummary { computationCost storageCost storageRebate } }
              balanceChanges(first: 8) {
                nodes { owner { address } coinType { repr } amount }
              }
            }
          }
          pageInfo { hasPreviousPage startCursor }
        }
      }
    ''';
    final data = await query(operation, {
      'count': count,
      'before': before,
      'filter': address == null ? null : {'affectedAddress': address},
    }, network: network);
    final connection = data['transactions'] as Map<String, dynamic>;
    final items = (connection['nodes'] as List).cast<Map<String, dynamic>>().map((item) {
      final effects = item['effects'] as Map<String, dynamic>?;
      final changes = (((effects?['balanceChanges'] as Map?)?['nodes']) as List? ?? [])
          .cast<Map<String, dynamic>>()
          .map((change) => TxChange(
                owner: asStringOrNull((change['owner'] as Map?)?['address']) ?? '',
                coinType: normalizeCoinType(asStringOrNull((change['coinType'] as Map?)?['repr']) ?? suiCoinType),
                amount: BigInt.tryParse(asStringOrNull(change['amount']) ?? '0') ?? BigInt.zero,
              ))
          .toList(growable: false);
      final kind = item['kind'] as Map<String, dynamic>? ?? const {};
      final commands = (((kind['commands'] as Map?)?['nodes']) as List? ?? []).cast<Map<String, dynamic>>();
      final calls = <MoveCall>[];
      for (final command in commands) {
        final fn = command['function'] as Map<String, dynamic>?;
        if (fn == null) continue;
        final module = fn['module'] as Map<String, dynamic>?;
        calls.add(MoveCall(
          package: asStringOrNull((module?['package'] as Map?)?['address']) ?? '',
          module: asStringOrNull(module?['name']) ?? '',
          function: asStringOrNull(fn['name']) ?? '',
        ));
      }
      return ActivityItem(
        digest: asStringOrNull(item['digest']) ?? '',
        sender: asStringOrNull((item['sender'] as Map?)?['address']),
        status: asStringOrNull(effects?['status']) ?? 'UNKNOWN',
        timestamp: asStringOrNull(effects?['timestamp']),
        checkpoint: asInt((effects?['checkpoint'] as Map?)?['sequenceNumber']),
        changes: changes,
        moveCalls: calls,
        kind: asStringOrNull(kind['__typename']) ?? 'ProgrammableTransaction',
      );
    }).toList(growable: false);
    final page = connection['pageInfo'] as Map<String, dynamic>;
    final ordered = items.toList();
    // 保证时间倒序（节点分页偶发顺序抖动时前端兜底）。
    ordered.sort((a, b) {
      final ta = DateTime.tryParse(a.timestamp ?? '');
      final tb = DateTime.tryParse(b.timestamp ?? '');
      if (ta == null || tb == null) return 0;
      return tb.compareTo(ta);
    });
    return PageResult(
      items: ordered,
      cursor: page['startCursor'] as String?,
      hasMore: page['hasPreviousPage'] as bool? ?? false,
    );
  }

  Future<WalletOverview> walletOverview(String address, {String network = 'mainnet'}) async {
    const operation = r'''
      query WalletOverview($address: SuiAddress!) {
        address(address: $address) {
          balances(first: 25) {
            nodes { coinType { repr } totalBalance }
          }
          objects(first: 25) {
            nodes {
              address version digest
              hasPublicTransfer
              contents { type { repr } json }
            }
          }
        }
      }
    ''';
    final data = await query(operation, {'address': address}, network: network);
    if (data['address'] == null) return const WalletOverview(balances: [], objects: []);
    final value = data['address'] as Map<String, dynamic>;
    final balances = (((value['balances'] as Map?)?['nodes']) as List? ?? [])
        .cast<Map<String, dynamic>>()
        .map((item) => TokenBalance(
              coinType: normalizeCoinType(asStringOrNull((item['coinType'] as Map?)?['repr']) ?? suiCoinType),
              rawBalance: asStringOrNull(item['totalBalance']) ?? '0',
            ))
        .toList();
    // 未知代币的 decimals 必须来自链上，否则余额会被按错误精度放大。
    await _enrichDecimals(balances.map((b) => b.coinType).toSet(), network);
    balances.sort((a, b) {
      if (a.symbol == 'SUI') return -1;
      if (b.symbol == 'SUI') return 1;
      return b.amount.compareTo(a.amount);
    });
    final objects = (((value['objects'] as Map?)?['nodes']) as List? ?? [])
        .cast<Map<String, dynamic>>()
        .map(_objectFromJson)
        // NFT 判定：排除 coin / 系统对象 / 容器类型，且要求可公开转移
        // 或自带 name+image 元数据（参考 Sui Display 标准）。
        .where(isNftObject)
        .toList(growable: false);
    return WalletOverview(balances: balances, objects: objects);
  }

  /// 批量补齐未知代币的链上 decimals（并行查询，失败则保留保守默认值）。
  Future<void> _enrichDecimals(Set<String> coinTypes, String network) async {
    final pending = coinTypes.where((type) {
      if (normalizeCoinType(type) == suiCoinType) return false;
      if (TokenRegistry.metaOf(type)?.decimals != null) return false;
      if (CoinMetadataCache.isVerified(type)) return false;
      return true;
    }).toList();
    if (pending.isEmpty) return;
    await Future.wait(pending.map((type) async {
      try {
        final meta = await coinMetadata(type, network: network);
        final decimals = int.tryParse(meta['decimals'] ?? '');
        if (decimals != null) CoinMetadataCache.put(type, decimals);
      } catch (_) {
        // 元数据不可用时保留保守默认（6 位），不阻塞余额展示。
      }
    }));
  }

  /// 指定 coinType 的全部 coin 对象（转账 merge/split 需要 refs）。
  Future<List<({String id, int version, String digest, String balance})>> coinsOf(
    String address,
    String coinType, {
    String network = 'mainnet',
  }) async {
    final operation = '''
      query Coins(\$address: SuiAddress!, \$t: String!) {
        address(address: \$address) {
          objects(first: 25, filter: {type: \$t}) {
            nodes { address version digest contents { json } }
          }
        }
      }
    ''';
    final data = await query(operation, {
      'address': address,
      // filter.type 要的是**完整类型串**，不是裸类型名。
      // 之前写成 "0x2::coin::Coin<$t>"（把变量塞进字符串字面量里），
      // GraphQL 不会在字符串内插值 —— 变量实际未被使用，
      // 服务端直接报 "Variable $t is not used by operation"，
      // 整个查询失败，代币列表拿不到数据。
      't': '0x2::coin::Coin<$coinType>',
    }, network: network);
    final nodes = ((((data['address'] as Map?)?['objects'] as Map?)?['nodes']) as List? ?? []);
    return nodes.cast<Map<String, dynamic>>().map((node) {
      final balance = ((node['contents'] as Map?)?['json'] as Map?)?['balance'];
      return (
        id: asStringOrNull(node['address']) ?? '',
        version: asInt(node['version']),
        digest: asStringOrNull(node['digest']) ?? '',
        balance: asStringOrNull(balance) ?? '0',
      );
    }).where((c) => c.id.isNotEmpty).toList();
  }

  /// 交易事件（链上留言 NoteSent、Swap 等），用于交易详情展示。
  ///
  /// 两级降级：先尝试带 `contents.json`（可读字段），失败（自定义类型布局无法推算）
  /// 再退到只取类型名——这样至少能看到「这笔交易触发了哪些事件」，
  /// 而不是整页报错。
  Future<List<TxEventItem>> transactionEvents(String digest, {String network = 'mainnet'}) async {
    const withContents = '''
      query(\$digest: String!) {
        transaction(digest: \$digest) {
          effects {
            events(first: 12) { nodes { contents { json } type { repr } sender { address } } }
          }
        }
      }
    ''';
    try {
      final data = await query(withContents, {'digest': digest}, network: network);
      final nodes = ((((data['transaction'] as Map?)?['effects'] as Map?)?['events'] as Map?)?['nodes']) as List? ?? [];
      return nodes.cast<Map<String, dynamic>>().map((node) {
        final json = (node['contents'] as Map?)?['json'];
        return TxEventItem(
          type: asStringOrNull((node['type'] as Map?)?['repr']) ?? '',
          json: json is Map ? json.cast<String, dynamic>() : null,
          sender: asStringOrNull((node['sender'] as Map?)?['address']),
        );
      }).toList();
    } catch (_) {
      // 忽略：下面再试一次「只要类型」的查询。
    }
    const typesOnly = '''
      query(\$digest: String!) {
        transaction(digest: \$digest) {
          effects {
            events(first: 12) { nodes { type { repr } sender { address } } }
          }
        }
      }
    ''';
    try {
      final data = await query(typesOnly, {'digest': digest}, network: network);
      final nodes = ((((data['transaction'] as Map?)?['effects'] as Map?)?['events'] as Map?)?['nodes']) as List? ?? [];
      return nodes.cast<Map<String, dynamic>>().map((node) {
        final repr = asStringOrNull((node['type'] as Map?)?['repr']) ?? '';
        // 连 type 都拿不到（极少数节点不支持）时，至少给出一条占位记录。
        return TxEventItem(type: repr.isEmpty ? 'unknown::event' : repr, sender: asStringOrNull((node['sender'] as Map?)?['address']));
      }).toList();
    } catch (_) {
      return const [];
    }
  }

  /// 某个地址发布过的 Move 包（用于「我的合约」自动发现）。
  Future<List<ContractPackage>> publishedPackages(String address, {String network = 'mainnet'}) async {
    const operation = r'''
      query Published($address: SuiAddress!) {
        transactions(last: 40, filter: { affectedAddress: $address }) {
          nodes {
            effects {
              objectChanges(first: 20) {
                nodes {
                  idCreated
                  outputState {
                    address
                    asMovePackage { address modules(first: 12) { nodes { name } } }
                  }
                }
              }
            }
          }
        }
      }
    ''';
    try {
      final data = await query(operation, {'address': address}, network: network);
      final nodes = ((((data['transactions'] as Map?)?['nodes']) as List?) ?? []).cast<Map<String, dynamic>>();
      final found = <String, ContractPackage>{};
      for (final node in nodes) {
        final changes = ((((node['effects'] as Map?)?['objectChanges'] as Map?)?['nodes']) as List? ?? []).cast<Map<String, dynamic>>();
        for (final change in changes) {
          if (change['idCreated'] != true) continue;
          final output = change['outputState'] as Map<String, dynamic>?;
          final package = output?['asMovePackage'] as Map<String, dynamic>?;
          final id = asStringOrNull(package?['address']);
          if (id == null || id.isEmpty) continue;
          final modules = (((package?['modules'] as Map?)?['nodes']) as List? ?? [])
              .cast<Map<String, dynamic>>()
              .map((m) => asStringOrNull(m['name']) ?? '')
              .where((name) => name.isNotEmpty)
              .toList();
          found[id] = ContractPackage(id: id, modules: modules);
        }
      }
      return found.values.toList();
    } catch (_) {
      return const [];
    }
  }

  /// 读取 Move 包里的模块与入口函数（用于「调用合约」表单）。
  Future<ContractPackage?> movePackage(String id, {String network = 'mainnet'}) async {
    const operation = r'''
      query MovePackage($id: SuiAddress!) {
        object(address: $id) {
          asMovePackage {
            address
            modules(first: 20) {
              nodes {
                name
                functions(first: 30) {
                  nodes {
                    name
                    visibility
                    isEntry
                    parameters { signature }
                  }
                }
              }
            }
          }
        }
      }
    ''';
    final data = await query(operation, {'id': id}, network: network);
    final package = ((data['object'] as Map?)?['asMovePackage']) as Map<String, dynamic>?;
    if (package == null) return null;
    final modules = (((package['modules'] as Map?)?['nodes']) as List? ?? []).cast<Map<String, dynamic>>();
    final names = <String>[];
    final signatures = <String, List<MoveFunctionSignature>>{};
    for (final module in modules) {
      final name = asStringOrNull(module['name']) ?? '';
      names.add(name);
      final functions = (((module['functions'] as Map?)?['nodes']) as List? ?? []).cast<Map<String, dynamic>>();
      for (final fn in functions) {
        // 只保留可被外部调用的函数：public / entry。private 的调了也会 abort。
        final visibility = asStringOrNull(fn['visibility']) ?? '';
        if (visibility != 'PUBLIC' && fn['isEntry'] != true) continue;
        final fnName = asStringOrNull(fn['name']) ?? '';
        if (fnName.isEmpty || fnName.startsWith('init')) continue;
        final params = ((fn['parameters'] as List?) ?? [])
            .map((p) => MoveFunctionSignature.fromSignature((p as Map?)?['signature']))
            .whereType<MoveFunctionSignature>()
            .toList();
        signatures['$name::$fnName'] = params;
      }
    }
    return ContractPackage(id: asStringOrNull(package['address']) ?? id, modules: names, signatures: signatures);
  }

  /// 发布交易产生的 packageId（首次启用链上留言时使用）。
  Future<String?> publishedPackageId(String digest, {String network = 'mainnet'}) async {
    final operation = '''
      query(\$digest: String!) {
        transaction(digest: \$digest) {
          effects {
            objectChanges {
              outputState { address { address } asMovePackage { modules(first: 5) { nodes { name } } } }
            }
          }
        }
      }
    ''';
    final data = await query(operation, {'digest': digest}, network: network);
    final changes = ((((data['transaction'] as Map?)?['effects'] as Map?)?['objectChanges'] as Map?)?['nodes']) as List? ?? [];
    for (final change in changes.cast<Map<String, dynamic>>()) {
      final output = change['outputState'] as Map?;
      if (output == null) continue;
      final modules = ((output['asMovePackage'] as Map?)?['modules'] as Map?)?['nodes'] as List?;
      if (modules != null && modules.isNotEmpty) {
        return asStringOrNull((output['address'] as Map?)?['address']);
      }
    }
    return null;
  }

  /// On-chain CoinMetadata: real decimals / icon for any coin type.
  /// 查询失败时抛出异常而非静默返回空 —— 空结果会让 decimals 回退到 9，
  /// 导致 6 位小数的代币余额显示成 1000 倍，属于资金展示事故。
  Future<Map<String, String?>> coinMetadata(String coinType, {String network = 'mainnet'}) async {
    const operation = r'''
      query CoinMeta($type: String!) {
        coinMetadata(coinType: $type) {
          symbol decimals name iconUrl description
        }
      }
    ''';
    final data = await query(operation, {'type': coinType}, network: network);
    final meta = data['coinMetadata'] as Map<String, dynamic>?;
    if (meta == null) {
      throw const SuiApiException('error.coinTypeNoMetadata');
    }
    return {
      'symbol': asStringOrNull(meta['symbol']),
      'decimals': asStringOrNull(meta['decimals']),
      'name': asStringOrNull(meta['name']),
      'iconUrl': asStringOrNull(meta['iconUrl']),
    };
  }

  /// 交易详情。
  ///
  /// 关键修复：旧实现把 `events { contents { json } }` 塞进主查询里，
  /// 一旦交易里含有节点无法推算布局的自定义事件（典型如 Cetus 的
  /// `pool::SwapEvent`），整个 GraphQL 查询会直接报
  /// 「Error calculating layout …」，页面就只剩「未找到相关数据」。
  /// 现在事件查询被拆成独立、可失败的步骤：拿不到事件照样能看交易。
  Future<TransactionDetail?> transactionDetail(String digest, {String network = 'mainnet'}) async {
    const operation = r'''
      query TransactionDetail($digest: String!) {
        transaction(digest: $digest) {
          digest
          sender { address }
          gasInput { gasPrice gasBudget gasSponsor { address } }
          kind {
            __typename
            ... on ProgrammableTransaction {
              # ── PTB 输入 ──
              #
              # 对应 OKX 浏览器的「输入」分区：交易消耗掉了哪些东西。
              #
              # `TransactionInput` 是联合类型，六种实现各取自己关心的字段：
              # Pure(bytes) / MoveValue(type) / OwnedOrImmutable(object) /
              # SharedInput(address, mutable) / Receiving(object) /
              # BalanceWithdraw(type)。
              inputs(first: 30) {
                nodes {
                  __typename
                  ... on Pure { bytes }
                  ... on MoveValue { type { repr } }
                  ... on OwnedOrImmutable { object { address } }
                  ... on SharedInput { address initialSharedVersion mutable }
                  ... on Receiving { object { address } }
                  ... on BalanceWithdraw { type { repr } }
                }
              }
              commands(first: 40) {
                nodes {
                  __typename
                  ... on MoveCallCommand {
                    function { name module { name package { address } } }
                  }
                  ... on SplitCoinsCommand {
                    # amounts 的元素类型是 TransactionArgument 联合类型，
                    # **必须**带 selection 才能取。
                    amounts {
                      __typename
                      ... on Input { ix }
                      ... on TxResult { cmd ix }
                      ... on GasCoin { _ }
                    }
                  }
                  ... on TransferObjectsCommand {
                    # TransactionArgument 的成员是 GasCoin / Input / TxResult
                    # —— 没有 "Result" 这个类型（写了会直接 GRAPHQL_VALIDATION_FAILED）。
                    # Input 的下标字段名是 ix，不是 index。
                    inputs {
                      __typename
                      ... on Input { ix }
                      ... on TxResult { cmd ix }
                      ... on GasCoin { _ }
                    }
                  }
                  ... on PublishCommand {
                    modules
                  }
                  ... on UpgradeCommand {
                    modules
                  }
                }
              }
            }
          }
          effects {
            status timestamp
            checkpoint { sequenceNumber }
            epoch { epochId }
            gasEffects { gasSummary { computationCost storageCost storageRebate nonRefundableStorageFee } }
            balanceChanges(first: 30) {
              nodes { owner { address } coinType { repr } amount }
            }
            objectChanges(first: 30) {
              nodes {
                address idCreated idDeleted
                outputState {
                  address
                  asMovePackage { address modules(first: 12) { nodes { name } } }
                  asMoveObject { contents { type { repr } json } }
                }
              }
            }
          }
        }
      }
    ''';
    final data = await query(operation, {'digest': digest}, network: network);
    final tx = data['transaction'] as Map<String, dynamic>?;
    if (tx == null) return null;
    final effects = tx['effects'] as Map<String, dynamic>? ?? const {};
    final gasSummary = ((effects['gasEffects'] as Map?)?['gasSummary'] as Map?) ?? const {};
    final gasInput = tx['gasInput'] as Map<String, dynamic>? ?? const {};
    final computation = asBigInt(gasSummary['computationCost']);
    final storage = asBigInt(gasSummary['storageCost']);
    final rebate = asBigInt(gasSummary['storageRebate']);

    final changes = (((effects['balanceChanges'] as Map?)?['nodes']) as List? ?? [])
        .cast<Map<String, dynamic>>()
        .map((change) => TxChange(
              owner: asStringOrNull((change['owner'] as Map?)?['address']) ?? '',
              coinType: normalizeCoinType(asStringOrNull((change['coinType'] as Map?)?['repr']) ?? suiCoinType),
              amount: BigInt.tryParse(asStringOrNull(change['amount']) ?? '0') ?? BigInt.zero,
            ))
        .toList();

    final objectChanges = <ObjectChangeItem>[];
    for (final node in (((effects['objectChanges'] as Map?)?['nodes']) as List? ?? []).cast<Map<String, dynamic>>()) {
      final output = node['outputState'] as Map<String, dynamic>?;
      final package = output?['asMovePackage'] as Map<String, dynamic>?;
      final moveObject = output?['asMoveObject'] as Map<String, dynamic>?;
      final contents = moveObject?['contents'] as Map<String, dynamic>?;
      final json = contents?['json'];
      final modules = (((package?['modules'] as Map?)?['nodes']) as List? ?? [])
          .cast<Map<String, dynamic>>()
          .map((m) => asStringOrNull(m['name']) ?? '')
          .where((name) => name.isNotEmpty)
          .toList();
      objectChanges.add(ObjectChangeItem(
        address: asStringOrNull(node['address']) ?? asStringOrNull(output?['address']) ?? '',
        type: asStringOrNull((contents?['type'] as Map?)?['repr']),
        created: node['idCreated'] == true,
        deleted: node['idDeleted'] == true,
        isPackage: package != null,
        modules: modules,
        name: json is Map ? asStringOrNull(json['name']) : null,
      ));
    }

    final kind = tx['kind'] as Map<String, dynamic>? ?? const {};

    // ── PTB 输入 ──
    //
    // 对应 OKX 浏览器的「输入」分区。
    // 六种输入类型各取各的字段，解析不出来的不硬塞（宁可少一行也不要错一行）。
    final inputs = <TxInput>[];
    for (final node in ((((kind['inputs'] as Map?)?['nodes']) as List?) ?? const [])
        .cast<Map<String, dynamic>>()) {
      final type = asStringOrNull(node['__typename']) ?? '';
      if (type.isEmpty) continue;
      switch (type) {
        case 'Pure':
          final bytes = asStringOrNull(node['bytes']) ?? '';
          inputs.add(TxInput(
            type: type,
            typeName: 'bytes',
            detail: _pureByteLabel(bytes),
          ));
        case 'MoveValue':
          final repr = asStringOrNull(((node['type'] as Map?)?['repr'])) ?? '';
          inputs.add(TxInput(type: type, typeName: repr));
        case 'OwnedOrImmutable':
          final address = asStringOrNull(((node['object'] as Map?)?['address'])) ?? '';
          inputs.add(TxInput(type: type, address: address));
        case 'SharedInput':
          final address = asStringOrNull(node['address']) ?? '';
          inputs.add(TxInput(
            type: type,
            address: address,
            mutable: node['mutable'] == true,
            initialSharedVersion: asInt(node['initialSharedVersion']),
          ));
        case 'Receiving':
          final address = asStringOrNull(((node['object'] as Map?)?['address'])) ?? '';
          inputs.add(TxInput(type: type, address: address));
        case 'BalanceWithdraw':
          final repr = asStringOrNull(((node['type'] as Map?)?['repr'])) ?? '';
          inputs.add(TxInput(type: type, typeName: repr));
        default:
          // 未知类型也保留下来（至少知道有这么个输入）。
          inputs.add(TxInput(type: type));
      }
    }

    final calls = <MoveCall>[];
    // PTB 指令序列：保留链上的**原始顺序**与全部类型。
    // MoveCall 之外的 SplitCoins / TransferObjects / Publish 等同样是
    // 这笔交易做了什么的关键证据，只显示 MoveCall 会让人看不懂资金怎么分的。
    final commands = <TxCommand>[];
    for (final command in (((kind['commands'] as Map?)?['nodes']) as List? ?? []).cast<Map<String, dynamic>>()) {
      final type = asStringOrNull(command['__typename']) ?? '';
      final fn = command['function'] as Map<String, dynamic>?;
      if (fn != null) {
        final module = fn['module'] as Map<String, dynamic>?;
        calls.add(MoveCall(
          package: asStringOrNull((module?['package'] as Map?)?['address']) ?? '',
          module: asStringOrNull(module?['name']) ?? '',
          function: asStringOrNull(fn['name']) ?? '',
        ));
        commands.add(TxCommand(
          type: type,
          label: 'MoveCall',
          package: asStringOrNull((module?['package'] as Map?)?['address']) ?? '',
          module: asStringOrNull(module?['name']) ?? '',
          function: asStringOrNull(fn['name']) ?? '',
          detail: '${asStringOrNull(module?['name']) ?? ''}::${asStringOrNull(fn['name']) ?? ''}',
        ));
        continue;
      }
      switch (type) {
        case 'SplitCoinsCommand':
          final amounts = (command['amounts'] as List?) ?? const [];
          // amounts 的元素是 TransactionArgument（Input / TxResult / GasCoin），
          // 金额值本身在 transactionJson 里；这里只给出份数。
          commands.add(TxCommand(
            type: type,
            label: 'SplitCoins',
            detail: '${amounts.length} 份',
          ));
        case 'TransferObjectsCommand':
          final inputs = (command['inputs'] as List?) ?? const [];
          commands.add(TxCommand(
            type: type,
            label: 'TransferObjects',
            detail: '${inputs.length} 个对象',
          ));
        case 'PublishCommand':
          // modules 是 Base64 字符串，不是 List —— 用字节数而不是 length。
          final modules = command['modules'];
          final size = modules is String ? modules.length : 0;
          commands.add(TxCommand(
            type: type,
            label: 'Publish',
            detail: size > 0 ? '${(size / 1024).ceil()} KB 模块字节码' : '模块字节码',
          ));
        case 'UpgradeCommand':
          final modules = command['modules'];
          final size = modules is String ? modules.length : 0;
          commands.add(TxCommand(
            type: type,
            label: 'Upgrade',
            detail: size > 0 ? '${(size / 1024).ceil()} KB 模块字节码' : '模块字节码',
          ));
        default:
          if (type.isNotEmpty) {
            commands.add(TxCommand(type: type, label: type.replaceAll('Command', '')));
          }
      }
    }

    // ── 接收方 ──
    //
    // balanceChanges 里 **净增为正** 的地址就是收到钱的一方。
    // 排除发送方本人（转账场景下发送方通常净减）。
    final senderAddress = asStringOrNull((tx['sender'] as Map?)?['address']);
    final recipients = <String>[];
    for (final change in changes) {
      if (change.amount <= BigInt.zero) continue;
      if (change.owner.isEmpty) continue;
      if (senderAddress != null && change.owner.toLowerCase() == senderAddress.toLowerCase()) {
        continue;
      }
      if (!recipients.contains(change.owner)) recipients.add(change.owner);
    }

    return TransactionDetail(
      digest: asStringOrNull(tx['digest']) ?? digest,
      sender: senderAddress,
      status: asStringOrNull(effects['status']) ?? 'UNKNOWN',
      timestamp: asStringOrNull(effects['timestamp']),
      checkpoint: asInt((effects['checkpoint'] as Map?)?['sequenceNumber']),
      epoch: asInt((effects['epoch'] as Map?)?['epochId']),
      gasUsed: computation + storage - rebate,
      gasBudget: asBigInt(gasInput['gasBudget']),
      gasPrice: asInt(gasInput['gasPrice']),
      computation: computation,
      storage: storage,
      rebate: rebate,
      changes: changes,
      objectChanges: objectChanges,
      moveCalls: calls,
      commands: commands,
      inputs: inputs,
      kind: asStringOrNull(kind['__typename']) ?? 'ProgrammableTransaction',
      gasSponsor: asStringOrNull((gasInput['gasSponsor'] as Map?)?['address']),
      recipients: recipients,
      recipientsResolved: true,
    );
  }

  /// 兼容旧调用点。
  Future<Map<String, dynamic>?> transaction(String digest, {String network = 'mainnet'}) async {
    final detail = await transactionDetail(digest, network: network);
    if (detail == null) return null;
    return {
      'digest': detail.digest,
      'sender': {'address': detail.sender},
      'effects': {
        'status': detail.status,
        'timestamp': detail.timestamp,
        'checkpoint': {'sequenceNumber': detail.checkpoint},
        'epoch': {'epochId': detail.epoch},
      },
    };
  }

  Future<ChainObject?> object(String id, {String network = 'mainnet'}) async {
    const operation = r'''
      query ObjectDetail($id: SuiAddress!) {
        object(address: $id) {
          address version digest
          owner {
            __typename
            ... on AddressOwner { address { address } }
            ... on Shared { initialSharedVersion }
          }
          # schema 变更：contents / hasPublicTransfer 已移入 MoveObject，
          # Query.object 返回 Object 包装类型，需经 asMoveObject 取。
          asMoveObject {
            hasPublicTransfer
            contents { type { repr } json }
          }
          previousTransaction { digest }
        }
      }
    ''';
    final data = await query(operation, {'id': id}, network: network);
    final value = data['object'] as Map<String, dynamic>?;
    if (value == null) return null;
    final owner = value['owner'] as Map<String, dynamic>?;
    final ownerText = asStringOrNull((owner?['address'] as Map?)?['address']) ??
        (owner?['initialSharedVersion'] != null
            ? AppLocalizations.tOf(
                'error.sharedObjectVersion',
                {'version': '${owner!['initialSharedVersion']}'},
              )
            : asStringOrNull(owner?['__typename']));
    return _objectFromJson(value, owner: ownerText);
  }


  /// 查 shared 对象的版本号。
  ///
  /// 构造 PTB 时引用 shared 对象必须带上「它被共享时的版本」，
  /// 否则节点会以 `ObjectSharedIDVersionMismatch` 拒收。
  Future<int?> objectVersion(String address, {String network = 'mainnet'}) async {
    const operation = r'''
      query ObjectVersion($address: SuiAddress!) {
        object(address: $address) { version }
      }
    ''';
    try {
      final data = await query(operation, {'address': address}, network: network);
      final obj = data['object'] as Map<String, dynamic>?;
      return obj == null ? null : asInt(obj['version']);
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> checkpoint(int sequence, {String network = 'mainnet'}) async {
    const operation = r'''
      query CheckpointDetail($sequence: UInt53!) {
        checkpoint(sequenceNumber: $sequence) {
          sequenceNumber digest timestamp networkTotalTransactions
          epoch { epochId }
          # 同样必须显式 first —— 默认只给 20 笔。
          transactions(first: 50) {
            nodes { digest sender { address } effects { status timestamp } }
            pageInfo { hasNextPage endCursor }
          }
        }
      }
    ''';
    final data = await query(operation, {'sequence': sequence}, network: network);
    return data['checkpoint'] as Map<String, dynamic>?;
  }

  ChainObject _objectFromJson(Map<String, dynamic> item, {String? owner}) {
    // 兼容两种 schema 形状：
    // - address.objects 节点（MoveObject）：contents / hasPublicTransfer 直接可用；
    // - Query.object 节点（Object 包装）：藏在 asMoveObject 下。
    final moveObject = item['asMoveObject'] as Map<String, dynamic>?;
    final contents = (item['contents'] ?? moveObject?['contents']) as Map<String, dynamic>?;
    final json = contents?['json'];
    final hasPublicTransfer = item['hasPublicTransfer'] is bool
        ? item['hasPublicTransfer'] as bool
        : (moveObject?['hasPublicTransfer'] as bool?);
    // owner 可能是 {__typename, ...} 的对象，也可能是裸地址字符串。
    final ownerNode = item['owner'];
    String? ownerType;
    if (ownerNode is Map) {
      ownerType = asStringOrNull(ownerNode['__typename']);
    }
    return ChainObject(
      id: asStringOrNull(item['address']) ?? '',
      version: asInt(item['version']),
      digest: asStringOrNull(item['digest']) ?? '',
      type: asStringOrNull((contents?['type'] as Map?)?['repr']),
      contents: json is Map ? json.cast<String, dynamic>() : null,
      owner: owner,
      ownerType: ownerType,
      hasPublicTransfer: hasPublicTransfer,
    );
  }

  /// 判断一个链上对象是否应作为 NFT 展示：
  /// 1) 排除 Coin、系统对象、Display、Kiosk 容器、动态字段等非 NFT 类型；
  /// 2) 可公开转移（hasPublicTransfer）或自带 name + image 元数据才算 NFT。
  static bool isNftObject(ChainObject object) {
    final type = object.type ?? '';
    const excludedPrefixes = [
      '0x1::',
      '0x2::coin::Coin',
      '0x2::sui::SUI',
      '0x2::balance::',
      '0x2::display::',
      '0x2::kiosk::',
      '0x2::transfer_policy::',
      '0x2::package::',
      '0x2::dynamic_field::',
      '0x2::dynamic_object_field::',
      '0x2::object_bag::',
      '0x2::bag::',
      '0x2::vec_map::',
      '0x2::table::',
      '0x2::linked_table::',
      '0x3::',
      '0x5::',
      '0x7::',
      '0x8::',
      '0x9::',
      '0xa::',
      '0xb::',
      '0xc::',
      '0xd::',
    ];
    if (excludedPrefixes.any(type.startsWith)) return false;
    if (type.isEmpty) return false;
    final contents = object.contents ?? const {};
    final fields = contents['fields'] is Map ? contents['fields'] as Map : const {};
    final hasName = (contents['name'] ?? fields['name']) is String;
    final hasImage = (contents['image_url'] ?? fields['image_url'] ?? contents['image'] ?? fields['image']) is String;
    final hasMetadata = hasName && hasImage;
    return object.hasPublicTransfer == true || hasMetadata;
  }

  Future<int> ping(String url) async {
    final stopwatch = Stopwatch()..start();
    await query('{ checkpoint { sequenceNumber } }', const {}, endpoint: url, timeout: const Duration(milliseconds: 3500));
    stopwatch.stop();
    return stopwatch.elapsedMilliseconds;
  }

  /// Measures all built-in + custom nodes and persists the fastest.
  Future<List<SuiNode>> autoSelectFastest(String network) async {
    final nodes = [...builtInNodes(network), ...await customNodes()];
    final results = await Future.wait(nodes.map((node) async {
      try {
        final latency = await ping(node.url);
        return node.copyWith(latency: latency, healthy: true);
      } catch (_) {
        return node.copyWith(latency: 0, healthy: false);
      }
    }));
    final healthy = results.where((n) => n.healthy == true).toList()
      ..sort((a, b) => (a.latency ?? 99999).compareTo(b.latency ?? 99999));
    if (healthy.isNotEmpty) {
      final preferences = await SharedPreferences.getInstance();
      await preferences.setString('selected_node_$network', healthy.first.id);
    }
    return results;
  }

  Future<List<SuiNode>> customNodes() async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getStringList('custom_sui_nodes') ?? [];
    return raw.map((item) {
      final json = jsonDecode(item) as Map<String, dynamic>;
      return SuiNode(
        id: json['id'] as String,
        name: json['name'] as String,
        url: json['url'] as String,
      );
    }).toList();
  }

  Future<void> addCustomNode(String name, String url) async {
    final uri = Uri.tryParse(url);
    if (name.trim().isEmpty || uri == null || uri.scheme != 'https') {
      throw const SuiApiException('error.invalidGraphQLUrl');
    }
    await ping(url);
    final nodes = await customNodes();
    nodes.add(SuiNode(id: DateTime.now().microsecondsSinceEpoch.toString(), name: name.trim(), url: url));
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList(
      'custom_sui_nodes',
      nodes.map((node) => jsonEncode({'id': node.id, 'name': node.name, 'url': node.url})).toList(),
    );
  }

  Future<void> removeCustomNode(String id) async {
    final nodes = await customNodes();
    nodes.removeWhere((node) => node.id == id);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList(
      'custom_sui_nodes',
      nodes.map((node) => jsonEncode({'id': node.id, 'name': node.name, 'url': node.url})).toList(),
    );
  }

  // ===========================================================================
  // 区块浏览器：区块详情 / 验证者 / 链上实时指标
  //
  // 本节所有 GraphQL 字段名均来自对生产节点
  // `https://graphql.mainnet.sui.io/graphql` 的 introspection 实测
  // （`__type(name: "Checkpoint" | "Epoch" | "ValidatorSet" | "Validator")`），
  // 关键结论：
  //
  // 1. 父块摘要字段真名是 `previousCheckpointDigest`
  //    （不是 previousBlockDigest / priorDigest / previousDigest）。
  // 2. `Validator` 类型只有 atRisk / contents / reportRecords 三个字段，
  //    **没有** name / address / stakingAmount。
  //    验证者的名字、地址、质押量只能从 `ValidatorSet.contents.json` 的
  //    `active_validators[]` 里读（每项含 metadata.name、metadata.sui_address、
  //    staking_pool.sui_balance、voting_power、commission_rate、gas_price）。
  // 3. 签名信息在 `validatorSignatures { signature signersMap }`，
  //    `signersMap` 是位图，第 i 位对应 `active_validators[i]` 是否签了本块。
  // 4. Sui GraphQL schema 里**不存在** proposer 字段
  //    （对全部类型全部字段名检索 "propos" / "authorit" 零命中），
  //    JSON-RPC 已被官方废弃，gRPC 的 CheckpointSummary proto 同样没有。
  //    → 详见 checkpointProposer 的说明。
  // ===========================================================================

  /// 区块详情（含区块头 / epoch / 交易 / 签名者）。
  ///
  /// 一次请求拿全部：区块头字段、epoch 时间线所需字段、
  /// 聚合签名与签名者位图、区块内交易（最多 50 笔，与节点单页上限一致）。
  ///
  /// 验证者名单（名字 / 质押量）单独查，见 [checkpointValidators]：
  /// `epoch.validatorSet.contents` 约 280 KB，放进同一个请求会让详情页首屏很慢，
  /// 而且很多节点对大 JSON 字段限流。
  Future<CheckpointDetail> checkpointDetail(int sequence, {String network = 'mainnet'}) async {
    const operation = r'''
      query CheckpointDetailFull($sequence: UInt53!) {
        checkpoint(sequenceNumber: $sequence) {
          sequenceNumber
          digest
          previousCheckpointDigest
          contentDigest
          artifactsDigest
          timestamp
          networkTotalTransactions
          contentBcs
          summaryBcs
          rollingGasSummary {
            computationCost
            storageCost
            storageRebate
            nonRefundableStorageFee
          }
          validatorSignatures {
            signature
            signersMap
          }
          epoch {
            epochId
            startTimestamp
            endTimestamp
            referenceGasPrice
            totalCheckpoints
            totalTransactions
          }
          transactions(first: 50) {
            nodes {
              digest
              sender { address }
              effects { status timestamp }
            }
            pageInfo { hasNextPage endCursor }
          }
        }
      }
    ''';
    final data = await query(operation, {'sequence': sequence}, network: network);
    final checkpoint = data['checkpoint'] as Map<String, dynamic>?;
    if (checkpoint == null) {
      throw const SuiApiException('error.checkpointNotFound');
    }

    final epoch = (checkpoint['epoch'] as Map?)?.cast<String, dynamic>() ?? const {};
    final signatures = (checkpoint['validatorSignatures'] as Map?)?.cast<String, dynamic>() ?? const {};
    final gas = (checkpoint['rollingGasSummary'] as Map?)?.cast<String, dynamic>() ?? const {};
    final connection = (checkpoint['transactions'] as Map?)?.cast<String, dynamic>() ?? const {};
    final nodes = (connection['nodes'] as List?) ?? const [];
    final pageInfo = (connection['pageInfo'] as Map?)?.cast<String, dynamic>() ?? const {};

    // contentBcs / summaryBcs 是 Base64，解码后的字节数就是区块大小。
    int decodedLength(Object? value) {
      if (value is! String || value.isEmpty) return 0;
      try {
        return base64.decode(value).length;
      } catch (_) {
        return 0;
      }
    }

    final transactions = nodes.map((node) {
      final item = (node as Map).cast<String, dynamic>();
      final effects = (item['effects'] as Map?)?.cast<String, dynamic>();
      return CheckpointTransaction(
        digest: asStringOrNull(item['digest']) ?? '',
        sender: asStringOrNull((item['sender'] as Map?)?['address']),
        status: asStringOrNull(effects?['status']) ?? 'UNKNOWN',
        timestamp: asStringOrNull(effects?['timestamp']),
      );
    }).toList(growable: false);

    final signers = ((signatures['signersMap'] as List?) ?? const [])
        .map((value) => asInt(value))
        .where((index) => index >= 0)
        .toList(growable: false);

    return CheckpointDetail(
      sequence: asInt(checkpoint['sequenceNumber']),
      digest: asStringOrNull(checkpoint['digest']) ?? '',
      previousDigest: asStringOrNull(checkpoint['previousCheckpointDigest']),
      contentDigest: asStringOrNull(checkpoint['contentDigest']),
      artifactsDigest: asStringOrNull(checkpoint['artifactsDigest']),
      timestamp: asStringOrNull(checkpoint['timestamp']),
      networkTotalTransactions: checkpoint['networkTotalTransactions'] == null
          ? null
          : asInt(checkpoint['networkTotalTransactions']),
      epoch: asInt(epoch['epochId']),
      epochStart: asStringOrNull(epoch['startTimestamp']),
      epochEnd: asStringOrNull(epoch['endTimestamp']),
      referenceGasPrice: asBigInt(epoch['referenceGasPrice']),
      epochTotalCheckpoints: asInt(epoch['totalCheckpoints']),
      epochTotalTransactions: asBigInt(epoch['totalTransactions']),
      sizeBytes: decodedLength(checkpoint['contentBcs']),
      summaryBytes: decodedLength(checkpoint['summaryBcs']),
      aggregatedSignature: asStringOrNull(signatures['signature']),
      signers: signers,
      transactions: transactions,
      hasMoreTransactions: pageInfo['hasNextPage'] == true,
      gasComputation: asBigInt(gas['computationCost']),
      gasStorage: asBigInt(gas['storageCost']),
      gasStorageRebate: asBigInt(gas['storageRebate']),
      gasNonRefundable: asBigInt(gas['nonRefundableStorageFee']),
    );
  }

  /// 区块所在 epoch 的验证者名单。
  ///
  /// 走 `checkpoint.epoch.validatorSet.activeValidators` 分页而不是
  /// `validatorSet.contents`：
  /// - contents 一次性返回全部（约 280 KB），移动端首屏慢且易被节点限流；
  /// - activeValidators 每页 50 个，可分页、可增量、可降级；
  /// - 实测两者的 `active_validators` 顺序完全一致（按 sui_address 逐项比对），
  ///   所以 signersMap 的下标在两个来源上都能对上。
  ///
  /// 返回的 [CheckpointValidator.signed] 表示该验证者是否签了本区块。
  Future<List<CheckpointValidator>> checkpointValidators(
    int sequence, {
    String network = 'mainnet',
    List<int> signers = const [],
  }) async {
    const operation = r'''
      query CheckpointValidators($sequence: UInt53!, $cursor: String) {
        checkpoint(sequenceNumber: $sequence) {
          epoch {
            epochId
            validatorSet {
              activeValidators(first: 50, after: $cursor) {
                nodes {
                  atRisk
                  contents { json }
                }
                pageInfo { hasNextPage endCursor }
              }
            }
          }
        }
      }
    ''';
    final signed = signers.toSet();
    final validators = <CheckpointValidator>[];
    String? cursor;
    // 节点单页上限 50；验证者数量级在 100~150，翻 6 页足够覆盖。
    for (var page = 0; page < 6; page++) {
      final data = await query(operation, {'sequence': sequence, 'cursor': cursor}, network: network);
      final connection = (((data['checkpoint'] as Map?)?['epoch'] as Map?)?['validatorSet'] as Map?)?['activeValidators'] as Map?;
      if (connection == null) break;
      final nodes = (connection['nodes'] as List?) ?? const [];
      for (final node in nodes) {
        final item = (node as Map).cast<String, dynamic>();
        final json = (item['contents'] as Map?)?['json'];
        if (json is! Map) continue;
        final index = validators.length;
        validators.add(CheckpointValidator.fromMoveJson(
          json.cast<String, dynamic>(),
          signed: signed.contains(index),
        ));
      }
      final pageInfo = (connection['pageInfo'] as Map?)?.cast<String, dynamic>() ?? const {};
      if (pageInfo['hasNextPage'] != true) break;
      cursor = asStringOrNull(pageInfo['endCursor']);
      if (cursor == null) break;
    }
    return validators;
  }

  /// 区块所在 epoch 的总质押量与验证者总数。
  ///
  /// 从 `validatorSet.contents.json` 的 `total_stake` 直接读；
  /// 实测它与 `sum(active_validators[].staking_pool.sui_balance)` 精确相等。
  Future<({int total, BigInt staked})> checkpointValidatorTotals(
    int sequence, {
    String network = 'mainnet',
  }) async {
    const operation = r'''
      query CheckpointValidatorTotals($sequence: UInt53!) {
        checkpoint(sequenceNumber: $sequence) {
          epoch {
            epochId
            validatorSet {
              contents { json }
            }
          }
        }
      }
    ''';
    try {
      final data = await query(operation, {'sequence': sequence}, network: network);
      final json = ((((data['checkpoint'] as Map?)?['epoch'] as Map?)?['validatorSet'] as Map?)?['contents'] as Map?)?['json'];
      if (json is! Map) return (total: 0, staked: BigInt.zero);
      final map = json.cast<String, dynamic>();
      final active = (map['active_validators'] as List?) ?? const [];
      return (
        total: active.length,
        staked: asBigInt(map['total_stake']),
      );
    } catch (_) {
      // 拿不到总质押量不该让详情页整页失败：调用方按 0 降级。
      return (total: 0, staked: BigInt.zero);
    }
  }

  /// 区块列表用的轻量指标（区块大小 + 签名者数）。
  ///
  /// 用 GraphQL 别名把多个区块合并进一次请求：
  /// `a0: checkpoint(sequenceNumber: X) { contentBcs validatorSignatures { signersMap } }`。
  /// 单独逐个查会给节点打 N 次请求，列表页每 12 秒刷新一次，不能这么干。
  Future<Map<int, CheckpointMetrics>> checkpointMetrics(
    List<int> sequences, {
    String network = 'mainnet',
  }) async {
    final result = <int, CheckpointMetrics>{};
    final unique = sequences.where((value) => value > 0).toSet().toList()..sort();
    if (unique.isEmpty) return result;
    // 单次请求的别名数量有限制，一次最多 10 个（列表页也只展示十几个）。
    for (var offset = 0; offset < unique.length; offset += 10) {
      final chunk = unique.skip(offset).take(10).toList();
      final aliases = <String>[];
      final buffer = StringBuffer('query CheckpointMetrics {\n');
      for (var i = 0; i < chunk.length; i++) {
        aliases.add('c$i');
        buffer.writeln('  c$i: checkpoint(sequenceNumber: ${chunk[i]}) {');
        buffer.writeln('    sequenceNumber contentBcs');
        buffer.writeln('    validatorSignatures { signersMap }');
        buffer.writeln('  }');
      }
      buffer.writeln('}');
      try {
        final data = await query(buffer.toString(), const {}, network: network);
        for (var i = 0; i < chunk.length; i++) {
          final node = data['c$i'] as Map<String, dynamic>?;
          if (node == null) continue;
          int size = 0;
          final bcs = node['contentBcs'];
          if (bcs is String && bcs.isNotEmpty) {
            try {
              size = base64.decode(bcs).length;
            } catch (_) {
              size = 0;
            }
          }
          final signers = ((node['validatorSignatures'] as Map?)?['signersMap'] as List?) ?? const [];
          result[chunk[i]] = CheckpointMetrics(sizeBytes: size, signerCount: signers.length);
        }
      } catch (_) {
        // 指标是锦上添花：拿不到就留空，列表其余信息照常显示。
      }
    }
    return result;
  }

  /// 首页链上实时指标（链高度 / 出块速度 / TPS / Epoch 进度 / 验证者数）。
  ///
  /// 与 [networkOverview] 分开：
  /// - overview 是「网络概览」，取值稳定、缓存 5 分钟；
  /// - 这里是「实时仪表」，每个轮询周期都要刷新，语义完全不同。
  Future<ChainMetrics> chainMetrics({
    String network = 'mainnet',
    int sampleCount = 10,
  }) async {
    const operation = r'''
      query ChainMetrics {
        epoch {
          epochId
          startTimestamp
          endTimestamp
          totalCheckpoints
          totalTransactions
        }
        checkpoint {
          sequenceNumber
          timestamp
          networkTotalTransactions
        }
        checkpoints(last: 10) {
          nodes {
            sequenceNumber
            timestamp
            networkTotalTransactions
          }
        }
        epochs(last: 2) {
          nodes {
            epochId
            startTimestamp
            endTimestamp
          }
        }
      }
    ''';
    final data = await query(operation, const {}, network: network);
    final epoch = (data['epoch'] as Map?)?.cast<String, dynamic>() ?? const {};
    final checkpoint = (data['checkpoint'] as Map?)?.cast<String, dynamic>() ?? const {};
    final nodes = (((data['checkpoints'] as Map?)?['nodes']) as List?) ?? const [];
    final epochs = (((data['epochs'] as Map?)?['nodes']) as List?) ?? const [];

    final height = asInt(checkpoint['sequenceNumber']);

    // 出块速度：最近 N 个区块的「时间跨度 / 序号跨度」。
    // 用区间平均比取两个相邻区块更稳（单块抖动不该让指标乱跳）。
    //
    // 注意：`checkpoints(last: N)` 返回的是**升序**（最旧在前，实测确认），
    // 这里按序号显式排序后取首尾，不依赖上游顺序 —— 节点换版本就可能翻转。
    double? secondsPerBlock;
    double? tps;
    if (nodes.length > 1) {
      final parsed = nodes.map((node) {
        final item = (node as Map).cast<String, dynamic>();
        return (
          sequence: asInt(item['sequenceNumber']),
          time: DateTime.tryParse(asStringOrNull(item['timestamp']) ?? ''),
          total: asBigInt(item['networkTotalTransactions']),
        );
      }).where((item) => item.time != null).toList()
        ..sort((a, b) => a.sequence.compareTo(b.sequence));
      if (parsed.length > 1) {
        final oldest = parsed.first;
        final newest = parsed.last;
        final span = newest.time!.difference(oldest.time!).inMilliseconds / 1000.0;
        final seqSpan = newest.sequence - oldest.sequence;
        if (span > 0 && seqSpan > 0) secondsPerBlock = span / seqSpan;
        // 实时 TPS：区间内累计交易数的增量 / 时间跨度。
        final delta = newest.total - oldest.total;
        if (span > 0 && delta > BigInt.zero) tps = delta.toDouble() / span;
      }
    }

    // 当前 epoch 的 endTimestamp 为 null，用上一个 epoch 的实际时长推算。
    int? epochDurationMs;
    final epochId = asInt(epoch['epochId']);
    for (final node in epochs) {
      final item = (node as Map).cast<String, dynamic>();
      if (asInt(item['epochId']) != epochId - 1) continue;
      final start = DateTime.tryParse(asStringOrNull(item['startTimestamp']) ?? '');
      final end = DateTime.tryParse(asStringOrNull(item['endTimestamp']) ?? '');
      if (start == null || end == null) continue;
      final span = end.difference(start).inMilliseconds;
      if (span > 0) epochDurationMs = span;
    }
    // 连上一个 epoch 都拿不到时，按 Sui 主网 24 小时估。
    epochDurationMs ??= const Duration(hours: 24).inMilliseconds;

    // 验证者数：与 overview 一样走独立分页查询，失败静默为 0。
    final validators = await validatorCount(network: network).catchError((_) => 0);

    return ChainMetrics(
      height: height,
      secondsPerBlock: secondsPerBlock,
      tps: tps,
      epoch: epochId,
      epochStart: asStringOrNull(epoch['startTimestamp']),
      epochEnd: asStringOrNull(epoch['endTimestamp']),
      epochDurationMs: epochDurationMs,
      epochTotalCheckpoints: asInt(epoch['totalCheckpoints']),
      totalTransactions: asBigInt(checkpoint['networkTotalTransactions']),
      validatorCount: validators,
      updatedAt: DateTime.now(),
    );
  }

  /// 区块提议者（proposer）。
  ///
  /// **Sui GraphQL schema 里不存在 proposer 字段**：
  /// 对全部类型全部字段名检索 `propos` / `authorit` 零命中；
  /// JSON-RPC 已被官方废弃（`Method not found ... has been deprecated`）；
  /// gRPC 的 `CheckpointSummary` proto 也没有该字段。
  ///
  /// 绕过方案：用「本区块签名者中票权（voting_power）最高者」作为提议者代理值。
  /// 这不是链上原生字段，是从 [CheckpointDetail.validators] 里挑出来的推算值，
  /// UI 上必须标明是推算值，不能冒充链上真值。
  static CheckpointValidator? checkpointProposer(CheckpointDetail detail) {
    if (detail.validators.isEmpty) return null;
    final signed = detail.validators.where((item) => item.signed).toList();
    final pool = signed.isEmpty ? detail.validators : signed;
    CheckpointValidator? best;
    for (final validator in pool) {
      if (best == null || validator.votingPower > best.votingPower) best = validator;
    }
    return best;
  }
}

/// Pure 输入的字节数标签。
///
/// ⚠️ Sui GraphQL 的 `Pure.bytes` 是 **Base64** 标量：
/// 「BCS 序列化后再 base64 编码」（见官方 schema `type Pure { bytes: Base64 }`）。
///
/// 所以 `bytes.length` 是**base64 字符数**，不是字节数 ——
/// 直接拿它当「B」显示会虚高 33%（8 字节显示成 12 B）。
/// 这里先 base64 解码拿真实字节数，解不出来才退回字符数。
String _pureByteLabel(String bytes) {
  if (bytes.isEmpty) return '';
  try {
    final decoded = base64Decode(bytes);
    return '${decoded.length} B';
  } on FormatException {
    // 不是合法 base64（老节点可能给 hex），退回字符数。
    return '${bytes.length} B';
  }
}
