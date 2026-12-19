import 'package:flutter/material.dart';

import '../core/currency.dart';
import '../core/models.dart';
import '../core/price_history.dart';
import '../core/price_service.dart';
import '../core/sui_api.dart';
import '../core/cetus_pools.dart';
import '../core/coin_inspect.dart';
import '../core/profile_cache.dart';
import '../core/token_meta_service.dart';
import '../core/token_profile.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/activity_tile.dart';
import '../widgets/common.dart';
import '../widgets/token_info_cards.dart';
import '../widgets/price_chart.dart';
import 'dapp_screen.dart';
import 'detail_screen.dart';
import 'receive_screen.dart';
import 'send_screen.dart';
import 'swap_screen.dart';

/// 资产详情：价格、持仓、走势、最近交易。
///
/// 之前这里只有一串余额和精度，连「1 枚多少钱」都没有——
/// 用户最关心的数字必须放在第一屏。
class AssetDetailScreen extends StatefulWidget {
  const AssetDetailScreen({
    super.key,
    required this.controller,
    required this.token,
    this.quote,
    this.inspectionOverride,
  });
  final WalletController controller;
  final TokenBalance token;
  final PriceQuote? quote;

  /// 预览 / 测试注入链上体检结果，避免截图脚本依赖真实网络。
  @visibleForTesting
  final CoinInspection? inspectionOverride;

  @override
  State<AssetDetailScreen> createState() => _AssetDetailScreenState();
}

class _AssetDetailScreenState extends State<AssetDetailScreen> {
  List<ActivityItem> activities = [];
  bool loading = true;
  String? error;
  PriceQuote? quote;

  /// 链上 metadata（简介 / 官网 / 精度）。拿不到就少一块，不阻塞其余内容。
  TokenChainMeta? chainMeta;

  /// 链上体检：供应状态、冻结能力、全局暂停。这些是 CoinMetadata 里
  /// 真实存在、但上一版完全没展示的硬字段。
  CoinInspection? inspection;

  /// Cetus 上这个币的**全部** SUI 交易对池子（按活跃流动性降序）。
  ///
  /// 只要「最大的那个」会误导：同个币常有多档费率的池子，只报最大的那个，
  /// 用户会以为「这币就 5k 深度」。
  List<CetusPoolInfo> livePools = const [];

  CetusPoolInfo? get livePool => livePools.isEmpty ? null : livePools.first;

  /// 资料（简介 / 体检 / 池子）是否还在拉。首屏必须有这个状态，
  /// 否则卡片先以「空」的形态出现，用户以为「这币没有简介」。
  bool profileLoading = true;

  /// 首屏数据是不是从磁盘缓存垫上来的（用来把「陈旧」标出来）。
  bool profileFromCache = false;

  @override
  void initState() {
    super.initState();
    quote = widget.quote;
    inspection = widget.inspectionOverride;
    load();
    _refreshQuote();
    _restoreCachedProfile();
    _loadProfile();
    Money.revision.addListener(_onMoneyChanged);
  }

  void _onMoneyChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    Money.revision.removeListener(_onMoneyChanged);
    super.dispose();
  }

  Future<void> _refreshQuote() async {
    try {
      // ⚠️ 必须把当前币带进 `extra`。
      //
      // `fetchAll()` 默认只覆盖注册表里的币；用户从空投收到、或自己
      // 手动添加的长尾币不在注册表里，不传 extra 就永远是「暂无报价」——
      // 用户 2026-11-07 截图里那两个 COIN 的「1 COIN = 暂无报价」
      // 有一部分就是这个原因。
      final quotes = await PriceService.fetchAll(
        extra: [(widget.token.coinType, widget.token.symbol)],
      );
      if (!mounted) return;
      setState(() => quote = quotes[widget.token.coinType] ?? quote);
    } catch (_) {}
  }

  /// 先把上次成功的结果画出来（进程被杀过也能秒开），再去链上刷新。
  Future<void> _restoreCachedProfile() async {
    final snapshot = await ProfileCache.read(widget.token.coinType);
    if (!mounted || snapshot == null || !snapshot.hasAnything) return;
    setState(() {
      chainMeta ??= snapshot.meta;
      inspection ??= snapshot.inspection;
      if (livePools.isEmpty && snapshot.pools.isNotEmpty) livePools = snapshot.pools;
      profileFromCache = true;
    });
  }

  /// 把这次拿到的数据写回磁盘。三份各自成功就各自更新，不要求全齐。
  Future<void> _persistProfile() async {
    final snapshot = ProfileSnapshot(
      meta: chainMeta,
      inspection: inspection,
      pools: livePools,
      savedAt: DateTime.now(),
    );
    if (!snapshot.hasAnything) return;
    await ProfileCache.write(widget.token.coinType, snapshot);
  }

  /// 三份资料并发拉：串行的话首屏要等三次往返，慢一倍。
  /// 每个失败只影响自己那一张卡，不互相牵连。
  Future<void> _loadProfile({bool force = false}) async {
    if (mounted) setState(() => profileLoading = true);
    try {
      await Future.wait([
        _loadChainMeta(),
        _loadInspect(force: force),
      ]);
      // 池子必须等 precision 到位再算：精度差一位就是 1000 倍误差，
      // 而兜底值对未注册的长尾币不一定是 6 位。
      await _loadPool(force: force);
      await _persistProfile();
    } finally {
      if (mounted) {
        setState(() {
          profileLoading = false;
          profileFromCache = false;
        });
      }
    }
  }

  /// 简介来自链上 `coinMetadata.description`；官网只认「项目方自己写在简介里的
  /// 链接」或「已核验代币的白名单」，不猜。
  Future<void> _loadChainMeta() async {
    try {
      final meta = await TokenIconService.fetchChainMeta(
        widget.token.coinType,
        network: widget.controller.network,
      );
      if (mounted) setState(() => chainMeta = meta);
    } catch (_) {}
  }

  Future<void> _loadInspect({bool force = false}) async {
    // 先吃缓存，让首帧就有资料，不用等网络回来整块空白。
    final cached = CoinInspect.cached(widget.token.coinType);
    if (cached != null && inspection == null) {
      setState(() => inspection = cached);
    }
    try {
      final data = await CoinInspect.fetch(
        widget.token.coinType,
        network: widget.controller.network,
        forceRefresh: force,
      );
      if (mounted && data != null) setState(() => inspection = data);
    } catch (_) {}
  }

  Future<void> _loadPool({bool force = false}) async {
    try {
      final pools = await CetusPools.allFor(
        widget.token.coinType,
        network: widget.controller.network,
        // 精度差一位就是 10 倍误差，链上读到的值优先于本地兜底。
        decimals: inspection?.decimals,
        forceRefresh: force,
      );
      if (mounted && pools.isNotEmpty) setState(() => livePools = pools);
    } catch (_) {}
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final page = await SuiApi.instance.transactions(
        address: widget.controller.address,
        network: widget.controller.network,
        count: 20,
      );
      if (!mounted) return;
      setState(() {
        // 只保留与该代币有关的交易，避免「SUI 详情页里全是 USDC 转账」。
        activities = page.items.where((item) {
          return item.changes.any((change) => change.coinType == widget.token.coinType);
        }).toList();
        loading = false;
      });
    } catch (exception) {
      if (mounted) {
        setState(() {
          error = exception.toString();
          loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final usd = quote?.usd ?? 0;
    final change = quote?.change24h ?? 0;
    final hasPrice = usd > 0;
    // 没有报价时统一按 0 折算：宁可显示 0，也不显示 $NaN。
    final holdUsd = hasPrice ? usd * widget.token.amount : 0.0;
    final changeUsd = hasPrice ? holdUsd * change / 100 : 0.0;
    final meta = widget.token.meta;
    var profileOfToken = TokenProfiles.of(
      widget.token.coinType,
      meta: chainMeta,
      verified: TokenRegistry.metaOf(widget.token.coinType)?.verified == true,
    );
    // 链上实时池子优先：快照只覆盖 5 个 meme 池，长尾币会连「有多深」都没有。
    final pool = livePool;
    if (pool != null) {
      // 流动性用**合计**：主池之外还有别的池子时，只报主池会低估这个币的深度，
      // 风险卡据此说「太薄」就更冤了。费率与池子地址仍取主池（下单走它）。
      final total = livePools.where((p) => !p.isEmpty).fold<double>(0, (sum, p) => sum + p.reserveSui);
      profileOfToken = profileOfToken.mergeLivePool(
        liquiditySui: total <= 0 ? pool.reserveSui : total,
        feeBps: pool.feeBps,
        poolId: pool.poolId,
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            TokenAvatar(symbol: widget.token.symbol, iconUrl: meta?.iconUrl, coinType: widget.token.coinType, size: 24),
            const SizedBox(width: 8),
            Text(widget.token.symbol),
            if (meta?.verified == true) ...[
              const SizedBox(width: 4),
              Icon(Icons.verified_rounded, size: 14, color: tone.accent),
            ],
          ],
        ),
        actions: [
          IconButton(
            tooltip: context.tr('asset.copyCoinType'),
            onPressed: () => copyToClipboard(
              context,
              widget.token.coinType,
              message: context.tr('asset.coinTypeCopied'),
            ),
            icon: const Icon(Icons.copy_rounded, size: 18),
          ),
        ],
      ),
      body: AppBackground(
        child: SafeArea(
          top: false,
          child: RefreshIndicator(
            onRefresh: () async {
              await Future.wait([load(), _refreshQuote(), _loadProfile(force: true)]);
            },
            color: tone.accent,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
              padding: const EdgeInsets.fromLTRB(AppSpace.page, 4, AppSpace.page, 36),
              children: [
                // 余额区
                Container(
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
                  decoration: BoxDecoration(
                    gradient: tone.heroGradient,
                    borderRadius: BorderRadius.circular(AppRadius.xl),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.tr('asset.holding'),
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 11.5, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 6),
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(widget.token.formatted, style: context.money(32, color: Colors.white)),
                            const SizedBox(width: 6),
                            Padding(
                              padding: const EdgeInsets.only(bottom: 4),
                              child: Text(
                                widget.token.symbol,
                                style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 14, fontWeight: FontWeight.w700),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        hasPrice ? '≈ ${Money.format(holdUsd)}' : context.tr('common.noQuote'),
                        style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 14),
                      Container(height: 1, color: Colors.white.withValues(alpha: 0.08)),
                      const SizedBox(height: 12),
                      // 单价是核心信息：明确写成「1 SUI = $0.897」。
                      Row(
                        children: [
                          Text(
                            '1 ${widget.token.symbol}',
                            style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12),
                          ),
                          const SizedBox(width: 6),
                          // 系统字号放大到 1.3x 时，「1 SUI = ¥xx.xx」加涨跌胶囊
                          // 会挤爆一行，这里允许价格先缩，不换行也不截断。
                          Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                hasPrice ? '= ${Money.price(usd)}' : '= ${context.tr('common.noQuote')}',
                                style: TextStyle(
                                  color: hasPrice ? Colors.white : Colors.white.withValues(alpha: 0.55),
                                  fontSize: 15,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (hasPrice)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: (change >= 0 ? AppColors.up : AppColors.down).withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(5),
                              ),
                              child: Text(
                                '${change >= 0 ? '▲' : '▼'} ${change.abs().toStringAsFixed(2)}%',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  color: change >= 0 ? AppColors.up : AppColors.down,
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          _action(icon: Icons.north_east_rounded, label: context.tr('wallet.send'), onTap: _send),
                          const SizedBox(width: 8),
                          _action(icon: Icons.south_west_rounded, label: context.tr('wallet.receive'), onTap: _receive),
                          const SizedBox(width: 8),
                          _action(icon: Icons.swap_horiz_rounded, label: context.tr('asset.swap'), onTap: _swap),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                // 链上根本不存在的地址：必须就地告诉用户，并给一键清理。
                // 否则它会永远挂在资产列表里，显示 0 余额、暂无报价、暂无 K 线，
                // 用户只会觉得「钱包坏了」。
                if (TokenRegistry.isKnownInvalid(widget.token.coinType)) ...[
                  _invalidTokenCard(tone),
                  const SizedBox(height: 16),
                ],
                _chartCard(),
                const SizedBox(height: 20),
                // 资料是从链上现查的（元数据 + CoinMetadata + 池子），
                // 首屏必然有一段空窗。不给状态的话用户看到的是「这币没简介」，
                // 而不是「正在读」。所以先给一条进度条，卡片再长出来。
                if (profileLoading) ...[
                  _ProfileLoadingCard(fromCache: profileFromCache),
                  const SizedBox(height: 20),
                ],
                // 还在读链上简介时不要先摆一张「暂无简介」的卡：
                // 那不是「这个币没有资料」，是「还没读到」。上面已经有加载卡了。
                if (!(profileLoading && chainMeta == null)) _aboutCard(tone),
                if (inspection != null)
                  TokenChainCard(
                    inspection: inspection!,
                    symbol: widget.token.symbol,
                    holdingAmount: widget.token.amount,
                  ),
                TokenMarketCard(
                  profile: profileOfToken,
                  pools: livePools,
                  loading: profileLoading,
                ),
                TokenRiskCard(
                  verified: TokenRegistry.metaOf(widget.token.coinType)?.verified == true,
                  inspection: inspection,
                  reserveSui: livePools.isEmpty
                    ? TokenProfiles.marketOf(widget.token.coinType)?.reserveSui
                    : livePools.where((p) => !p.isEmpty).fold<double>(0, (sum, p) => sum + p.reserveSui),
                ),
                SectionTitle(context.tr('asset.info')),
                const SizedBox(height: 10),
                GlassCard(
                  radius: AppRadius.md,
                  child: Column(
                    children: [
                      DetailRow(
                        label: context.tr('asset.holdingValue'),
                        value: hasPrice ? Money.format(holdUsd) : context.tr('common.noQuote'),
                        valueColor: hasPrice ? null : tone.textFaint,
                      ),
                      const Divider(height: 14),
                      // 变化额 = 持仓 × 24h 涨跌幅，比只给百分比更直观。
                      DetailRow(
                        label: context.tr('asset.change24hAmount'),
                        value: !hasPrice
                            ? context.tr('common.noQuote')
                            : (changeUsd == 0
                                ? Money.format(0)
                                : '${changeUsd > 0 ? '+' : '-'}${Money.format(changeUsd.abs())}'),
                        valueColor: !hasPrice
                            ? tone.textFaint
                            : (changeUsd > 0 ? AppColors.up : (changeUsd < 0 ? AppColors.down : tone.textSoft)),
                      ),
                      const Divider(height: 14),
                      DetailRow(label: context.tr('common.precision'), value: '${coinDecimals(widget.token.coinType)}'),
                      const Divider(height: 14),
                      CopyableText(value: widget.token.coinType, label: 'Coin Type'),
                      const Divider(height: 14),
                      // 安全评级。
                      //
                      // 用户诉求：「个个代币的安全性，应该有很多 api 对代币的安全性的
                      // 那些评估是吧」。Sui 链上其实没有现成的第三方评级 API
                      // （GoPlus Sui 端点 404 / Honeypot.is 400 / GoPlus EVM 只吃 EVM 地址），
                      // 所以这里展示钱包本地推导的评级，并如实说明推导依据。
                      DetailRow(
                        label: context.tr('token.risk.title'),
                        value: TokenSecurity.of(widget.token.coinType).label,
                        valueColor: switch (TokenSecurity.of(widget.token.coinType).level) {
                          TokenRiskLevel.low => tone.success,
                          TokenRiskLevel.medium => tone.warning,
                          TokenRiskLevel.high => tone.danger,
                        },
                      ),
                      const Divider(height: 14),
                      DetailRow(
                        label: context.tr('common.riskFlag'),
                        value: widget.token.risk == 0
                            ? context.tr('common.verified')
                            : (widget.token.risk == 2 ? context.tr('common.highRisk') : context.tr('common.unverified')),
                          valueColor: widget.token.risk == 0 ? context.tone.success : (widget.token.risk == 2 ? context.tone.danger : context.tone.warning)),
                      if (meta?.coingeckoId != null) ...[
                        const Divider(height: 14),
                        DetailRow(label: context.tr('common.priceSource'), value: quote?.source ?? 'CoinGecko'),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                // 隐藏 / 显示此代币。
                //
                // 用户反馈：「那我怎么隐藏代币，长按隐藏吗？没有反应啊」——
                // 首页长按能拿到操作表，这里再给一个显式入口，
                // 免得用户必须先知道「长按」这件事。
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _toggleTokenHidden,
                    icon: Icon(
                      widget.controller.isTokenHidden(widget.token.coinType)
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined,
                      size: 16,
                      color: tone.danger,
                    ),
                    label: Text(
                      widget.controller.isTokenHidden(widget.token.coinType)
                          ? context.tr('token.show')
                          : context.tr('token.hideThis'),
                      style: TextStyle(
                        color: tone.danger,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                SectionTitle(
                  context.tr('asset.recentTx'),
                  subtitle: context.trArgs('asset.recentTxHint', {'symbol': widget.token.symbol}),
                ),
                const SizedBox(height: 10),
                if (loading)
                  const _ActivitySkeleton()
                else if (error != null)
                  GlassCard(
                    radius: AppRadius.md,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            context.tr('common.txLoadFailed'),
                            style: TextStyle(fontSize: 12, color: tone.textSoft),
                          ),
                        ),
                        TextButton(onPressed: load, child: Text(context.tr('common.retry'))),
                      ],
                    ),
                  )
                else if (activities.isEmpty)
                  GlassCard(
                    radius: AppRadius.md,
                    child: Text(
                      context.trArgs('asset.noRelatedTx', {'symbol': widget.token.symbol}),
                      style: TextStyle(fontSize: 12, color: tone.textFaint),
                    ),
                  )
                else
                  for (final item in activities)
                    ActivityTile(
                      item: item,
                      selfAddress: widget.controller.address,
                      controller: widget.controller,
                      showMethod: true,
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => DetailScreen(controller: widget.controller, kind: DetailKind.transaction, value: item.digest)),
                      ),
                    ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _action({required IconData icon, required String label, required VoidCallback onTap}) => Expanded(
        child: Pressable(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: Container(
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppRadius.sm),
              border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 15, color: Colors.white),
                  const SizedBox(width: 5),
                  Text(label, style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ),
        ),
      );

  Future<void> _send() async {
    final sent = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => SendScreen(
          controller: widget.controller,
          balances: [widget.token],
          initialCoinType: widget.token.coinType,
        ),
      ),
    );
    if (sent == true) load();
  }

  void _receive() {
    final address = widget.controller.address;
    if (address == null) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => ReceiveScreen(address: address, network: widget.controller.network)));
  }

  /// 去兑换：把本币作为「从」，SUI 作为「到」，并钉住这里展示的那个池子。
  ///
  /// 为什么不是跳过去让用户自己选：他看到的价格、深度、费率都来自这个池子，
  /// 换到另一个费率档的池子成交，价差会像「滑点很大」——其实不是滑点，
  /// 是换了个市场。
  void _swap() {
    final isSui = widget.token.coinType == suiCoinType;
    // 钉的必须是**下单会走**的那个池子（活跃流动性最大），不是列表第一行
    // （那是按储备排的，两者可能不是同一只）。
    CetusPoolInfo? exec;
    for (final pool in livePools) {
      if (pool.isEmpty) continue;
      if (exec == null || pool.liquidity > exec.liquidity) exec = pool;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SwapScreen(
          controller: widget.controller,
          initialFromType: widget.token.coinType,
          initialToType: isSui ? defaultSwapTarget : suiCoinType,
          preferredPoolId: exec?.poolId,
        ),
      ),
    );
  }

  /// 隐藏 / 显示此代币，并给一条「撤销」的退路。
  ///
  /// 隐藏会立刻改变总资产与 K 线口径（首页 `_currentBalances` / `_totalUsd`
  /// 都会跳过隐藏代币），所以必须让用户能一键反悔。
  Future<void> _toggleTokenHidden() async {
    final wasHidden = widget.controller.isTokenHidden(widget.token.coinType);
    final symbol = widget.token.symbol;
    await widget.controller.setTokenHidden(widget.token.coinType, !wasHidden);
    if (!mounted) return;

    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          context
              .tr(wasHidden ? 'token.shownToast' : 'token.hiddenToast')
              .replaceAll('{symbol}', symbol),
        ),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(
          label: context.tr('common.undo'),
          onPressed: () =>
              widget.controller.setTokenHidden(widget.token.coinType, wasHidden),
        ),
      ),
    );

    // 隐藏后回到资产列表：代币已经不在列表里了，
    // 停在详情页会让人以为「隐藏没生效」。
    if (!wasHidden) Navigator.pop(context);
  }


  /// 「关于」：项目定位 + 简介 + 官网 / X / 文档。
  ///
  /// 资料分三层来源（链上 / DEX 快照 / 钱包内置），每一块都在组件里
  /// 明确标注，不让用户以为内置简介是链上原话。
  Widget _aboutCard(Tone tone) {
    final verified = TokenRegistry.metaOf(widget.token.coinType)?.verified == true;
    final profile = TokenProfiles.of(widget.token.coinType, meta: chainMeta, verified: verified);
    return TokenAboutCard(
      coinType: widget.token.coinType,
      symbol: widget.token.symbol,
      profile: profile,
      displayName: inspection?.name ?? chainMeta?.name,
      iconUrl: widget.token.meta?.iconUrl ?? inspection?.iconUrl,
      onOpenUrl: (url) => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => DappWebView(controller: widget.controller, initialUrl: url),
        ),
      ),
    );
  }

  /// 图表卡 + 链上实时价。
  ///
  /// `poolId` 只有在查到 Cetus 池子 + 代币精度之后才给：精度差一位，
  /// 换算出来的价格就差 10 倍，宁可先不显示实时点，也不能显示错的。
  Widget _chartCard() => PriceChartCard(
        symbol: widget.token.symbol,
        coingeckoId: widget.token.meta?.coingeckoId,
        initialRange: ChartRange.d1,
        height: 170,
        poolId: livePool?.poolId,
        coinDecimals: inspection?.decimals,
      );

  /// 无效合约地址的说明卡：讲清「为什么全是空的」，并给一个出口。
  Widget _invalidTokenCard(Tone tone) => Container(
        padding: const EdgeInsets.fromLTRB(14, 13, 14, 10),
        decoration: BoxDecoration(
          color: tone.danger.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: tone.danger.withValues(alpha: 0.32)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.report_gmailerrorred_rounded,
                    size: 16, color: tone.danger),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    context.tr('asset.invalid.title'),
                    style: AppType.cardTitle.copyWith(color: tone.danger),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              context.tr('asset.invalid.body'),
              style: AppType.micro.copyWith(color: tone.textSoft, height: 1.5),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _removeInvalidToken,
                icon: Icon(Icons.delete_outline_rounded,
                    size: 15, color: tone.danger),
                label: Text(context.tr('asset.invalid.remove')),
                style: TextButton.styleFrom(
                  foregroundColor: tone.danger,
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                ),
              ),
            ),
          ],
        ),
      );

  /// 从本地列表移除这个地址，然后退回上一页。
  Future<void> _removeInvalidToken() async {
    await widget.controller.removeCustomToken(widget.token.coinType);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      SnackBar(content: Text(context.tr('asset.invalid.removed'))),
    );
    Navigator.pop(context);
  }
}

/// 最近交易的加载骨架。
///
/// 之前只有一个居中的转圈，页面会「塌」一下再撑开；骨架屏先占好位，
/// 列表出来时不会跳动，用户也能看出这里在加载交易而不是页面坏了。
class _ActivitySkeleton extends StatefulWidget {
  const _ActivitySkeleton();

  @override
  State<_ActivitySkeleton> createState() => _ActivitySkeletonState();
}

class _ActivitySkeletonState extends State<_ActivitySkeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final opacity = 0.30 + 0.34 * _controller.value;
        return Column(
          children: List.generate(3, (index) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: tone.surface,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  border: Border.all(color: tone.line),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: tone.surfaceAlt.withValues(alpha: opacity),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          FractionallySizedBox(
                            widthFactor: 0.55,
                            child: Container(
                              height: 10,
                              decoration: BoxDecoration(
                                color: tone.surfaceAlt.withValues(alpha: opacity),
                                borderRadius: BorderRadius.circular(5),
                              ),
                            ),
                          ),
                          const SizedBox(height: 7),
                          FractionallySizedBox(
                            widthFactor: 0.34,
                            child: Container(
                              height: 8,
                              decoration: BoxDecoration(
                                color: tone.surfaceAlt.withValues(alpha: opacity * 0.8),
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      width: 54,
                      height: 11,
                      decoration: BoxDecoration(
                        color: tone.surfaceAlt.withValues(alpha: opacity),
                        borderRadius: BorderRadius.circular(5),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        );
      },
    );
  }
}

/// 资料加载中的占位卡。
///
/// 三个来源（`CoinMetadata` / 元数据 / Cetus 池子）都要现查，首屏必然空窗。
/// 只给骨架不给进度会像「卡住了」，只给进度不给骨架又像「这页没内容」，
/// 所以两者都给，并在文案里说清楚在读什么。
class _ProfileLoadingCard extends StatelessWidget {
  const _ProfileLoadingCard({this.fromCache = false});

  /// 是不是已经有缓存数据垫在下面了 —— 有的话这次只是「刷新」。
  final bool fromCache;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return GlassCard(
      radius: AppRadius.md,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2, color: tone.accent),
              ),
              const SizedBox(width: 8),
              // 320dp + 系统字号 1.3x 下这行会顶出右边界（实测 93px），必须可折行。
              Flexible(
                child: Text(
                  context.tr(fromCache ? 'asset.profileRefreshing' : 'asset.profileLoading'),
                  style: TextStyle(fontSize: 12, height: 1.35, fontWeight: FontWeight.w700, color: tone.textSoft),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              minHeight: 3,
              backgroundColor: tone.surfaceAlt,
              color: tone.accent,
            ),
          ),
          const SizedBox(height: 14),
          for (var i = 0; i < 3; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 9),
              child: Container(
                height: 9,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: tone.surfaceAlt,
                  borderRadius: BorderRadius.circular(5),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
