import 'package:flutter/material.dart';

import '../core/models.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// 交易列表项。
///
/// `showMethod` 打开后（区块浏览器用）会在标题下方显示 `module::function`，
/// 这是「别人家浏览器」最直观的地方：一眼看出这笔交易在干什么，
/// 而不是笼统的「可编程交易」。
class ActivityTile extends StatelessWidget {
  const ActivityTile({
    super.key,
    required this.item,
    required this.onTap,
    this.selfAddress,
    this.controller,
    this.compact = false,
    this.showMethod = false,
  });
  final ActivityItem item;
  final VoidCallback onTap;
  final String? selfAddress;
  final WalletController? controller;
  final bool compact;
  final bool showMethod;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final summary = item.summaryFor(selfAddress);
    final incoming = summary?.incoming ?? false;
    final isSwap = summary?.isSwap ?? false;
    final sender = item.sender;
    String? receiver;
    for (final change in item.changes) {
      if (change.amount > BigInt.zero) {
        final owner = change.owner.toLowerCase();
        if (owner != sender?.toLowerCase() && owner != selfAddress?.toLowerCase()) {
          receiver = change.owner;
          break;
        }
      }
    }

    final icon = summary == null
        ? (item.moveCalls.isEmpty ? Icons.hub_rounded : Icons.bolt_rounded)
        : isSwap
            ? Icons.swap_horiz_rounded
            : incoming
                ? Icons.arrow_downward_rounded
                : Icons.arrow_upward_rounded;

    final title = summary == null
        ? (item.moveCalls.isEmpty ? item.kindLabel : item.moveCalls.first.action)
        : isSwap
            ? '${context.tr('activity.swap')} ${displaySymbol(summary.coinType)}'
            : '${incoming ? context.tr('activity.received') : context.tr('activity.sent')} ${displaySymbol(summary.coinType)}';

    // 语义色统一走 tone：失败= danger、兑换= accent、收到= down（绿）、发出= 中性。
    // 之前这里直接用 AppColors 常量，浅色主题下和别处的失败色不是同一个红。
    final accent = !item.success
        ? tone.danger
        : isSwap
            ? tone.accent
            : incoming
                ? tone.down
                : tone.textSoft;

    return Padding(
      padding: EdgeInsets.only(bottom: compact ? 6 : AppSpace.tight),
      child: GlassCard(
        onTap: onTap,
        radius: AppRadius.md,
        padding: EdgeInsets.symmetric(horizontal: AppSpace.insetTight, vertical: compact ? 11 : AppSpace.insetTight),
        child: Row(
          children: [
            Container(
              width: compact ? 36 : 40,
              height: compact ? 36 : 40,
              decoration: BoxDecoration(color: accent.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(AppRadius.sm)),
              child: Icon(icon, color: accent, size: compact ? AppControl.iconMd : AppControl.iconLg),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: compact ? 13.5 : 14.5,
                            letterSpacing: -0.2,
                          ),
                        ),
                      ),
                      if (showMethod && item.moveCalls.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Flexible(
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                            decoration: BoxDecoration(
                              color: tone.surfaceAlt,
                              borderRadius: BorderRadius.circular(AppRadius.chip),
                            ),
                            child: Text(
                              item.moveCalls.first.short,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.mono(9.5, weight: FontWeight.w600, color: tone.textSoft),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: AppSpace.hair),
                  if (sender != null)
                    Row(
                      children: [
                        Icon(Icons.north_east_rounded, size: AppControl.iconXs, color: tone.textFaint),
                        const SizedBox(width: 2),
                        Flexible(
                          child: controller != null
                              ? AddressLink(address: sender, controller: controller!, head: 5, tail: 4)
                              : Text(
                                  shortAddress(sender, head: 5, tail: 4),
                                  style: context.mono(10.5, color: tone.textFaint),
                                ),
                        ),
                        if (receiver != null) ...[
                          const SizedBox(width: 4),
                          Icon(Icons.south_west_rounded, size: AppControl.iconXs, color: tone.textFaint),
                          const SizedBox(width: 2),
                          Flexible(
                            child: controller != null
                                ? AddressLink(address: receiver, controller: controller!, head: 5, tail: 4)
                                : Text(
                                    shortAddress(receiver, head: 5, tail: 4),
                                    style: context.mono(10.5, color: tone.textFaint),
                                  ),
                          ),
                        ],
                      ],
                    )
                  else
                    Text(
                      shortAddress(item.digest, head: 8, tail: 6),
                      style: context.mono(10.5, color: tone.textFaint),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            // 右侧金额列必须有宽度上限：长金额 + 系统字号放大时，
            // 无约束的 Text 会把整行撑爆（真机 320dp 上溢出 50+ px）。
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 126),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                if (summary != null)
                  Text(
                    summary.counterpartText ?? summary.amountText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: context.money(
                      compact ? 12.5 : 13.5,
                      weight: FontWeight.w800,
                      color: summary.counterpartText != null
                          ? tone.textSoft
                          : incoming
                              ? tone.down
                              : tone.text,
                    ),
                  )
                else
                  StatusPill(label: item.success ? context.tr('activity.success') : context.tr('activity.failed'), success: item.success),
                const SizedBox(height: AppSpace.hair),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (summary != null) ...[
                      StatusPill(
                        label: item.success ? context.tr('activity.success') : context.tr('activity.failed'),
                        success: item.success,
                      ),
                      const SizedBox(width: 5),
                    ],
                    Flexible(
                      child: Text(
                        formatTime(item.timestamp, locale: context.langCode),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.figure(10.5, color: tone.textFaint),
                      ),
                    ),
                  ],
                ),
              ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
