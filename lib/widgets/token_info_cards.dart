/// 代币详情页的「资料区」四张卡：关于 / 链上安全 / 市场深度 / 风险提示。
///
/// 拆成独立 widget 的原因有两个：
/// 1. 详情页本身要拉余额、行情、交易，组件里混着网络状态就没法单独预览；
/// 2. 这四块是纯展示，输入输出明确，单测和截图脚本都能直接打桩。
library;

import 'package:flutter/material.dart';

import '../core/coin_inspect.dart';
import '../core/cetus_pools.dart';
import '../core/token_profile.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// 顶部「关于」：项目定位 + 简介 + 官网 / X / 文档。
class TokenAboutCard extends StatelessWidget {
  const TokenAboutCard({
    super.key,
    required this.coinType,
    required this.symbol,
    required this.profile,
    required this.onOpenUrl,
    this.displayName,
    this.iconUrl,
  });

  final String coinType;
  final String symbol;
  final TokenProfile profile;
  final ValueChanged<String> onOpenUrl;
  final String? displayName;
  final String? iconUrl;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final name = (displayName ?? '').trim();
    if (!profile.hasAny) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 20),
        child: GlassCard(
          radius: AppRadius.md,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.tr('about.title'),
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: tone.textFaint),
              ),
              const SizedBox(height: 8),
              Text(
                context.tr('about.empty'),
                style: TextStyle(fontSize: 12, height: 1.55, color: tone.textSoft),
              ),
            ],
          ),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(
          context.tr('about.title'),
          subtitle: name.isEmpty ? null : name,
        ),
        const SizedBox(height: 10),
        GlassCard(
          radius: AppRadius.md,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 图标 + 名称 + 一句话定位 + 分类。用户划到这一屏，第一眼要能
              // 认出「这是什么」，而不是先看到一坨地址。
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TokenAvatar(
                    symbol: symbol,
                    iconUrl: iconUrl,
                    coinType: coinType,
                    size: 34,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name.isEmpty ? symbol : name,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, height: 1.25),
                        ),
                        if (profile.tagline != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            profile.tagline!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 11.5, height: 1.35, color: tone.textSoft),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (profile.category != null) ...[
                    const SizedBox(width: 8),
                    Tag(profile.category!, color: tone.accent),
                  ],
                ],
              ),
              if (profile.description != null) ...[
                const SizedBox(height: 12),
                Text(
                  profile.description!,
                  maxLines: 9,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, height: 1.6, color: tone.text),
                ),
              ],
              if (profile.hasLinks) ...[
                const SizedBox(height: 12),
                // Wrap 而不是 Row：小屏 + 1.5x 字号下三个按钮一行放不下。
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (profile.website != null)
                      _LinkChip(
                        icon: Icons.public_rounded,
                        label: context.tr('about.website'),
                        onTap: () => onOpenUrl(profile.website!),
                      ),
                    if (profile.twitter != null)
                      _LinkChip(
                        icon: Icons.alternate_email_rounded,
                        label: 'X',
                        onTap: () => onOpenUrl(profile.twitter!),
                      ),
                    if (profile.docs != null)
                      _LinkChip(
                        icon: Icons.menu_book_rounded,
                        label: context.tr('about.docs'),
                        onTap: () => onOpenUrl(profile.docs!),
                      ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    profile.builtIn ? Icons.info_outline_rounded : Icons.verified_outlined,
                    size: 12,
                    color: tone.textFaint,
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      context.tr(profile.builtIn ? 'about.builtInHint' : 'about.sourceOnchain'),
                      style: TextStyle(fontSize: 10.5, height: 1.4, color: tone.textFaint),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
      ],
    );
  }
}

class _LinkChip extends StatelessWidget {
  const _LinkChip({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => OutlinedButton.icon(
        onPressed: onTap,
        icon: Icon(icon, size: 15),
        label: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          visualDensity: VisualDensity.compact,
        ),
      );
}

/// 「链上安全」：CoinMetadata 里的硬字段。
///
/// 可冻结 / 可暂停 / 能不能增发，直接决定这个币会不会变成貔貅。
/// Sui 上没有第三方评级 API，但链上对象里写得很清楚 —— 这里只翻译，不推导。
class TokenChainCard extends StatelessWidget {
  const TokenChainCard({
    super.key,
    required this.inspection,
    required this.symbol,
    this.holdingAmount,
  });

  final CoinInspection inspection;
  final String symbol;

  /// 我的持仓数量（人类可读单位）。给了就能算出占比 ——
  /// 「我占这个币多少」是持仓页最常被问、又最容易算错的一个数。
  final double? holdingAmount;

  /// 持仓占供应的比例（百分比）；拿不到供应量就是 null。
  double? get holdingPercent {
    final supply = inspection.supplyHuman;
    final amount = holdingAmount;
    if (supply == null || supply <= 0 || amount == null || amount <= 0) return null;
    return amount / supply * 100;
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final data = inspection;
    final supplyText = switch (data.supplyState) {
      CoinSupplyState.fixed => context.tr('chain.supplyFixed'),
      CoinSupplyState.burnOnly => context.tr('chain.supplyBurnOnly'),
      CoinSupplyState.unknown => context.tr('chain.supplyUnknown'),
    };
    final supplyColor = data.supplyState == CoinSupplyState.unknown ? tone.warning : tone.success;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(context.tr('chain.title')),
        const SizedBox(height: 10),
        GlassCard(
          radius: AppRadius.md,
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
          child: Column(
            children: [
              if (data.supplyLabel != null) ...[
                DetailRow(
                  label: context.tr('about.supply'),
                  value: '${data.supplyLabel} $symbol',
                ),
                const Divider(height: 1),
              ],
              DetailRow(
                label: context.tr('chain.supplyState'),
                value: supplyText,
                valueColor: supplyColor,
              ),
              const Divider(height: 1),
              DetailRow(
                label: context.tr('chain.freeze'),
                value: context.tr(data.regulated ? 'chain.canFreeze' : 'chain.cannotFreeze'),
                valueColor: data.regulated ? tone.danger : tone.success,
              ),
              const Divider(height: 1),
              DetailRow(
                label: context.tr('chain.pause'),
                value: context.tr(data.allowGlobalPause ? 'chain.canPause' : 'chain.cannotPause'),
                valueColor: data.allowGlobalPause ? tone.danger : tone.success,
              ),
              if (holdingPercent != null) ...[
                const Divider(height: 1),
                DetailRow(
                  label: context.tr('chain.holdShare'),
                  value: _shareLabel(holdingPercent!),
                ),
              ],
              if (data.metaObjectId != null) ...[
                const Divider(height: 1),
                CopyableText(value: data.metaObjectId!, label: context.tr('chain.metaObject')),
              ],
              if (data.metaUpdatedAt != null) ...[
                const Divider(height: 1),
                DetailRow(
                  label: context.tr('chain.metaUpdated'),
                  value: formatStamp(data.metaUpdatedAt!),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.shield_outlined, size: 12, color: tone.textFaint),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      context.tr('chain.hint'),
                      style: TextStyle(fontSize: 10.5, height: 1.45, color: tone.textFaint),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  /// 占比文案。
  ///
  /// 小占比不能用固定小数位：245 / 10 亿 = 0.0000245%，写 `0.00%` 是假信息，
  /// 写 `2.45e-5%` 又没人看得懂。这里按量级切换精度，最小给到 3 位有效数字。
  String _shareLabel(double percent) {
    if (percent >= 1) return '${percent.toStringAsFixed(2)}%';
    if (percent >= 0.01) return '${percent.toStringAsFixed(3)}%';
    if (percent >= 0.000001) return '${percent.toStringAsPrecision(3)}%';
    return '< 0.000001%';
  }
}

/// 「市场深度」：DEX 快照里跟这个币有关的字段。
class TokenMarketCard extends StatefulWidget {
  const TokenMarketCard({super.key, required this.profile, this.pools = const [], this.loading = false});

  final TokenProfile profile;

  /// 链上现查到的全部池子（按流动性降序），第一只就是主池。
  ///
  /// 为空时退回快照里那一个池子（`profile.poolId`）。
  final List<CetusPoolInfo> pools;

  /// 资料还在拉：没有数据时不要显示「无池子」，那是在撒谎。
  final bool loading;

  @override
  State<TokenMarketCard> createState() => _TokenMarketCardState();
}

class _TokenMarketCardState extends State<TokenMarketCard> {
  bool _expanded = false;

  TokenProfile get profile => widget.profile;

  bool get isEmpty => profile.poolId == null && profile.liquiditySui == null && widget.pools.isEmpty;

  /// 能成交的池子。干涸的那些不进明细：实测 CETUS 有 13 个池子，其中 9 个
  /// 储备为 0，全列出来只会把真正有用的 4 行冲走。
  List<CetusPoolInfo> get _alive => widget.pools.where((pool) => !pool.isEmpty).toList();

  int get _drained => widget.pools.length - _alive.length;

  /// 合计流动性：所有能成交的池子 SUI 侧储备之和。
  ///
  /// 为什么不直接用主池：用户看到「5.7k」会以为整个币只有这么深，
  /// 实际它可能还有另外两个池子。合计才是「这个币在 Cetus 有多深」。
  double? get _totalLiquidity {
    final alive = _alive;
    if (alive.isEmpty) return profile.liquiditySui;
    return alive.fold<double>(0, (sum, pool) => sum + pool.reserveSui);
  }

  @override
  Widget build(BuildContext context) {
    if (isEmpty && !widget.loading) return const SizedBox.shrink();
    final window = profile.windowLabel;
    final pools = _alive;
    final total = _totalLiquidity;
    final moreThanOne = pools.length > 1;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(
          context.tr('market.title'),
          subtitle: window == null ? null : context.trArgs('market.window', {'window': window}),
        ),
        const SizedBox(height: 10),
        GlassCard(
          radius: AppRadius.md,
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
          child: Column(
            children: [
              if (total != null)
                DetailRow(
                  label: context.tr(moreThanOne ? 'market.totalLiquidity' : 'about.liquidity'),
                  value: '≈ ${TokenProfile.compact(total)} SUI',
                ),
              if (moreThanOne) ...[
                const Divider(height: 1),
                DetailRow(
                  label: context.tr('market.pools'),
                  value: context.trArgs('market.poolsCount', {'n': '${pools.length}'}),
                ),
              ],
              if (_drained > 0) ...[
                const Divider(height: 1),
                DetailRow(
                  label: context.tr('market.drained'),
                  value: context.trArgs('market.drainedCount', {'n': '$_drained'}),
                  valueColor: context.tone.textFaint,
                ),
              ],
              if (profile.volumeSui != null) ...[
                const Divider(height: 1),
                DetailRow(
                  label: context.tr('market.volume'),
                  value: '≈ ${TokenProfile.compact(profile.volumeSui!)} SUI',
                ),
              ],
              if (profile.tradeCount != null) ...[
                const Divider(height: 1),
                DetailRow(
                  label: context.tr('market.trades'),
                  value: context.trArgs('market.tradeCount', {'n': '${profile.tradeCount}'}),
                ),
              ],
              if (profile.activeAddresses != null) ...[
                const Divider(height: 1),
                DetailRow(
                  label: context.tr('market.active'),
                  value: context.trArgs('market.addressCount', {'n': '${profile.activeAddresses}'}),
                ),
              ],
              if (profile.feeBps != null) ...[
                const Divider(height: 1),
                DetailRow(
                  label: context.tr(moreThanOne ? 'market.primaryFee' : 'about.fee'),
                  value: '${(profile.feeBps! / 100).toStringAsFixed(2)}%',
                ),
              ],
              if (profile.poolId != null) ...[
                const Divider(height: 1),
                CopyableText(value: profile.poolId!, label: context.tr(moreThanOne ? 'market.primaryPool' : 'about.pool')),
              ],
              if (profile.snapshotAt != null) ...[
                const Divider(height: 1),
                DetailRow(label: context.tr('about.snapshot'), value: formatStamp(profile.snapshotAt!)),
              ],
              if (moreThanOne) ...[
                const Divider(height: 1),
                // 明细默认收起：主池信息已在上面的行里，展开是给想核对的人看的。
                Padding(
                  padding: const EdgeInsets.only(top: 6, bottom: 2),
                  child: TextButton.icon(
                    onPressed: () => setState(() => _expanded = !_expanded),
                    // padding 不能是 0：会把「收起池子明细」塞满整个胶囊，文字左右各贴边 1px，
                    // 看着像被裁过一截。左右留 18 才是正常按钮的呼吸感。
                    style: TextButton.styleFrom(
                      minimumSize: const Size(0, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      shape: const StadiumBorder(),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    icon: Icon(
                      _expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                      size: 18,
                    ),
                    label: Text(
                      context.tr(_expanded ? 'market.collapsePools' : 'market.expandPools')
                          .replaceAll('{n}', '${pools.length}'),
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                if (_expanded) ...[
                  for (var i = 0; i < pools.length; i++)
                    _poolRow(context, pools[i], primary: i == 0, index: i + 1),
                ],
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        // 口径必须写出来：只算 Cetus 的 SUI 交易对，别让「合计」被当成全链深度。
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline_rounded, size: 13, color: context.tone.textFaint),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  context.tr('market.poolNote'),
                  style: TextStyle(fontSize: 10.5, height: 1.5, color: context.tone.textFaint),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
      ],
    );
  }

  Widget _poolRow(BuildContext context, CetusPoolInfo pool, {required bool primary, required int index}) {
    final tone = context.tone;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('#$index', style: context.mono(10.5, color: tone.textFaint)),
              const SizedBox(width: 6),
              Text(
                pool.isEmpty
                    ? context.tr('market.poolEmpty')
                    : '≈ ${TokenProfile.compact(pool.reserveSui)} SUI',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: pool.isEmpty ? tone.textFaint : tone.text),
              ),
              const SizedBox(width: 8),
              Text(
                '${(pool.feeRate * 100).toStringAsFixed(2)}%',
                style: context.mono(10.5, color: tone.textSoft),
              ),
              if (primary) ...[
                const SizedBox(width: 6),
                Tag(context.tr('market.primaryTag'), color: tone.accent),
              ],
            ],
          ),
          const SizedBox(height: 2),
          // 66 字符的十六进制不截断就顶出屏幕（实测右侧被切掉半行）。
          // 这里省略显示，**长按复制完整地址** —— 要核对的人不靠肉眼读地址。
          GestureDetector(
            onLongPress: () => copyToClipboard(context, pool.poolId, message: context.tr('about.poolCopied')),
            child: Text(
              pool.poolId,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.mono(10.5, color: tone.textFaint),
            ),
          ),
        ],
      ),
    );
  }
}

/// 「风险提示」：只从**已经拿到的字段**推，不引入任何外部评分。
class TokenRiskCard extends StatelessWidget {
  const TokenRiskCard({
    super.key,
    required this.verified,
    this.inspection,
    this.reserveSui,
  });

  final bool verified;
  final CoinInspection? inspection;

  /// 池子 SUI 侧储备；null 表示没有该币的池子（那就不提流动性）。
  final double? reserveSui;

  static const _thinThreshold = 1000.0;

  /// 触发的风险项（中文文案由 l10n 提供）。
  List<String> flags(BuildContext context) {
    final data = inspection;
    final items = <String>[];
    if (data != null) {
      if (data.supplyState == CoinSupplyState.unknown) items.add(context.tr('risk.supplyUnbounded'));
      if (data.regulated) items.add(context.tr('risk.freezable'));
      if (data.allowGlobalPause) items.add(context.tr('risk.pausable'));
    }
    if (!verified) items.add(context.tr('risk.unverified'));
    if (reserveSui != null && reserveSui! < _thinThreshold) items.add(context.tr('risk.thinPool'));
    return items;
  }

  @override
  Widget build(BuildContext context) {
    if (inspection == null && reserveSui == null) return const SizedBox.shrink();
    final tone = context.tone;
    final items = flags(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(context.tr('risk.title')),
        const SizedBox(height: 10),
        GlassCard(
          radius: AppRadius.md,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: items.isEmpty
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.check_circle_outline_rounded, size: 15, color: tone.success),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        context.tr('risk.clean'),
                        style: TextStyle(fontSize: 12, height: 1.5, color: tone.textSoft),
                      ),
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < items.length; i++) ...[
                      if (i > 0) const SizedBox(height: 10),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.warning_amber_rounded, size: 15, color: tone.warning),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              items[i],
                              style: TextStyle(fontSize: 12, height: 1.5, color: tone.textSoft),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
        ),
        const SizedBox(height: 20),
      ],
    );
  }
}

/// `11-14 17:20`：详情页里所有时间戳统一这个口径，避免一处带年份一处不带。
String formatStamp(DateTime at) =>
    '${at.month.toString().padLeft(2, '0')}-${at.day.toString().padLeft(2, '0')} '
    '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';
