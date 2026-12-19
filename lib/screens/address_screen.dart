import 'package:flutter/material.dart';

import '../core/currency.dart';
import '../core/models.dart';
import '../core/price_service.dart';
import '../core/sui_api.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/activity_tile.dart';
import '../widgets/liquid_tabs.dart';
import '../theme/page_transitions.dart';
import '../widgets/common.dart';
import 'dapp_screen.dart';
import 'detail_screen.dart';
import 'receive_screen.dart';
import 'token_detail_screen.dart';

/// 地址详情页：任何地址（自己的、交易对手的、浏览器里点进来的）都能看到
/// 资产 / NFT / 交易，并可直接复制地址、展示二维码或在浏览器里查看。
class AddressScreen extends StatefulWidget {
  const AddressScreen({super.key, required this.controller, required this.address});
  final WalletController controller;
  final String address;

  @override
  State<AddressScreen> createState() => _AddressScreenState();
}

class _AddressScreenState extends State<AddressScreen> {
  WalletOverview? overview;
  Map<String, PriceQuote> prices = {};
  List<ActivityItem> transactions = [];
  bool loading = true;
  String? error;
  int tab = 0;

  /// NFT 展示模式：0 = 全部（原网格），1 = 按合集分组。
  int nftMode = 0;

  /// 已折叠的合集名（默认全部展开）。
  final Set<String> collapsedCollections = {};

  /// 交易筛选：面板是否展开。
  bool filterOpen = false;

  /// 时间筛选：0 = 24 小时，1 = 7 天，2 = 30 天，3 = 全部。
  int timeFilter = 3;
  final TextEditingController minAmountCtrl = TextEditingController();
  final TextEditingController maxAmountCtrl = TextEditingController();

  bool get isSelf => widget.address.toLowerCase() == widget.controller.address?.toLowerCase();

  @override
  void initState() {
    super.initState();
    // 输入即筛选：金额框变化时重算列表。
    minAmountCtrl.addListener(_onAmountChanged);
    maxAmountCtrl.addListener(_onAmountChanged);
    load();
  }

  @override
  void dispose() {
    minAmountCtrl.removeListener(_onAmountChanged);
    maxAmountCtrl.removeListener(_onAmountChanged);
    minAmountCtrl.dispose();
    maxAmountCtrl.dispose();
    super.dispose();
  }

  void _onAmountChanged() {
    if (mounted) setState(() {});
  }

  Future<void> load() async {
    // 已有数据时不清空页面：刷新失败只显示一条提示，不把用户看的内容抹掉。
    setState(() {
      if (overview == null) loading = true;
      error = null;
    });
    try {
      final results = await Future.wait([
        SuiApi.instance.walletOverview(widget.address, network: widget.controller.network),
        SuiApi.instance.transactions(address: widget.address, count: 20, network: widget.controller.network),
      ]);
      if (!mounted) return;
      setState(() {
        overview = results[0] as WalletOverview;
        transactions = (results[1] as PageResult<ActivityItem>).items;
        loading = false;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = exception.toString();
      });
    }
    try {
      final quotes = await PriceService.fetchAll();
      if (mounted) setState(() => prices = quotes);
    } catch (_) {
      // 行情失败只影响单价/折合，不影响资产列表本身。
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(isSelf ? context.tr('address.myAddress') : context.tr('address.title')),
        actions: [
          IconButton(
            tooltip: context.tr('common.refresh'),
            onPressed: loading ? null : load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: AppBackground(
        child: SafeArea(
          top: false,
          child: loading && overview == null
              ? const LoadingView()
              : error != null && overview == null
                  ? MessageView(
                      icon: Icons.search_off_rounded,
                      title: context.tr('address.loadFailed'),
                      message: error!,
                      actionLabel: context.tr('common.retry'),
                      onAction: load,
                    )
                  : ListView(
                      physics: const BouncingScrollPhysics(),
                      padding: const EdgeInsets.fromLTRB(AppSpace.page, 4, AppSpace.page, 40),
                      children: [
                        _identity(),
                        if (error != null) ...[
                          const SizedBox(height: 12),
                          _inlineError(),
                        ],
                        const SizedBox(height: 20),
                        _tabs(),
                        const SizedBox(height: 14),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 280),
                          switchInCurve: AppMotionCurves.flow,
                          // 旧内容必须**很快**消失。早先给到 0.6，90ms 那一帧新旧两套列表
        // 大面积叠在一起，文字互相压 —— 读起来不是「切换」，是画面花掉了。
        // 0.2 意味着 170ms 的退场里前 34ms 就淡完，肉眼只看到新内容在动。
        switchOutCurve: const Interval(0.78, 1, curve: Curves.easeOut),
                          layoutBuilder: (current, previous) => Stack(
                            alignment: Alignment.topCenter,
                            children: [...previous, ?current],
                          ),
                          transitionBuilder: (child, anim) => FadeTransition(
                            opacity: anim,
                            child: SlideTransition(
                              position: Tween<Offset>(begin: const Offset(0, 0.03), end: Offset.zero).animate(anim),
                              child: child,
                            ),
                          ),
                          child: KeyedSubtree(
                            key: ValueKey(tab),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: tab == 0
                                  ? _assets()
                                  : tab == 1
                                      ? _objects()
                                      : _txs(),
                            ),
                          ),
                        ),
                      ],
                    ),
        ),
      ),
    );
  }

  // ------------------------------------------------------------------ 头部

  Widget _identity() {
    final total = _totalUsd;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        gradient: context.tone.heroGradient,
        borderRadius: BorderRadius.circular(AppRadius.xl),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                ),
                child: Icon(isSelf ? Icons.person_rounded : Icons.alternate_email_rounded, color: Colors.white, size: 19),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isSelf ? context.tr('address.currentWallet') : context.tr('address.onChain'),
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 11.5, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      shortAddress(widget.address, head: 8, tail: 6),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontFamily: 'monospace', fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Text(
            context.tr('address.totalValue'),
            style: TextStyle(color: Colors.white.withValues(alpha: 0.45), fontSize: 11, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 5),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(total > 0 ? Money.format(total) : '—', style: context.money(30, color: Colors.white)),
          ),
          const SizedBox(height: 6),
          Text(
            context.trArgs('address.counts', {
              'tokens': '${overview?.balances.length ?? 0}',
              'objects': '${overview?.objects.length ?? 0}',
            }),
            style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 11.5),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              _heroAction(
                icon: Icons.copy_rounded,
                label: context.tr('common.copy'),
                tooltip: context.tr('address.copyAddress'),
                onTap: () => copyToClipboard(
                  context,
                  widget.address,
                  message: context.tr('address.addressCopied'),
                ),
              ),
              const SizedBox(width: 8),
              _heroAction(
                icon: Icons.qr_code_rounded,
                label: isSelf ? context.tr('wallet.receive') : context.tr('common.qrCode'),
                tooltip: isSelf
                    ? context.tr('address.receiveQr')
                    : context.tr('address.addressQr'),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => ReceiveScreen(address: widget.address, network: widget.controller.network)),
                ),
              ),
              const SizedBox(width: 8),
              _heroAction(
                icon: Icons.open_in_new_rounded,
                label: context.tr('common.browser'),
                tooltip: context.tr('address.openInBrowser'),
                onTap: _openInBrowser,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _heroAction({required IconData icon, required String label, required String tooltip, required VoidCallback onTap}) {
    return Expanded(
      child: Tooltip(
        message: tooltip,
        child: Pressable(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          child: Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.07),
              borderRadius: BorderRadius.circular(AppRadius.sm),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 15, color: Colors.white.withValues(alpha: 0.85)),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.88), fontSize: 11, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openInBrowser() {
    final network = widget.controller.network;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DappWebView(
          controller: widget.controller,
          initialUrl: 'https://suiscan.xyz/$network/account/${widget.address}',
        ),
      ),
    );
  }

  Widget _inlineError() {
    final tone = context.tone;
    return GlassCard(
      radius: AppRadius.md,
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: Row(
        children: [
          Icon(Icons.cloud_off_rounded, size: 15, color: tone.danger),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              context.tr('address.refreshFailed'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, color: tone.textSoft),
            ),
          ),
          TextButton(onPressed: load, child: Text(context.tr('common.retry'))),
        ],
      ),
    );
  }

  /// 行情表的 key 是归一化后的 coinType，直接拿原始 coinType 查会永远查不到。
  PriceQuote? _quoteOf(TokenBalance token) =>
      prices[normalizeCoinType(token.coinType)] ?? PriceService.cachedQuote(token.coinType);

  double get _totalUsd {
    if (overview == null) return 0;
    var total = 0.0;
    for (final token in overview!.balances) {
      final quote = _quoteOf(token);
      if (quote == null) continue;
      total += token.amount * quote.usd;
    }
    return total;
  }

  Widget _tabs() {
    return LiquidTabs<int>(
      value: tab,
      height: 44,
      radius: AppRadius.md,
      onChanged: (next) {
        if (next == tab) return;
        setState(() => tab = next);
      },
      tabs: [
        LiquidTab(value: 0, label: context.tr('address.tabAssets'), badge: '${overview?.balances.length ?? 0}'),
        LiquidTab(value: 1, label: 'NFT', badge: '${overview?.objects.length ?? 0}'),
        LiquidTab(value: 2, label: context.tr('nav.activity'), badge: '${transactions.length}'),
      ],
    );
  }

  // ------------------------------------------------------------------ 资产

  List<Widget> _assets() {
    final balances = overview?.balances ?? const <TokenBalance>[];
    if (balances.isEmpty) {
      return [
        MessageView(
          icon: Icons.account_balance_wallet_outlined,
          title: context.tr('address.noTokens'),
          message: context.tr('address.noTokensHint'),
        ),
      ];
    }
    return [for (final token in balances) _assetRow(token)];
  }

  Widget _assetRow(TokenBalance token) {
    final tone = context.tone;
    final quote = _quoteOf(token);
    final usd = quote == null ? null : token.amount * quote.usd;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.tight),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // 右侧金额最多占 42%，剩下的留给符号与单价，窄屏也不会互相挤变形。
          final amountWidth = constraints.maxWidth * 0.42;
          return GlassCard(
            radius: AppRadius.md,
            padding: const EdgeInsets.fromLTRB(13, 12, 10, 12),
            onTap: () => _openToken(token, quote),
            child: Row(
              children: [
                TokenAvatar(symbol: token.symbol, iconUrl: token.meta?.iconUrl, coinType: token.coinType, size: 38),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        token.symbol,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                      ),
                      const SizedBox(height: 4),
                      Wrap(
                        spacing: 8,
                        runSpacing: 3,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            quote == null ? context.tr('common.noQuote') : Money.price(quote.usd),
                            style: TextStyle(fontSize: 11.5, color: tone.textFaint),
                          ),
                          if (quote != null) _changeText(quote.change24h),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: amountWidth),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(token.formatted, style: context.money(14)),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        usd == null ? '—' : '≈ ${Money.format(usd)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: tone.textFaint),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 2),
                Icon(Icons.chevron_right_rounded, size: 16, color: tone.textFaint),
              ],
            ),
          );
        },
      ),
    );
  }

  void _openToken(TokenBalance token, PriceQuote? quote) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => TokenDetailScreen(
          controller: widget.controller,
          address: widget.address,
          token: token,
          quote: quote,
        ),
      ),
    );
  }

  /// 涨跌文字：涨红跌绿（国内习惯），只给数字上色。
  Widget _changeText(double change) {
    final tone = context.tone;
    final up = change >= 0;
    final color = up ? tone.danger : tone.success;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(up ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: 9, color: color),
        Text(
          '${up ? '+' : ''}${change.toStringAsFixed(2)}%',
          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: color),
        ),
      ],
    );
  }

  // -------------------------------------------------------------------- NFT

  /// NFT Tab 顶部的「全部 / 按合集」分段控件。
  Widget _nftSwitch() {
    final tone = context.tone;
    Widget item(int value, String label) {
      final selected = nftMode == value;
      return Pressable(
        onTap: () {
          if (nftMode != value) setState(() => nftMode = value);
        },
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: Semantics(
          button: true,
          selected: selected,
          label: label,
          child: SizedBox(
            height: 44,
            child: Center(
              child: AnimatedContainer(
                duration: AppMotion.fast,
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: selected ? tone.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  border: Border.all(color: selected ? tone.line : Colors.transparent),
                ),
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                    color: selected ? tone.text : tone.textFaint,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: tone.surfaceAlt, borderRadius: BorderRadius.circular(AppRadius.pill)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [item(0, context.tr('common.all')), item(1, context.tr('address.byCollection'))],
      ),
    );
  }

  /// 合集名：优先 contents.collection，其次 NFT 名称里的 `模块::`，
  /// 再退到 type 的结构名，全都拿不到就归到「未分类」。
  String _collectionOf(ChainObject object) {
    final contents = object.contents;
    if (contents != null) {
      final direct = contents['collection'];
      if (direct is String && direct.trim().isNotEmpty) return direct.trim();
      final fields = contents['fields'];
      if (fields is Map) {
        final nested = fields['collection'];
        if (nested is String && nested.trim().isNotEmpty) return nested.trim();
      }
    }
    final fromName = _moduleNameOf(object.displayName);
    if (fromName != null) return fromName;
    final type = object.type;
    if (type != null && type.isNotEmpty) {
      final fromType = _moduleNameOf(type.split('<').first);
      if (fromType != null) return fromType;
    }
    return context.tr('address.uncategorized');
  }

  /// 从 `0x2::module::Struct` 或 `module::Struct` 里取模块名。
  String? _moduleNameOf(String raw) {
    final parts = raw.split('::');
    if (parts.length < 2) return null;
    final candidate = parts.length >= 3 ? parts[parts.length - 2] : parts.first;
    final cleaned = candidate.replaceAll(RegExp(r'[^A-Za-z0-9_]'), '').trim();
    return cleaned.isEmpty ? null : cleaned;
  }

  /// 本地按合集分组（数量多的在前，同数量按名称排序）。
  Map<String, List<ChainObject>> _groupObjects(List<ChainObject> objects) {
    final groups = <String, List<ChainObject>>{};
    for (final object in objects) {
      groups.putIfAbsent(_collectionOf(object), () => <ChainObject>[]).add(object);
    }
    final keys = groups.keys.toList()
      ..sort((a, b) {
        final byCount = groups[b]!.length.compareTo(groups[a]!.length);
        return byCount != 0 ? byCount : a.compareTo(b);
      });
    return {for (final key in keys) key: groups[key]!};
  }

  List<Widget> _objects() {
    final tone = context.tone;
    final objects = overview?.objects ?? const <ChainObject>[];
    if (objects.isEmpty) {
      return [
        MessageView(
          icon: Icons.auto_awesome_outlined,
          title: context.tr('address.noObjects'),
          message: context.tr('address.noObjectsHint'),
        ),
      ];
    }
    return [
      Row(
        children: [
          Expanded(
            child: Text(
              context.trArgs('address.objectCount', {'n': '${objects.length}'}),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: tone.textFaint),
            ),
          ),
          _nftSwitch(),
        ],
      ),
      const SizedBox(height: 12),
      if (nftMode == 0) _nftGrid(objects) else ..._collectionSections(objects),
    ];
  }

  List<Widget> _collectionSections(List<ChainObject> objects) {
    final tone = context.tone;
    final groups = _groupObjects(objects);
    final children = <Widget>[];
    for (final entry in groups.entries) {
      final open = !collapsedCollections.contains(entry.key);
      children.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GlassCard(
                radius: AppRadius.sm,
                padding: const EdgeInsets.fromLTRB(12, 6, 12, 6),
                onTap: () => setState(() {
                  if (!collapsedCollections.remove(entry.key)) collapsedCollections.add(entry.key);
                }),
                child: SizedBox(
                  height: 44,
                  child: Row(
                    children: [
                      AnimatedRotation(
                        turns: open ? 0 : -0.25,
                        duration: AppMotion.fast,
                        curve: AppMotion.standard,
                        child: Icon(Icons.expand_more_rounded, size: 18, color: tone.textFaint),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          entry.key,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(color: tone.surfaceAlt, borderRadius: BorderRadius.circular(AppRadius.pill)),
                        child: Text(
                          '${entry.value.length}',
                          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: tone.textSoft),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (open) ...[
                const SizedBox(height: 10),
                _nftGrid(entry.value, columns: 3),
              ],
            ],
          ),
        ),
      );
    }
    return children;
  }

  Widget _nftGrid(List<ChainObject> objects, {int columns = 2}) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: columns >= 3 ? 0.78 : 0.82,
      ),
      itemCount: objects.length,
      itemBuilder: (context, index) => _nftCard(objects[index], compact: columns >= 3),
    );
  }

  Widget _nftCard(ChainObject object, {bool compact = false}) {
    final tone = context.tone;
    return GlassCard(
      padding: EdgeInsets.zero,
      radius: AppRadius.md,
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => DetailScreen(controller: widget.controller, kind: DetailKind.object, value: object.id)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: ClipRRect(
              borderRadius: const BorderRadius.vertical(top: Radius.circular(AppRadius.md)),
              child: SizedBox(
                width: double.infinity,
                child: object.imageUrl == null
                    ? Container(color: tone.surfaceAlt, child: Icon(Icons.auto_awesome_rounded, color: tone.textFaint))
                    : Image.network(object.imageUrl!, fit: BoxFit.cover, errorBuilder: (_, _, _) => Container(color: tone.surfaceAlt)),
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(10, compact ? 6 : 8, 10, compact ? 7 : 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  object.displayName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: compact ? 11 : 12.5, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 2),
                Text(
                  objectTypeName(object),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: compact ? 8.5 : 9.5, color: tone.textFaint),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------ 交易

  /// 时间窗口；null 表示「全部」。
  Duration? get _timeWindow => switch (timeFilter) {
        0 => const Duration(hours: 24),
        1 => const Duration(days: 7),
        2 => const Duration(days: 30),
        _ => null,
      };

  double? get _minAmount => double.tryParse(minAmountCtrl.text.trim());

  double? get _maxAmount => double.tryParse(maxAmountCtrl.text.trim());

  /// 已生效的筛选条件数量（用于按钮角标）。
  int get _activeFilterCount {
    var count = 0;
    if (timeFilter != 3) count++;
    if (_minAmount != null) count++;
    if (_maxAmount != null) count++;
    return count;
  }

  bool get _rangeInvalid {
    final min = _minAmount;
    final max = _maxAmount;
    return min != null && max != null && min > max;
  }

  /// 单笔交易的 SUI 净变动绝对值（BigInt 最小单位 → SUI）。
  double _suiAmountOf(ActivityItem item) {
    var total = BigInt.zero;
    for (final change in item.changes) {
      if (normalizeCoinType(change.coinType) != suiCoinType) continue;
      total += change.amount;
    }
    if (total == BigInt.zero) return 0;
    return mistToDouble(total.abs().toString(), coinType: suiCoinType);
  }

  List<ActivityItem> get _filteredTransactions {
    final window = _timeWindow;
    final min = _minAmount;
    final max = _maxAmount;
    final now = DateTime.now();
    return transactions.where((item) {
      if (window != null) {
        final time = DateTime.tryParse(item.timestamp ?? '');
        // 时间缺失的交易无法判断区间，筛选时直接排除。
        if (time == null || now.difference(time) > window) return false;
      }
      if (min != null || max != null) {
        final amount = _suiAmountOf(item);
        if (min != null && amount < min) return false;
        if (max != null && amount > max) return false;
      }
      return true;
    }).toList();
  }

  /// 去掉小数尾部多余的 0，避免「合计 12.0000 SUI」。
  String _suiText(double value) {
    if (value == 0) return '0';
    if (value < 0.0001) return '<0.0001';
    final text = value.toStringAsFixed(value >= 1 ? 2 : 4);
    if (!text.contains('.')) return text;
    return text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
  }

  Widget _filterChip(String label, bool selected, VoidCallback onTap) {
    final tone = context.tone;
    return Pressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      // 用上下 padding 把点击区撑到 44，比外面套 SizedBox 更不容易在 Wrap 里被拉满整行。
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 7),
        child: AnimatedContainer(
          duration: AppMotion.fast,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? tone.accent.withValues(alpha: 0.14) : tone.surfaceAlt,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(color: selected ? tone.accent.withValues(alpha: 0.4) : tone.line),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: selected ? tone.accent : tone.textSoft,
            ),
          ),
        ),
      ),
    );
  }

  Widget _amountField(TextEditingController controller, String hint) {
    final tone = context.tone;
    OutlineInputBorder border(Color color) => OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.xs),
          borderSide: BorderSide(color: color),
        );
    return Expanded(
      child: TextField(
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
        decoration: InputDecoration(
          isDense: true,
          hintText: hint,
          hintStyle: TextStyle(fontSize: 12, color: tone.textFaint),
          filled: true,
          fillColor: tone.surfaceAlt,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
          border: border(tone.line),
          enabledBorder: border(tone.line),
          focusedBorder: border(tone.accent),
        ),
      ),
    );
  }

  void _resetFilters() {
    minAmountCtrl.clear();
    maxAmountCtrl.clear();
    setState(() => timeFilter = 3);
  }

  Widget _txFilterBar() {
    final tone = context.tone;
    final active = _activeFilterCount;
    final highlighted = filterOpen || active > 0;
    return Row(
      children: [
        Pressable(
          onTap: () => setState(() => filterOpen = !filterOpen),
          borderRadius: BorderRadius.circular(AppRadius.pill),
          child: Container(
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: highlighted ? tone.accent.withValues(alpha: 0.12) : tone.surfaceAlt,
              borderRadius: BorderRadius.circular(AppRadius.pill),
              border: Border.all(color: highlighted ? tone.accent.withValues(alpha: 0.35) : tone.line),
            ),
            child: Row(
              children: [
                Icon(Icons.tune_rounded, size: 14, color: highlighted ? tone.accent : tone.textSoft),
                const SizedBox(width: 5),
                Text(
                  context.tr('common.filter'),
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: highlighted ? tone.accent : tone.textSoft),
                ),
                if (active > 0) ...[
                  const SizedBox(width: 6),
                  Container(
                    width: 15,
                    height: 15,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: tone.accent, shape: BoxShape.circle),
                    child: Text('$active', style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: tone.onAccent)),
                  ),
                ],
                const SizedBox(width: 3),
                Icon(filterOpen ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 14, color: tone.textFaint),
              ],
            ),
          ),
        ),
        const Spacer(),
        Text(
          context.trArgs('address.txCount', {'n': '${_filteredTransactions.length}'}),
          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: tone.textFaint),
        ),
      ],
    );
  }

  Widget _filterPanel() {
    final tone = context.tone;
    final filtered = _filteredTransactions;
    final total = filtered.fold<double>(0, (sum, item) => sum + _suiAmountOf(item));
    return GlassCard(
      radius: AppRadius.md,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                context.tr('address.timeRange'),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: tone.textSoft),
              ),
              const Spacer(),
              if (_activeFilterCount > 0)
                TextButton(
                  onPressed: _resetFilters,
                  style: TextButton.styleFrom(minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: 8)),
                  child: Text(context.tr('common.reset')),
                ),
            ],
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final item in const [
                (0, 'address.range24h'),
                (1, 'address.range7d'),
                (2, 'address.range30d'),
                (3, 'common.all'),
              ])
                _filterChip(
                  context.tr(item.$2),
                  timeFilter == item.$1,
                  () => setState(() => timeFilter = item.$1),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            context.tr('address.amountRange'),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: tone.textSoft),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _amountField(minAmountCtrl, context.tr('common.min')),
              const SizedBox(width: 8),
              _amountField(maxAmountCtrl, context.tr('common.max')),
            ],
          ),
          if (_rangeInvalid) ...[
            const SizedBox(height: 6),
            Text(context.tr('address.rangeInvalid'), style: TextStyle(fontSize: 10.5, color: tone.danger)),
          ],
          const SizedBox(height: 10),
          Text(
            context.tr('address.netChangeHint'),
            style: TextStyle(fontSize: 10.5, color: tone.textFaint),
          ),
          const SizedBox(height: 4),
          Text(
            context.trArgs('address.filteredSummary', {
              'n': '${filtered.length}',
              'total': _suiText(total),
            }),
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: tone.text),
          ),
        ],
      ),
    );
  }

  List<Widget> _txs() {
    final filtered = _filteredTransactions;
    final active = _activeFilterCount;
    return [
      _txFilterBar(),
      if (filterOpen) ...[
        const SizedBox(height: 10),
        _filterPanel(),
      ],
      const SizedBox(height: 12),
      if (filtered.isEmpty)
        MessageView(
          icon: active > 0 ? Icons.filter_alt_off_rounded : Icons.receipt_long_outlined,
          title: active > 0 ? context.tr('address.noMatch') : context.tr('address.noTx'),
          message: active > 0
              ? context.tr('address.noMatchHint')
              : context.tr('address.noTxHint'),
          actionLabel: active > 0 ? context.tr('address.clearFilters') : null,
          onAction: active > 0 ? _resetFilters : null,
        )
      else
        for (final item in filtered)
          ActivityTile(
            item: item,
            selfAddress: widget.address,
            controller: widget.controller,
            showMethod: true,
            onTap: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => DetailScreen(controller: widget.controller, kind: DetailKind.transaction, value: item.digest)),
            ),
          ),
    ];
  }
}
