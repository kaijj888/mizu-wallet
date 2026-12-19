/// 兑换页的代币选择器。
///
/// 旧实现是 `for (final entry in TokenRegistry.swappable)` 一个写死的
/// 7 项 ListTile —— 用户反馈「兑换页面只有那几个币吗？只能选那几个币吗？」。
/// 根因有三：`swappable` 只取带行情 ID 的内置币、**完全排除用户自定义代币**、
/// 没有搜索、没有「按合约类型添加」入口。
///
/// 这里改成合并数据源的搜索弹层：
/// 1. **我持有的**：链上余额里的全部 coinType（含没进注册表的野币）；
/// 2. **全部代币**：`TokenRegistry.allEntries`（内置 + 用户自定义）；
/// 3. **按合约类型添加**：粘贴完整 `0x…::module::TYPE`，查链上 CoinMetadata
///    后注册并直接选中（元数据读不到也不阻断，沿用钱包主页既有策略）。
///
/// 注意：选择器只负责「选哪个币」，绝不谎称任何币都有报价；报价层若
/// 拿不到路由会照常给出「暂无报价」，但不再由 UI 提前把用户挡在门外。
library;

import 'package:flutter/material.dart';

import '../core/currency.dart';
import '../core/models.dart';
import '../core/price_service.dart';
import '../core/sui_api.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import 'common.dart';
import 'sheets.dart';

/// 打开选择器，返回选中的 coinType（取消返回 null）。
Future<String?> showTokenPicker({
  required BuildContext context,
  required WalletController controller,
  required String currentType,
}) {
  return showLiquidSheet<String>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => TokenPickerSheet(
      controller: controller,
      currentType: currentType,
    ),
  );
}

class TokenPickerSheet extends StatefulWidget {
  const TokenPickerSheet({
    super.key,
    required this.controller,
    required this.currentType,
  });

  final WalletController controller;
  final String currentType;

  @override
  State<TokenPickerSheet> createState() => _TokenPickerSheetState();
}

class _TokenPickerSheetState extends State<TokenPickerSheet> {
  final _query = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    // 冷启动直接进兑换页时资产缓存是空的 → 「我持有的」整组不出现，
    // 用户看到的就是「有余额的币不靠前、余额也不显示」。
    // 这里补一次拉取（有缓存时 ensureOverview 会立即返回，不发请求）。
    _ensureHoldings();
  }

  Future<void> _ensureHoldings() async {
    final hadCache =
        widget.controller.cachedOverviewFor(
              widget.controller.address ?? '',
              widget.controller.network,
            ) !=
            null;
    final overview = await widget.controller.ensureOverview();
    if (!mounted || overview == null) return;
    // 之前完全没有缓存：拉回来必须重建一次列表，否则分组仍然不显示。
    if (!hadCache) setState(() {});
  }

  /// 比钱包主页略宽松：允许短地址（0x2::…）与数字/下划线开头的模块名。
  static final _typePattern = RegExp(
    r'^0x[0-9a-fA-F]{1,64}::[A-Za-z_][A-Za-z0-9_]*::[A-Za-z_][A-Za-z0-9_]*$',
  );

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<TokenBalance> get _holdings =>
      widget.controller
          .cachedOverviewFor(
            widget.controller.address ?? '',
            widget.controller.network,
          )
          ?.balances ??
      const <TokenBalance>[];

  /// 合并后的候选：(coinType, meta, 余额原文)。
  /// 去重按 normalizeCoinType，避免同一个币在「持有」和「全部」里出现两次。
  ///
  /// 2026-11-07（用户：「选择代币太少了吧，公开且无风险的没有吗？
  /// 还要让用户去输入合约？扯淡啊」）：
  /// `TokenRegistry.swappable` 已从 6 个扩到 21 个链上核验过的资产
  /// （DeepBook 官方资产表 + Cetus/Navi），这里再按「已核验优先」排序，
  /// 用户打开就是一份可以直接点的清单，不需要知道任何合约地址。
  List<_Candidate> get _candidates {
    final out = <String, _Candidate>{};
    for (final entry in TokenRegistry.allEntries) {
      final key = normalizeCoinType(entry.$1);
      out[key] = _Candidate(
        coinType: entry.$1,
        meta: entry.$2,
        rawBalance: null,
        held: false,
      );
    }
    // 持仓覆盖在注册表之上：带余额、且可能是没登记的野币。
    // 顺序反过来（先注册表后持仓），持仓的 rawBalance 才不会被覆盖掉。
    for (final balance in _holdings) {
      final raw = BigInt.tryParse(balance.rawBalance) ?? BigInt.zero;
      // 余额为 0 不算「持有」：否则「我持有的」里会塞进一堆 0，
      // 真正有钱的币反而被推到下面。
      if (raw == BigInt.zero) continue;
      final key = normalizeCoinType(balance.coinType);
      final existing = out[key];
      out[key] = _Candidate(
        coinType: balance.coinType,
        meta: existing?.meta ?? TokenRegistry.metaOf(balance.coinType),
        rawBalance: balance.rawBalance,
        held: true,
      );
    }
    return out.values.toList();
  }

  /// 持仓组排序：按美元估值降序，没价格的按符号字母序。
  ///
  /// 用户 2026-11-07：「用户有的币有余额的为什么不靠前显示」——
  /// 旧实现直接沿用注册表顺序，手里 500 U 的 USDC 排在余额 0.01 的币后面。
  int _byValueDesc(_Candidate a, _Candidate b) {
    final va = _usdValue(a);
    final vb = _usdValue(b);
    if (va != vb) return vb.compareTo(va);
    return a.symbol.compareTo(b.symbol);
  }

  double _usdValue(_Candidate c) {
    final quote = PriceService.cachedQuote(c.coinType);
    if (quote == null || quote.usd <= 0) return 0;
    return mistToDouble(c.rawBalance, coinType: c.coinType) * quote.usd;
  }

  /// 持有一组：有余额的排前面（按余额是否可解析粗略排序）。
  /// 已核验一组：注册表里 verified 的全部资产，按生态体量排（表内顺序）。
  List<_Candidate> _verifiedRest(List<_Candidate> all) =>
      all.where((c) => !c.held && (c.meta?.verified ?? false)).toList();

  List<_Candidate> _filtered(List<_Candidate> all) {
    final q = _query.text.trim().toLowerCase();
    if (q.isEmpty) return all;
    return all.where((c) {
      final symbol = (c.meta?.symbol ?? coinSymbol(c.coinType)).toLowerCase();
      return symbol.contains(q) || c.coinType.toLowerCase().contains(q);
    }).toList();
  }

  /// 搜索框里是一个合法且尚未登记的合约类型 → 直接给「查询并添加」入口。
  String? get _addableType {
    final q = _query.text.trim();
    if (!_typePattern.hasMatch(q)) return null;
    final normalized = normalizeCoinType(q);
    for (final c in _candidates) {
      if (normalizeCoinType(c.coinType) == normalized) return null;
    }
    return q;
  }

  Future<void> _addAndSelect(String coinType) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final normalized = normalizeCoinType(coinType);
    String symbol = coinType.split('::').last.toUpperCase();
    int decimals = CoinMetadataCache.decimalsOf(normalized) ?? 6;
    String? iconUrl;
    var fromChain = false;
    try {
      final meta = await SuiApi.instance.coinMetadata(
        coinType,
        network: widget.controller.network,
      );
      symbol = (meta['symbol'] ?? symbol).toUpperCase();
      decimals = int.tryParse(meta['decimals'] ?? '') ?? decimals;
      iconUrl = meta['iconUrl'];
      fromChain = true;
    } catch (_) {
      // 链上没有 CoinMetadata 也不阻断：用类型末段当符号、6 位小数兜底，
      // 与钱包主页「添加代币」保持一致。兑换时会如实反馈「暂无报价」。
    }
    try {
      await widget.controller.addCustomToken(
        coinType,
        TokenMeta(symbol: symbol, decimals: decimals, iconUrl: iconUrl),
      );
    } catch (failure) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = failure.toString();
        });
      }
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(fromChain
            ? '${context.tr('swap.selectToken.added')} · $symbol'
            : '${context.tr('swap.selectToken.added')} · ${context.tr('swap.selectToken.lookupFailed')}'),
      ),
    );
    Navigator.pop(context, normalized);
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final all = _candidates;
    final filtered = _filtered(all);
    // 从同一份 filtered 里取持仓再排序：`_candidates` 每次都是新对象，
    // 跨两次取值做 contains 永远不相等。
    final held = filtered.where((c) => c.held).toList()..sort(_byValueDesc);
    // 用户自己添加过的币必须紧跟持仓：否则 21 个已核验资产会把它们
    // 挤到列表末尾，用户"我明明加过"却要滚半天找。
    final customTypes =
        TokenRegistry.custom.keys.map(normalizeCoinType).toSet();
    final mine = filtered
        .where((c) =>
            !c.held &&
            !(c.meta?.verified ?? false) &&
            customTypes.contains(normalizeCoinType(c.coinType)))
        .toList();
    final verified = _verifiedRest(filtered);
    final others = filtered
        .where((c) =>
            !c.held &&
            !(c.meta?.verified ?? false) &&
            !customTypes.contains(normalizeCoinType(c.coinType)))
        .toList();
    final addable = _query.text.trim().isEmpty ? null : _addableType;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.9,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, bottomInset + 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(context.tr('swap.selectToken'),
                    style: context.text.titleLarge),
                const SizedBox(width: 10),
                // 一句话告诉用户「不用输合约」——这是旧版最劝退的地方。
                // 必须让它自己收缩：英文 "21 assets available — no contract
                // address needed" 在 320dp + 1.3x 下会把标题挤爆。
                Expanded(
                  child: Text(
                    context.trArgs('swap.selectToken.count', {
                      'n': '${all.where((c) => c.meta?.verified ?? false).length}',
                    }),
                    textAlign: TextAlign.right,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.micro.copyWith(color: tone.textFaint, height: 1.25),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _query,
              autocorrect: false,
              enableSuggestions: false,
              onChanged: (_) => setState(() => _error = null),
              decoration: InputDecoration(
                hintText: context.tr('swap.selectToken.search'),
                prefixIcon: const Icon(Icons.search_rounded, size: 19),
                suffixIcon: _query.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close_rounded, size: 17),
                        onPressed: () {
                          _query.clear();
                          setState(() {});
                        },
                      ),
              ),
            ),
            const SizedBox(height: 10),
            if (addable != null) _addCard(context, tone, addable),
            if (_error != null) ...[
              const SizedBox(height: 6),
              Text(_error!,
                  style: AppType.micro.copyWith(color: tone.danger)),
            ],
            const SizedBox(height: 6),
            Expanded(
              child: filtered.isEmpty && addable == null
                  ? Center(
                      child: Text(context.tr('swap.selectToken.empty'),
                          style: AppType.body.copyWith(color: tone.textFaint)),
                    )
                  : ListView(
                      padding: EdgeInsets.zero,
                      children: [
                        if (held.isNotEmpty) ...[
                          _groupLabel(context, tone, 'swap.selectToken.holdings',
                              Icons.account_balance_wallet_outlined),
                          for (final c in held) _tile(context, tone, c),
                        ],
                        if (mine.isNotEmpty) ...[
                          _groupLabel(context, tone, 'swap.selectToken.mine',
                              Icons.bookmark_added_outlined),
                          for (final c in mine) _tile(context, tone, c),
                        ],
                        if (verified.isNotEmpty) ...[
                          _groupLabel(context, tone, 'swap.selectToken.verified',
                              Icons.verified_outlined),
                          for (final c in verified) _tile(context, tone, c),
                        ],
                        if (others.isNotEmpty) ...[
                          _groupLabel(context, tone, 'swap.selectToken.other',
                              Icons.token_outlined),
                          for (final c in others) _tile(context, tone, c),
                        ],
                        const SizedBox(height: 14),
                        // 合约输入不再是必经之路：压到最底部，一行低调说明。
                        // 不再用 ExpansionTile —— 折叠标题在深色列表尾部几乎
                        // 看不见，反而像"这里还有没加载完的东西"。
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.code_rounded,
                                size: 14, color: tone.textFaint),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '${context.tr('swap.selectToken.advanced')} · '
                                '${context.tr('swap.selectToken.addHint')}',
                                style: AppType.micro.copyWith(
                                    color: tone.textFaint, height: 1.45),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _groupLabel(
          BuildContext context, Tone tone, String key, IconData icon) =>
      Padding(
        padding: const EdgeInsets.fromLTRB(2, 10, 2, 4),
        child: Row(
          children: [
            Icon(icon, size: 13, color: tone.textFaint),
            const SizedBox(width: 6),
            Text(context.tr(key),
                style: AppType.micro.copyWith(
                    color: tone.textFaint, fontWeight: FontWeight.w800)),
          ],
        ),
      );

  Widget _addCard(BuildContext context, Tone tone, String coinType) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: tone.accent.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: tone.accent.withValues(alpha: 0.28)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.add_circle_outline_rounded,
                    size: 16, color: tone.accent),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(context.tr('swap.selectToken.addByType'),
                      style: AppType.cardTitle.copyWith(color: tone.text)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              shortAddress(coinType, head: 14, tail: 12),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.micro.copyWith(
                  color: tone.textSoft,
                  fontFamily: DefaultTextStyle.of(context).style.fontFamily),
            ),
            const SizedBox(height: 9),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _busy ? null : () => _addAndSelect(coinType),
                icon: _busy
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.search_rounded, size: 17),
                label: Text(_busy
                    ? context.tr('swap.selectToken.lookingUp')
                    : context.tr('swap.selectToken.add')),
              ),
            ),
          ],
        ),
      );

  Widget _tile(BuildContext context, Tone tone, _Candidate c) {
    final meta = c.meta;
    final symbol = c.symbol;
    final risk = TokenRegistry.riskOf(c.coinType);
    final verified = meta?.verified ?? false;
    final selected =
        normalizeCoinType(c.coinType) == normalizeCoinType(widget.currentType);
    final usd = _usdValue(c);
    final balanceText = c.held
        ? formatMist(c.rawBalance, coinType: c.coinType, maxDecimals: 4)
        : null;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      // 22 个资产 + 持仓，默认行高要滚很久。压紧到 56dp 左右，
      // 一屏能看到 8–9 个，选币才不费劲。
      visualDensity: VisualDensity.compact,
      minVerticalPadding: 6,
      leading: TokenAvatar(
        symbol: symbol,
        iconUrl: meta?.iconUrl,
        coinType: c.coinType,
        size: 38,
      ),
      title: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(symbol,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    color: tone.text)),
          ),
          if (verified) ...[
            const SizedBox(width: 3),
            Icon(Icons.verified_rounded, size: 13, color: tone.accent),
          ],
          const SizedBox(width: 6),
          if (risk == 2)
            Flexible(
                child: _badge(
                    context.tr('swap.selectToken.risk'), tone.danger, tone))
          else if (!verified)
            Flexible(
                child: _badge(context.tr('swap.selectToken.unverified'),
                    tone.warning, tone)),
        ],
      ),
      // 用户 2026-11-07：「选择那些币种的时候为什么没有合约地址？」
      //
      // 上一版为了让列表「干净」，把已核验币的地址换成了「链上核验的主流资产」
      // 这句说明 —— 用户选币时最需要的恰恰是确认「我选的到底是哪一个 USDT」，
      // 尤其是 USDT 和 USDT.e、USDC 和 USDC.e 并存的时候。
      // 现在一律显示短地址，长按可复制完整 coinType，核验状态用 ✓ 表示。
      subtitle: GestureDetector(
        onLongPress: () => copyToClipboard(
          context,
          c.coinType,
          message: context.tr('asset.coinTypeCopied'),
        ),
        // 只印**地址本身**的前后段，不印 `::coin::COIN`。
        //
        // 因为 USDT.e 与 USDC.e 的类型路径完全一样，带上类型等于零信息量，
        // 反而把宝贵的横向空间挤掉了 —— 用户要比对的就是那串地址。
        child: Text(
          _addressLabel(c.coinType),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppType.micro.copyWith(
              color: tone.textFaint,
              fontFamily: DefaultTextStyle.of(context).style.fontFamily),
        ),
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (balanceText != null)
            Text(
              '$balanceText $symbol',
              maxLines: 1,
              style: AppType.micro.copyWith(
                  color: tone.text, fontWeight: FontWeight.w800),
            ),
          if (usd > 0)
            Text(
              Money.format(usd),
              maxLines: 1,
              style: AppType.micro.copyWith(color: tone.textFaint),
            ),
          if (selected)
            Icon(Icons.check_circle_rounded, color: tone.accent, size: 18),
        ],
      ),
      onTap: () => Navigator.pop(
          context, normalizeCoinType(c.coinType)),
    );
  }

  /// 取 coinType 的地址段：`0xabc…::usdc::USDC` → `0xabc…`。
  String _addressPart(String coinType) {
    final index = coinType.indexOf('::');
    return index <= 0 ? coinType : coinType.substring(0, index);
  }

  /// 列表里展示的地址文案。
  ///
  /// SUI 的地址就是 `0x2`，短写出 `0x2` 太像一个半截数字；
  /// 直接给它完整类型，用户一眼认得出这是原生币。
  String _addressLabel(String coinType) {
    if (normalizeCoinType(coinType) == suiCoinType) return '0x2::sui::SUI';
    return shortAddress(_addressPart(coinType), head: 10, tail: 6);
  }

  Widget _badge(String label, Color color, Tone tone) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(AppRadius.micro),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppType.badge.copyWith(color: color, fontSize: 9),
        ),
      );
}

class _Candidate {
  const _Candidate({
    required this.coinType,
    required this.meta,
    required this.rawBalance,
    required this.held,
  });

  final String coinType;
  final TokenMeta? meta;
  final String? rawBalance;
  final bool held;

  String get symbol => meta?.symbol ?? coinSymbol(coinType);
}
