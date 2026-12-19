import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/suins_pricing.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'dapp_screen.dart';

/// 注册 .sui 域名。
///
/// 这个页面的定位很明确：**把链上事实查清楚，付款交给官方页面**。
///
/// 为什么不做「应用内一键注册」见 `core/suins_pricing.dart` 顶部注释：
/// SuiNS 走 PaymentIntent → Receipt 两阶段付款，金额必须在构造交易时精确，
/// 差一个 MIST 就 abort 且 gas 不退。钱包这边能保证「报价 = 官方报价」，
/// 但不能保证「猜的金额 = 合约要的金额」，所以不拿用户的钱去试。
class DomainRegisterScreen extends StatefulWidget {
  const DomainRegisterScreen({
    super.key,
    required this.controller,
    this.initialQuery,
    this.renew = false,
  });

  final WalletController controller;
  final String? initialQuery;

  /// 续费模式：名字当然「已被占用」（是你自己的），所以这里不把 taken
  /// 当成坏消息，而是照常报价。
  final bool renew;

  @override
  State<DomainRegisterScreen> createState() => _DomainRegisterScreenState();
}

class _DomainRegisterScreenState extends State<DomainRegisterScreen> {
  late final TextEditingController _input = TextEditingController(text: widget.initialQuery ?? '');
  Timer? _debounce;

  SuiNsQuote? quote;
  bool checking = false;
  int years = 1;
  String? error;

  String get _network => widget.controller.network;

  /// 能不能进入「选年限 + 看价格」这一步。
  bool get _canBuy =>
      quote != null &&
      (quote!.available || (widget.renew && quote!.status == SuiNsQuoteStatus.taken));

  @override
  void initState() {
    super.initState();
    if ((widget.initialQuery ?? '').trim().isNotEmpty) _schedule();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _input.dispose();
    super.dispose();
  }

  void _schedule() {
    _debounce?.cancel();
    final text = _input.text.trim();
    if (text.isEmpty) {
      setState(() {
        quote = null;
        checking = false;
        error = null;
      });
      return;
    }
    setState(() {
      checking = true;
      error = null;
    });
    // 450ms：比解析页(420ms)略长一点，因为这个动作会同时打两个接口
    // （定价表 + 名字记录），边打字边发会更慢。
    _debounce = Timer(const Duration(milliseconds: 450), _check);
  }

  Future<void> _check() async {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    try {
      final result = await SuiNsPricing.quote(text, years: years, network: _network);
      if (!mounted || _input.text.trim() != text) return;
      setState(() {
        quote = result;
        checking = false;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        checking = false;
        error = exception.toString();
      });
    }
  }

  Future<void> _openSuins() async {
    final name = quote?.name ?? _input.text.trim();
    if (name.isNotEmpty) {
      await Clipboard.setData(ClipboardData(text: name));
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(context.tr('domain.reg.copied'))));
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DappWebView(controller: widget.controller, initialUrl: 'https://suins.io'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr(widget.renew ? 'domain.renew.title' : 'domain.reg.title'))),
      body: AppBackground(
        child: SafeArea(
          top: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(AppSpace.page, 8, AppSpace.page, 32),
            children: [
              Text(
                context.tr(widget.renew ? 'domain.renew.lead' : 'domain.reg.lead'),
                style: TextStyle(fontSize: 12, height: 1.55, color: tone.textFaint),
              ),
              const SizedBox(height: 16),
              _inputCard(context),
              const SizedBox(height: 14),
              if (checking)
                _statusCard(
                  context,
                  icon: Icons.hourglass_top_rounded,
                  color: tone.textFaint,
                  title: context.tr('domain.reg.checking'),
                )
              else if (error != null)
                _statusCard(
                  context,
                  icon: Icons.cloud_off_rounded,
                  color: tone.warning,
                  title: context.tr('domain.loadFailed'),
                  trailing: TextButton(onPressed: _check, child: Text(context.tr('common.retry'))),
                )
              else if (quote != null) ...[
                _resultCard(context, quote!),
                if (_canBuy) ...[
                  const SizedBox(height: 14),
                  _yearsCard(context),
                  const SizedBox(height: 14),
                  _priceCard(context, quote!),
                ],
              ],
              const SizedBox(height: 18),
              _whyCard(context),
            ],
          ),
        ),
      ),
      bottomNavigationBar: _canBuy
          ? SafeArea(
              minimum: EdgeInsets.fromLTRB(AppSpace.page, 8, AppSpace.page, 14),
              child: FilledButton.icon(
                onPressed: _openSuins,
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: Text(context.tr(widget.renew ? 'domain.renew.open' : 'domain.reg.openSuins')),
                style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 52)),
              ),
            )
          : null,
    );
  }

  // ── 输入 ──────────────────────────────────────────────────────────
  Widget _inputCard(BuildContext context) {
    final tone = context.tone;
    return GlassCard(
      radius: AppRadius.lg,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.tr('domain.reg.label'), style: AppType.micro.copyWith(color: tone.textFaint)),
          const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _input,
                  autocorrect: false,
                  textInputAction: TextInputAction.done,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, letterSpacing: -0.4),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: context.tr('domain.reg.placeholder'),
                    hintStyle: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                      color: tone.textFaint.withValues(alpha: 0.55),
                    ),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(vertical: 6),
                  ),
                  onChanged: (_) => _schedule(),
                  onSubmitted: (_) => _check(),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 9, left: 4),
                child: Text(
                  '.sui',
                  style: context.mono(17, weight: FontWeight.w700, color: tone.textFaint),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── 结果 ──────────────────────────────────────────────────────────
  Widget _resultCard(BuildContext context, SuiNsQuote q) {
    final tone = context.tone;
    switch (q.status) {
      case SuiNsQuoteStatus.available:
        return _statusCard(
          context,
          icon: Icons.check_circle_rounded,
          color: tone.up,
          title: '${q.name} · ${context.tr('domain.reg.available')}',
          subtitle: context.tr('domain.reg.availableHint'),
        );
      case SuiNsQuoteStatus.reclaimable:
        return _statusCard(
          context,
          icon: Icons.history_rounded,
          color: tone.warning,
          title: '${q.name} · ${context.tr('domain.reg.reclaimable')}',
          subtitle: q.expiresAt == null
              ? context.tr('domain.reg.reclaimableHint')
              : '${context.tr('domain.reg.reclaimableHint')}\n${context.tr('domain.expireAt')}: ${_date(q.expiresAt!)}',
        );
      case SuiNsQuoteStatus.taken:
        if (widget.renew) {
          // 续费时「已被占用」是正常状态：这枚域名本来就是你自己的。
          return _statusCard(
            context,
            icon: Icons.autorenew_rounded,
            color: AppColors.suiBlue,
            title: '${q.name} · ${q.expiresAt == null ? context.tr('domain.reg.taken') : _date(q.expiresAt!)}',
            subtitle: context.tr('domain.renew.hint'),
          );
        }
        return _statusCard(
          context,
          icon: Icons.lock_rounded,
          color: tone.danger,
          title: '${q.name} · ${context.tr('domain.reg.taken')}',
          subtitle: [
            if (q.holder != null) '${context.tr('domain.holder')}: ${shortAddress(q.holder, head: 8, tail: 6)}',
            if (q.expiresAt != null) '${context.tr('domain.expireAt')}: ${_date(q.expiresAt!)}',
          ].join('\n'),
        );
      case SuiNsQuoteStatus.unsupported:
        return _statusCard(
          context,
          icon: Icons.account_tree_outlined,
          color: tone.warning,
          title: context.tr('domain.reg.subUnsupported'),
          subtitle: context.tr('domain.reg.subHint'),
        );
      case SuiNsQuoteStatus.invalid:
        return _statusCard(
          context,
          icon: Icons.error_outline_rounded,
          color: tone.danger,
          title: context.tr('domain.reg.invalid'),
          subtitle: context.tr('domain.reg.invalidHint'),
        );
      case SuiNsQuoteStatus.unknown:
        return _statusCard(
          context,
          icon: Icons.cloud_off_rounded,
          color: tone.warning,
          title: context.tr('domain.loadFailed'),
          trailing: TextButton(onPressed: _check, child: Text(context.tr('common.retry'))),
        );
    }
  }

  Widget _statusCard(
    BuildContext context, {
    required IconData icon,
    required Color color,
    required String title,
    String? subtitle,
    Widget? trailing,
  }) {
    final tone = context.tone;
    return GlassCard(
      radius: AppRadius.lg,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: tone.text),
                ),
                if (subtitle != null && subtitle.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    subtitle,
                    style: context.mono(11.5, color: tone.textFaint, height: 1.55),
                  ),
                ],
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }

  // ── 年数 ──────────────────────────────────────────────────────────
  Widget _yearsCard(BuildContext context) {
    final tone = context.tone;
    return GlassCard(
      radius: AppRadius.lg,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.tr(widget.renew ? 'domain.renew.years' : 'domain.reg.years'),
            style: AppType.micro.copyWith(color: tone.textFaint),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            children: [
              for (final y in const [1, 2, 3, 5])
                ChoiceChip(
                  label: Text('$y ${context.tr('domain.reg.yearUnit')}'),
                  selected: years == y,
                  onSelected: (_) => setState(() {
                    years = y;
                    _check();
                  }),
                ),
            ],
          ),
        ],
      ),
    );
  }

  // ── 价格 ──────────────────────────────────────────────────────────
  Widget _priceCard(BuildContext context, SuiNsQuote q) {
    final tone = context.tone;
    final perYear = q.suiPerYear;
    final total = q.totalSui;
    return GlassCard(
      radius: AppRadius.lg,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (perYear == null)
            Text(context.tr('domain.reg.priceUnknown'), style: TextStyle(fontSize: 12.5, color: tone.textFaint))
          else ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  _sui(total ?? perYear),
                  style: context.figure(26, weight: FontWeight.w900, color: tone.text),
                ),
                Padding(
                  padding: const EdgeInsets.only(bottom: 4, left: 6),
                  child: Text(
                    'SUI · $years ${context.tr('domain.reg.yearUnit')}',
                    style: TextStyle(fontSize: 12, color: tone.textFaint),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            // 1 年时「合计」和「每年」是同一个数，写两遍纯属噪点；
            // 多年才补一行算式，让价格怎么来的能对得上。
            if (years > 1)
              Text(
                '${_sui(perYear)} SUI ${context.tr('domain.reg.perYear')} × $years ${context.tr('domain.reg.yearUnit')}',
                style: context.mono(11.5, color: tone.textSoft),
              ),
          ],
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
            decoration: BoxDecoration(
              color: tone.surfaceAlt.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Text(
              widget.renew ? context.tr('domain.renew.priceNote') : context.tr('domain.reg.priceTable'),
              style: TextStyle(fontSize: 11, height: 1.6, color: tone.textFaint),
            ),
          ),
        ],
      ),
    );
  }

  Widget _whyCard(BuildContext context) {
    final tone = context.tone;
    return GlassCard(
      radius: AppRadius.lg,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline_rounded, size: 17, color: tone.textFaint),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              context.tr('domain.reg.whyBrowser'),
              style: TextStyle(fontSize: 11, height: 1.65, color: tone.textFaint),
            ),
          ),
        ],
      ),
    );
  }

  static String _sui(double v) {
    if (v >= 1) {
      final s = v.toStringAsFixed(4);
      return s.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    }
    // 0.01 / 0.1 这类短价：最多到小数点后 6 位，去掉尾零。
    var s = v.toStringAsFixed(6);
    s = s.replaceFirst(RegExp(r'0+$'), '');
    if (s.endsWith('.')) s = s.substring(0, s.length - 1);
    return s;
  }

  static String _date(DateTime t) {
    final local = t.toLocal();
    return '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
  }
}
