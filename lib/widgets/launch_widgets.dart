/// 打狗平台共用视觉组件。
///
/// 全部走 Mizu 设计系统（context.tone / AppSpace / AppRadius / AppType），
/// 不写死颜色，深浅两套主题自然一致。涨红跌绿沿用 tone.up / tone.down。
library;

import 'package:flutter/material.dart';

import '../core/launchpad_currency.dart';
import '../core/launchpad_models.dart';
import '../core/price_notation.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'subscript_price.dart';

/// 价格展示：小额自动走小数角标（`0.0₅8086 SUI`），法币 / 大额走纯文本。
///
/// 为什么不能在 `LaunchpadCurrency.format` 里直接拼字符串：
/// 下标要**真的排成下标**（缩字号 + 下移基线），而字符串只能塞 Unicode
/// 码位 `₀–₉` —— Noto Sans SC / Noto Sans CJK 全系都没有这几个字形，
/// 渲染出来是一排豆腐块（这不是猜测，已经量过 cmap）。所以「用不用下标」
/// 必须在 widget 层决定，压成一个 String 就必然二选一地出错。
class LaunchPriceText extends StatelessWidget {
  const LaunchPriceText(
    this.suiAmount, {
    super.key,
    this.style,
    this.digits = 4,
    this.maxLines = 1,
    this.textAlign,
    this.showSymbol = true,
  });

  final double suiAmount;
  final TextStyle? style;

  /// 有效数字位数（只对下标记法生效）。
  final int digits;
  final int? maxLines;
  final TextAlign? textAlign;
  final bool showSymbol;

  @override
  Widget build(BuildContext context) {
    final cur = LaunchpadCurrency.instance;
    final base = style ?? DefaultTextStyle.of(context).style;
    // 法币：换算后是普通小数（`$0.0123`），不存在角标问题。
    if (cur.effectiveUnit == LaunchPriceUnit.fiat && cur.suiUsd != null) {
      return Text(
        cur.format(suiAmount, withSymbol: showSymbol),
        style: base,
        maxLines: maxLines,
        textAlign: textAlign,
        overflow: TextOverflow.ellipsis,
      );
    }
    if (suiAmount != 0 && suiAmount.abs() < 0.0001) {
      return PriceText(
        suiAmount,
        style: base,
        digits: digits,
        suffix: showSymbol ? ' SUI' : null,
        textAlign: textAlign ?? TextAlign.left,
      );
    }
    return Text(
      cur.format(suiAmount, withSymbol: showSymbol),
      style: base,
      maxLines: maxLines,
      textAlign: textAlign,
      overflow: TextOverflow.ellipsis,
    );
  }
}

/// 数值格式化（SUI）。发射台代币单价极小，需要自适应小数位。
String formatSui(double v, {int maxDecimals = 4}) {
  if (v == 0) return '0';
  if (v >= 1000) return v.toStringAsFixed(2);
  if (v >= 1) return v.toStringAsFixed(maxDecimals);
  // 极小价格：保留有效数字而不是一律 4 位小数（否则全是 0.0000）。
  // < 1e-4 走小数角标（`0.0₅8086`）—— 这套码位靠主题里的
  // MizuSubscript fallback 兜字形，不会出豆腐块。
  if (v >= 0.0001) return v.toStringAsFixed(6);
  return PriceNotation.of(v, significantDigits: 4).plain;
}

String formatCompactSui(double v) {
  if (v >= 1e9) return '${(v / 1e9).toStringAsFixed(2)}B';
  if (v >= 1e6) return '${(v / 1e6).toStringAsFixed(2)}M';
  if (v >= 1e3) return '${(v / 1e3).toStringAsFixed(1)}K';
  return formatSui(v);
}

String formatSuiAmount(BigInt mist) => formatCompactSui(mist.toDouble() / 1e9);

/// 时间「x 分钟前 / x 小时前」。
String ago(BuildContext context, DateTime time) {
  final diff = DateTime.now().difference(time);
  final zh = context.langCode == 'zh';
  if (diff.inMinutes < 1) return zh ? '刚刚' : 'just now';
  if (diff.inMinutes < 60) return zh ? '${diff.inMinutes} 分钟前' : '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return zh ? '${diff.inHours} 小时前' : '${diff.inHours}h ago';
  return zh ? '${diff.inDays} 天前' : '${diff.inDays}d ago';
}

/// 阶段徽章。
class LaunchStagePill extends StatelessWidget {
  const LaunchStagePill(this.stage, {super.key, this.compact = false});
  final LaunchStage stage;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final (String label, Color color, IconData icon) = switch (stage) {
      LaunchStage.fresh => (
          context.tr('launch.tab.fresh'),
          tone.accent,
          Icons.auto_awesome_rounded,
        ),
      LaunchStage.nearlyFull => (
          context.tr('launch.tab.nearly'),
          tone.warning,
          Icons.local_fire_department_rounded,
        ),
      LaunchStage.migrated => (
          context.tr('launch.tab.migrated'),
          tone.success,
          Icons.verified_rounded,
        ),
    };
    // 320dp + 1.3x 字号下，币卡片名称列被右侧市值挤到极窄，
    // Wrap 留给这个徽标的宽度可能只剩十几 px —— 连图标都放不下。
    // 用 FittedBox 按需整体缩小（scaleDown 只在装不下时生效），
    // 保证任何视口都不出现黄色溢出条纹。
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerLeft,
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.13),
          borderRadius: BorderRadius.circular(AppRadius.chip),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: AppControl.iconXs, color: color),
            const SizedBox(width: 3),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.badge.copyWith(color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 曲线进度条。
///
/// 「即将打满」段用警告色渐变，已毕业用成功色，视觉上和分区一致。
class CurveProgress extends StatelessWidget {
  const CurveProgress({
    super.key,
    required this.progress,
    this.height = 7,
    this.showLabel = true,
  });

  final double progress;
  final double height;
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final p = progress.clamp(0.0, 1.0);
    final color = p >= 1.0
        ? tone.success
        : p >= kNearlyFullThreshold
            ? tone.warning
            : tone.accent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showLabel)
          Padding(
            padding: const EdgeInsets.only(bottom: 5),
            child: Row(
              children: [
                Text(
                  context.tr('launch.card.progress'),
                  style: AppType.micro.copyWith(color: tone.textFaint),
                ),
                const Spacer(),
                Text(
                  '${(p * 100).toStringAsFixed(1)}%',
                  style: context.figure(11, weight: FontWeight.w800, color: color),
                ),
              ],
            ),
          ),
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.micro),
          child: LinearProgressIndicator(
            value: p,
            minHeight: height,
            backgroundColor: tone.surfaceHigh,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}

/// 涨跌百分比（红涨绿跌，跟随行情偏好）。
class LaunchChange extends StatelessWidget {
  const LaunchChange(this.change, {super.key, this.fontSize = 12});
  final double change;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    // -0.004 四舍五入后是 `-0.0%`，负号配零值看着像 bug；先归一到 0。
    final v = change.abs() < 0.05 ? 0.0 : change;
    final up = v >= 0;
    final color = up ? context.tone.up : context.tone.down;
    return Text(
      '${v > 0 ? '+' : ''}${v.toStringAsFixed(1)}%',
      style: context.figure(fontSize, weight: FontWeight.w800, color: color),
    );
  }
}

/// 社交链接图标行。X（原 Twitter）用新标识，不再用小鸟。
class SocialRow extends StatelessWidget {
  const SocialRow(this.socials, {super.key, this.size = 15});
  final LaunchSocials socials;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (socials.isEmpty) return const SizedBox.shrink();
    final tone = context.tone;
    final items = <(IconData, String, String?)>[
      (Icons.close_rounded, 'X', socials.x),
      (Icons.send_rounded, 'TG', socials.telegram),
      (Icons.language_rounded, 'Web', socials.website),
      (Icons.forum_rounded, 'DC', socials.discord),
    ];
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final it in items)
          if (it.$3 != null && it.$3!.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 5),
              child: Tooltip(
                message: it.$2,
                child: Container(
                  width: size + 8,
                  height: size + 8,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: tone.surfaceHigh,
                    borderRadius: BorderRadius.circular(AppRadius.chip),
                  ),
                  child: it.$2 == 'X'
                      ? Text('𝕏', style: TextStyle(fontSize: size - 1, color: tone.textSoft, fontWeight: FontWeight.w700))
                      : Icon(it.$1, size: size - 2, color: tone.textSoft),
                ),
              ),
            ),
      ],
    );
  }
}

/// 小标签（高波动 / 返佣 / 持币分红 / Dev 已卖 …）。
class LaunchTag extends StatelessWidget {
  const LaunchTag(this.label, {super.key, required this.color, this.icon});
  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(AppRadius.chip),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: AppControl.iconXs - 2, color: color),
              const SizedBox(width: 3),
            ],
            Text(label, style: AppType.badge.copyWith(color: color)),
          ],
        ),
      );
}

/// 演示数据的「币 Logo」：用代号首字 + 确定性渐变。
/// 真实数据用 Walrus blob ID 取图，这里离线也能看。
class LaunchLogo extends StatelessWidget {
  const LaunchLogo({super.key, required this.symbol, required this.seed, this.size = 44});
  final String symbol;
  final int seed;
  final double size;

  static const _palettes = [
    [Color(0xFF4DA2FF), Color(0xFF8B7CFF)],
    [Color(0xFF4FE3C1), Color(0xFF1F9E8A)],
    [Color(0xFFF5A524), Color(0xFFF04A5C)],
    [Color(0xFF8B7CFF), Color(0xFF4DA2FF)],
    [Color(0xFF16B981), Color(0xFF4FE3C1)],
    [Color(0xFFF04A5C), Color(0xFFB26A00)],
  ];

  @override
  Widget build(BuildContext context) {
    final p = _palettes[seed.abs() % _palettes.length];
    final letter = symbol.isEmpty ? '?' : symbol.substring(0, 1).toUpperCase();
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: p),
        borderRadius: BorderRadius.circular(AppRadius.sm + 2),
        boxShadow: [
          BoxShadow(color: p[0].withValues(alpha: 0.28), blurRadius: 10, offset: const Offset(0, 3)),
        ],
      ),
      child: Text(
        letter,
        style: TextStyle(
          fontSize: size * 0.42,
          fontWeight: FontWeight.w900,
          color: Colors.white,
          height: 1,
        ),
      ),
    );
  }
}

/// 价格面积图（CustomPainter，离线可画）。
class LaunchPriceChart extends StatelessWidget {
  const LaunchPriceChart({
    super.key,
    required this.points,
    required this.up,
    this.height = 120,
  });

  final List<(int, double)> points;
  final bool up;
  final double height;

  @override
  Widget build(BuildContext context) {
    if (points.length < 2) {
      return SizedBox(height: height, child: const Center(child: Text('—')));
    }
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(painter: _AreaPainter(points: points, up: up, tone: context.tone)),
    );
  }
}

class _AreaPainter extends CustomPainter {
  const _AreaPainter({required this.points, required this.up, required this.tone});
  final List<(int, double)> points;
  final bool up;
  final Tone tone;

  @override
  void paint(Canvas canvas, Size size) {
    double lo = points.first.$2;
    double hi = lo;
    for (final p in points) {
      if (p.$2 < lo) lo = p.$2;
      if (p.$2 > hi) hi = p.$2;
    }
    final span = (hi - lo).abs() < 1e-12 ? 1.0 : hi - lo;
    final dx = size.width / (points.length - 1);
    final path = Path();
    final fill = Path();
    final offsets = <Offset>[];
    for (var i = 0; i < points.length; i++) {
      final x = i * dx;
      final y = size.height - 8 - ((points[i].$2 - lo) / span) * (size.height - 20);
      offsets.add(Offset(x, y));
    }
    path.moveTo(offsets.first.dx, offsets.first.dy);
    for (var i = 1; i < offsets.length; i++) {
      final prev = offsets[i - 1];
      final cur = offsets[i];
      path.cubicTo(
        (prev.dx + cur.dx) / 2, prev.dy,
        (prev.dx + cur.dx) / 2, cur.dy,
        cur.dx, cur.dy,
      );
    }
    fill.addPath(path, Offset.zero);
    fill.lineTo(size.width, size.height);
    fill.lineTo(0, size.height);
    fill.close();

    final color = up ? tone.up : tone.down;
    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [color.withValues(alpha: 0.26), color.withValues(alpha: 0.0)],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(fill, fillPaint);
    canvas.drawPath(
      path,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
    // 网格线
    final grid = Paint()
      ..color = tone.line.withValues(alpha: 0.6)
      ..strokeWidth = 1;
    for (var i = 1; i <= 3; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
  }

  @override
  bool shouldRepaint(covariant _AreaPainter old) =>
      old.up != up || old.points.length != points.length || old.tone.isDark != tone.isDark;
}

/// 安全属性格（✔ / ✖ 网格）。
class SafetyGridItem extends StatelessWidget {
  const SafetyGridItem({
    super.key,
    required this.label,
    required this.on,
    required this.icon,
  });
  final String label;
  final bool on;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final color = on ? tone.success : tone.textFaint;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: tone.surfaceHigh,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: tone.border),
      ),
      child: Row(
        children: [
          Icon(icon, size: 15, color: color),
          const SizedBox(width: 7),
          Expanded(
            child: Text(label, style: AppType.micro.copyWith(color: tone.text), maxLines: 2),
          ),
          Icon(
            on ? Icons.check_circle_rounded : Icons.remove_circle_outline_rounded,
            size: 15,
            color: color,
          ),
        ],
      ),
    );
  }
}

/// 分区统计头（三个 Tab 共用）。
class LaunchStatStrip extends StatelessWidget {
  const LaunchStatStrip({
    super.key,
    required this.coins,
    required this.volume,
    required this.graduated,
  });
  final int coins;
  final String volume;
  final int graduated;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final items = [
      (context.tr('launch.stat.coins'), '$coins', Icons.rocket_launch_outlined),
      (context.tr('launch.stat.volume'), volume, Icons.bar_chart_rounded),
      (context.tr('launch.stat.graduated'), '$graduated', Icons.verified_outlined),
    ];
    return Row(
      children: [
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(width: AppSpace.tight),
          Expanded(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 11),
              decoration: BoxDecoration(
                color: tone.surface,
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: tone.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(items[i].$3, size: 12, color: tone.accent),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          items[i].$1,
                          style: AppType.micro.copyWith(color: tone.textFaint),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    items[i].$2,
                    style: context.figure(16, weight: FontWeight.w800, color: tone.text),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
