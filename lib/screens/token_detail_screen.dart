import 'package:flutter/material.dart';

import '../core/currency.dart';
import '../core/models.dart';
import '../core/price_service.dart';
import '../core/sui_api.dart';
import '../core/token_meta_service.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/activity_tile.dart';
import '../widgets/common.dart';
import '../widgets/price_chart.dart';
import 'detail_screen.dart';

/// 只读的代币详情页：用于「任意地址 + 某个代币」的场景。
///
/// 没有转账 / 兑换入口，也不读钱包自身持仓 ——
/// 交易页的 [AssetDetailScreen] 强依赖 WalletController 的自身资产，
/// 硬塞只读地址会显示成「别人的余额就是你的余额」。
/// 这里任何一步失败都只是少一块内容，不会让整页空白或报红。
class TokenDetailScreen extends StatefulWidget {
  const TokenDetailScreen({
    super.key,
    required this.controller,
    required this.address,
    required this.token,
    this.quote,
  });

  final WalletController controller;
  final String address;
  final TokenBalance token;
  final PriceQuote? quote;

  @override
  State<TokenDetailScreen> createState() => _TokenDetailScreenState();
}

class _TokenDetailScreenState extends State<TokenDetailScreen> {
  PriceQuote? quote;
  List<ActivityItem> activities = const [];
  bool loading = true;
  String? error;

  String get _coinType => normalizeCoinType(widget.token.coinType);

  @override
  void initState() {
    super.initState();
    // 优先级：调用方传入的行情 > 全局行情缓存；都没有就显示「—」，不额外请求。
    quote = widget.quote ?? PriceService.cachedQuote(_coinType);
    _loadTransactions();
  }

  Future<void> _loadTransactions() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final page = await SuiApi.instance.transactions(
        address: widget.address,
        count: 20,
        network: widget.controller.network,
      );
      // 只保留与该代币有关的交易，避免「USDC 详情页里全是 SUI 转账」。
      final filtered = page.items
          .where((item) => item.changes.any((change) => normalizeCoinType(change.coinType) == _coinType))
          .toList();
      if (!mounted) return;
      setState(() {
        activities = filtered;
        loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        activities = const [];
        loading = false;
        error = context.tr('token.txLoadFailed');
      });
    }
  }

  String get _displayName {
    if (_coinType == suiCoinType) return context.tr('common.suiNativeToken');
    final parts = _coinType.split('<').first.split('::');
    if (parts.length >= 2) {
      final struct = parts.last.trim();
      final module = parts[parts.length - 2].trim();
      if (module.isNotEmpty && struct.isNotEmpty) return '$module::$struct';
    }
    return widget.token.meta?.symbol ?? widget.token.symbol;
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            TokenAvatar(symbol: widget.token.symbol, iconUrl: widget.token.meta?.iconUrl, coinType: widget.token.coinType, size: 24),
            const SizedBox(width: 8),
            Text(widget.token.symbol),
          ],
        ),
      ),
      body: AppBackground(
        child: SafeArea(
          top: false,
          child: RefreshIndicator(
            onRefresh: _loadTransactions,
            color: tone.accent,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
              padding: const EdgeInsets.fromLTRB(AppSpace.page, 4, AppSpace.page, 36),
              children: [
                _hero(),
                const SizedBox(height: 16),
                PriceChartCard(
                  symbol: widget.token.symbol,
                  coingeckoId: widget.token.meta?.coingeckoId,
                  height: 168,
                ),
                const SizedBox(height: 22),
                SectionTitle(context.tr('token.info')),
                const SizedBox(height: 10),
                _infoCard(),
                const SizedBox(height: 20),
                SectionTitle(
                  context.tr('token.relatedTx'),
                  subtitle: context.trArgs('token.relatedTxHint', {'symbol': widget.token.symbol}),
                ),
                const SizedBox(height: 10),
                ..._transactions(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _hero() {
    final hasPrice = (quote?.usd ?? 0) > 0;
    final holdUsd = hasPrice ? widget.token.amount * quote!.usd : 0.0;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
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
              TokenAvatar(symbol: widget.token.symbol, iconUrl: widget.token.meta?.iconUrl, coinType: widget.token.coinType, size: 44),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.token.symbol,
                      style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 11.5, fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            context.tr('token.heldByAddress'),
            style: TextStyle(color: Colors.white.withValues(alpha: 0.6), fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(widget.token.formatted, style: context.money(30, color: Colors.white)),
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
          Row(
            children: [
              Text(
                '1 ${widget.token.symbol}',
                style: TextStyle(color: Colors.white.withValues(alpha: 0.55), fontSize: 12),
              ),
              const SizedBox(width: 6),
              Text(
                hasPrice ? '= ${Money.price(quote!.usd)}' : '= —',
                style: TextStyle(
                  color: hasPrice ? Colors.white : Colors.white.withValues(alpha: 0.55),
                  fontSize: 15,
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(width: 8),
              if (hasPrice) ChangePill(change: quote!.change24h, compact: true),
            ],
          ),
        ],
      ),
    );
  }

  Widget _infoCard() {
    final tone = context.tone;
    final risk = widget.token.risk;
    final riskLabel = risk == 0
        ? context.tr('common.verified')
        : (risk == 2 ? context.tr('common.highRisk') : context.tr('common.unverified'));
    final riskColor = risk == 0 ? tone.success : (risk == 2 ? tone.danger : tone.warning);
    // 本地推导的安全评级（Sui 链上暂无第三方评级 API）。
    final security = TokenSecurity.of(widget.token.coinType);
    final securityColor = switch (security.level) {
      TokenRiskLevel.low => tone.success,
      TokenRiskLevel.medium => tone.warning,
      TokenRiskLevel.high => tone.danger,
    };
    return GlassCard(
      radius: AppRadius.md,
      child: Column(
        children: [
          CopyableText(value: widget.token.coinType, label: 'Coin Type', maxLines: 2),
          const Divider(height: 14),
          DetailRow(label: context.tr('common.precision'), value: '${widget.token.decimals}'),
          const Divider(height: 14),
          DetailRow(label: context.tr('common.riskFlag'), value: riskLabel, valueColor: riskColor),
          const Divider(height: 14),
          // 安全评级 + 依据。点一下看完整推导说明。
          Pressable(
            onTap: () => showTokenRiskSheet(context, widget.token.coinType),
            borderRadius: BorderRadius.circular(AppRadius.xs),
            child: Row(
              children: [
                Expanded(
                  child: DetailRow(
                    label: context.tr('token.risk.title'),
                    value: security.label,
                    valueColor: securityColor,
                  ),
                ),
                Icon(Icons.info_outline_rounded, size: 15, color: tone.textFaint),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.only(left: 2, bottom: 4),
            child: Text(
              security.reason,
              style: AppType.micro.copyWith(color: tone.textFaint, height: 1.4),
            ),
          ),
          if ((quote?.usd ?? 0) > 0) ...[
            const Divider(height: 14),
            DetailRow(
              label: context.tr('common.change24h'),
              value: '${quote!.change24h >= 0 ? '+' : ''}${quote!.change24h.toStringAsFixed(2)}%',
              valueColor: quote!.change24h >= 0 ? tone.danger : tone.success,
            ),
          ],
          if (quote?.source != null) ...[
            const Divider(height: 14),
            DetailRow(label: context.tr('common.priceSource'), value: quote!.source!),
          ],
        ],
      ),
    );
  }

  List<Widget> _transactions() {
    final tone = context.tone;
    if (loading) {
      return const [
        Padding(padding: EdgeInsets.symmetric(vertical: 24), child: Center(child: CircularProgressIndicator())),
      ];
    }
    if (error != null) {
      return [
        GlassCard(
          radius: AppRadius.md,
          child: Row(
            children: [
              Expanded(child: Text(error!, style: TextStyle(fontSize: 12, color: tone.textSoft))),
              TextButton(onPressed: _loadTransactions, child: Text(context.tr('common.retry'))),
            ],
          ),
        ),
      ];
    }
    if (activities.isEmpty) {
      return [
        GlassCard(
          radius: AppRadius.md,
          child: Text(context.tr('token.noRelatedTx'), style: TextStyle(fontSize: 12, color: tone.textFaint)),
        ),
      ];
    }
    return [
      for (final item in activities)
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
