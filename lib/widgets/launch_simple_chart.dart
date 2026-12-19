import 'package:flutter/material.dart';

import '../core/launchpad_currency.dart';
import '../core/launchpad_models.dart';
import '../core/price_history.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'price_chart.dart';

/// 打狗详情页的简易价格图。
///
/// 为什么不用专业 K 线图：链上快照每个周期只有几十根蜡烛，1s/30s/4H/1D
/// 根本没有数据 —— 专业图的平移/缩放/指标在 19 根蜡烛上没有意义，用户
/// 切一个没数据的周期就是一片空白，手势再花哨也救不回来。这版和资产
/// 详情页同一套曲线交互（拖动读数、自动降采样、入场动画），数据来自
/// 链上 K 线快照与实时成交合并后的蜡烛，周期条只显示真有数据的档位。
///
/// 计价：SUI/USD 报价可用时按 USD 画（随全局法币换算）；拿不到报价时
/// 直接画链上原生 SUI 价，并在卡上标「SUI 计价」—— 绝不冒充美元。
class LaunchSimpleChart extends StatefulWidget {
  const LaunchSimpleChart({
    super.key,
    required this.candlesByRange,
    this.initialRange,
    this.height = 200,
    this.title,
  });

  /// 各周期 K 线（链上成交聚合 + 实时增量合并后的投影）。
  final Map<LaunchChartRange, List<LaunchCandle>> candlesByRange;

  /// 进入页面时选中的周期；不在可用档位里就取第一个有数据的。
  final LaunchChartRange? initialRange;

  /// 绘图区高度。
  final double height;

  /// 卡片左上角的小标题（币名）。
  final String? title;

  @override
  State<LaunchSimpleChart> createState() => _LaunchSimpleChartState();
}

class _LaunchSimpleChartState extends State<LaunchSimpleChart> {
  LaunchChartRange? _range;

  /// SUI/USD 报价到位时重建（首次打开页面时报价往往还没回来）。
  void Function()? _currencyListener;

  @override
  void initState() {
    super.initState();
    _currencyListener = () {
      if (mounted) setState(() {});
    };
    LaunchpadCurrency.instance.addListener(_currencyListener!);
    _range = widget.initialRange;
  }

  @override
  void didUpdateWidget(covariant LaunchSimpleChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.candlesByRange, widget.candlesByRange)) {
      // 数据刷新后当前档位可能没数据了（回填失败只剩快照），跟手切换。
      if (_range == null || !_available.contains(_range)) {
        _range = widget.initialRange ?? _available.firstOrNull;
      }
    }
    if (widget.initialRange != oldWidget.initialRange &&
        _available.contains(widget.initialRange)) {
      _range = widget.initialRange;
    }
  }

  @override
  void dispose() {
    if (_currencyListener != null) {
      LaunchpadCurrency.instance.removeListener(_currencyListener!);
    }
    super.dispose();
  }

  /// 真有数据的周期（≥2 个点才能连线）。按周期从短到长排。
  List<LaunchChartRange> get _available {
    final out = <LaunchChartRange>[];
    for (final r in LaunchChartRange.values) {
      if ((widget.candlesByRange[r] ?? const []).length >= 2) out.add(r);
    }
    return out;
  }

  PriceSeries? _seriesFor(LaunchChartRange r) {
    final candles = widget.candlesByRange[r] ?? const <LaunchCandle>[];
    if (candles.length < 2) return null;
    final usd = LaunchpadCurrency.instance.suiUsd;
    return PriceSeries(
      points: [
        for (final c in candles)
          PricePoint(c.time, usd == null ? c.close : c.close * usd,
              volume: c.volume),
      ],
      // 时间轴格式：分钟级用 HH:MM，日线用 月/日。`ChartRange` 只参与
      // 刻度格式化，与数据来源（链上聚合）无关。
      range: r.stepSeconds >= 86400 ? ChartRange.w1 : ChartRange.h1,
      source: 'onchain',
    );
  }

  /// SUI 计价模式的数值格式（Y 轴刻度 + 拖动读数共用）。
  String _suiLabel(double v) {
    if (v >= 1000) return v.toStringAsFixed(0);
    if (v >= 1) return v.toStringAsFixed(v >= 100 ? 2 : 4);
    if (v >= 0.01) return v.toStringAsFixed(4);
    if (v == 0) return '0';
    return v.toStringAsPrecision(3);
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final available = _available;
    final usd = LaunchpadCurrency.instance.suiUsd;

    Widget body;
    if (available.isEmpty) {
      body = SizedBox(
        height: widget.height,
        child: Center(
          child: Text(
            context.tr('launch.simpleChart.empty'),
            style: AppType.micro.copyWith(color: tone.textFaint),
          ),
        ),
      );
    } else {
      _range ??= widget.initialRange ?? available.first;
      if (!available.contains(_range)) _range = available.first;
      final series = _seriesFor(_range!);
      body = SizedBox(
        height: widget.height,
        child: series == null
            ? Center(
                child: Text(context.tr('launch.simpleChart.empty'),
                    style: AppType.micro.copyWith(color: tone.textFaint)))
            : PriceChart(
                series: series,
                height: widget.height,
                valueLabel: usd == null ? _suiLabel : null,
              ),
      );
    }

    final series = available.isEmpty ? null : _seriesFor(_range ?? available.first);
    final change = series?.changePercent ?? 0;
    final up = change >= 0;
    final color = up ? tone.up : tone.down;

    // 最后一根蜡烛离现在不到 1.5 个周期就当作「实时」：实时成交并入后
    // 最后一根会一直被更新，这是「数据活着」最直接的证据。
    final lastCandle = available.isEmpty
        ? null
        : (widget.candlesByRange[_range ?? available.first] ?? const []).lastOrNull;
    final fresh = lastCandle != null &&
        DateTime.now().difference(lastCandle.time).inSeconds <
            (_range?.stepSeconds ?? 60) * 2;

    return Container(
      padding: const EdgeInsets.fromLTRB(AppSpace.inset, 12, 12, 10),
      decoration: BoxDecoration(
        color: tone.surface,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: tone.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LayoutBuilder(builder: (context, header) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              widget.title ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppType.micro.copyWith(color: tone.textSoft),
                            ),
                          ),
                          if (usd == null && available.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 1),
                              decoration: BoxDecoration(
                                color: tone.surfaceAlt,
                                borderRadius:
                                    BorderRadius.circular(AppRadius.micro),
                              ),
                              child: Text(
                                context.tr('launch.simpleChart.suiUnit'),
                                style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: tone.textFaint),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 2),
                      // Wrap 而不是 Row：320dp + 1.3x 字号下周期条占掉一半宽，
                      // 剩下的放不下「涨跌% + 实时」时自动折行，不会撑出红条。
                      Wrap(
                        spacing: 8,
                        runSpacing: 2,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (series != null) ...[
                            Icon(
                              up
                                  ? Icons.trending_up_rounded
                                  : Icons.trending_down_rounded,
                              size: AppControl.iconSm,
                              color: color,
                            ),
                            const SizedBox(width: 3),
                            Text(
                              '${up ? '+' : ''}${change.toStringAsFixed(2)}%',
                              style: context.figure(12,
                                  weight: FontWeight.w800, color: color),
                            ),
                          ],
                          if (fresh) ...[
                            const SizedBox(width: 8),
                            Container(
                              width: 5,
                              height: 5,
                              decoration: BoxDecoration(
                                  color: tone.up, shape: BoxShape.circle),
                            ),
                            const SizedBox(width: 3),
                            Text(
                              context.tr('launch.card.live'),
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.3,
                                color: tone.up,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                if (available.isNotEmpty)
                  ConstrainedBox(
                    constraints:
                        BoxConstraints(maxWidth: header.maxWidth * 0.54),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: _RangeChips(
                        ranges: available,
                        value: _range ?? available.first,
                        onChanged: (r) => setState(() => _range = r),
                      ),
                    ),
                  ),
              ],
            );
          }),
          const SizedBox(height: 6),
          body,
        ],
      ),
    );
  }
}

/// 周期选择条：只列出真有数据的档位，样式与资产页 [RangeSelector] 一致。
class _RangeChips extends StatelessWidget {
  const _RangeChips({
    required this.ranges,
    required this.value,
    required this.onChanged,
  });

  final List<LaunchChartRange> ranges;
  final LaunchChartRange value;
  final ValueChanged<LaunchChartRange> onChanged;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: tone.surfaceAlt,
        borderRadius: BorderRadius.circular(AppRadius.xs),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final range in ranges)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(range),
              child: AnimatedContainer(
                duration: AppMotion.fast,
                curve: AppMotion.standard,
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: range == value ? tone.surface : Colors.transparent,
                  borderRadius: BorderRadius.circular(AppRadius.micro),
                  boxShadow: range == value
                      ? [
                          BoxShadow(
                              color: Colors.black
                                  .withValues(alpha: tone.isDark ? 0.30 : 0.06),
                              blurRadius: 6,
                              offset: const Offset(0, 1))
                        ]
                      : null,
                ),
                child: Text(
                  range.label,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: range == value
                        ? FontWeight.w800
                        : FontWeight.w600,
                    color: range == value ? tone.text : tone.textFaint,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
