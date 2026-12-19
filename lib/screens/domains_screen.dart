import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/suins_domain.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'domain_detail_screen.dart';
import 'domain_register_screen.dart';

/// 「我的域名」页：SuiNS 域名的唯一入口。
///
/// 和 NFT 并列放在钱包主分段条里，是因为**域名在链上就是一枚 NFT**
/// （`SuinsRegistration`）。这一页只做域名该有的事：看解析地址、设主域名、
/// 转让；普通 NFT 的图片浏览仍在 NFT 页。
class DomainsScreen extends StatefulWidget {
  const DomainsScreen({
    super.key,
    required this.controller,
    this.embedded = false,
    this.address,
  });

  /// 指定要查询的地址；不传就用当前钱包地址（预览/测试时可注入）。
  final String? address;

  /// 首页内嵌时为 false 才画 AppBar；从别处 push 进来时为 true。
  final bool embedded;

  final WalletController controller;

  @override
  State<DomainsScreen> createState() => _DomainsScreenState();
}

class _DomainsScreenState extends State<DomainsScreen> {
  List<SuiNsDomain> domains = const [];
  bool loading = true;
  String? error;

  String get _network => widget.controller.network;
  String? get _address => widget.address ?? widget.controller.address;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load({bool force = false}) async {
    final address = _address;
    if (address == null) {
      setState(() {
        loading = false;
        domains = const [];
      });
      return;
    }
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final list = await SuiNsRegistry.ownedBy(address, network: _network, forceRefresh: force);
      if (!mounted) return;
      setState(() {
        domains = list;
        loading = false;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        error = exception.toString();
        loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final list = ListView(
      // 内嵌在首页的 sliver 里：不能自己滚，否则和外层抢手势。
      shrinkWrap: widget.embedded,
      physics: widget.embedded ? const NeverScrollableScrollPhysics() : null,
      padding: EdgeInsets.fromLTRB(AppSpace.page, widget.embedded ? 4 : 14, AppSpace.page, 28),
      children: [
        // 内嵌 + 空态时把页头那行说明收起来：空态卡片里已经讲了「注册 → 解析 →
        // 主域名」，再叠一段「域名在链上就是一枚 NFT」就是两坨小字互相抢注意力。
        if (!(widget.embedded && domains.isEmpty && !loading && error == null)) ...[
          _intro(context),
          const SizedBox(height: 14),
        ],
        if (loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2.5)),
          )
        else if (error != null)
          _errorCard(context)
        else if (domains.isEmpty)
          _empty(context)
        else
          for (final domain in domains) ...[
            _domainCard(context, domain),
            const SizedBox(height: 10),
          ],
      ],
    );

    if (widget.embedded) {
      // ⚠️ 内嵌时**必须**把 AppBackground 去掉，这不是样式偏好。
      //
      // AppBackground 是「Stack + 两个 Positioned.fill」的全屏背景，它要求
      // 父级给**有界高度**。首页把这一页塞进 SliverToBoxAdapter，主轴是无界的：
      //   · debug 构建直接 assert（Stack requires bounded constraints）；
      //   · release 构建不 assert，但 Stack 会撑成无限高，里面的
      //     `Positioned.fill > Center` 就把内容摆到「无限高的中心」——
      //     表现是空态标题跑到分段条上方、说明文字被分段条整条盖住。
      // 用户截图「还没有 .sui 域名」压在分段条上，根因就是这一层。
      // 首页本身已经有背景，这里只交出内容。
      return list;
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(context.tr('domain.title')),
        actions: [
          IconButton(
            tooltip: context.tr('domain.register'),
            onPressed: _openRegister,
            icon: const Icon(Icons.add_circle_outline_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: AppBackground(
        child: SafeArea(
          child: RefreshIndicator(
            onRefresh: () => load(force: true),
            child: list,
          ),
        ),
      ),
    );
  }

  Widget _intro(BuildContext context) {
    final tone = context.tone;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.alternate_email_rounded, size: 16, color: tone.textFaint),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            context.tr('domain.sub'),
            style: TextStyle(fontSize: 11.5, height: 1.5, color: tone.textFaint),
          ),
        ),
        // 内嵌在首页时没有 AppBar，注册入口放在这里；
        // 独立页有 AppBar action，就不重复了。
        if (widget.embedded)
          TextButton(
            onPressed: _openRegister,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              minimumSize: const Size(0, 28),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(context.tr('domain.registerShort')),
          ),
      ],
    );
  }

  Future<void> _openRegister({String? initial}) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DomainRegisterScreen(controller: widget.controller, initialQuery: initial),
      ),
    );
    if (mounted) load(force: true);
  }

  Widget _errorCard(BuildContext context) {
    final tone = context.tone;
    return GlassCard(
      radius: AppRadius.md,
      child: Row(
        children: [
          Icon(Icons.cloud_off_rounded, size: 18, color: tone.warning),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              context.tr('domain.loadFailed'),
              style: TextStyle(fontSize: 12.5, color: tone.textSoft),
            ),
          ),
          TextButton(onPressed: load, child: Text(context.tr('common.retry'))),
        ],
      ),
    );
  }

  /// 空态。
  ///
  /// 不用 `MessageView`：它内部是 `Center` + 上下各 40 的留白，塞进首页的
  /// 分段里就是一整片死黑，用户不知道「域名能干什么」。这里改成一张卡：
  /// 一句结论 + 三步说明 + 注册按钮，把「注册完能拿来收款」讲清楚。
  Widget _empty(BuildContext context) {
    final tone = context.tone;
    final steps = <(String, String)>[
      (context.tr('domain.step1'), context.tr('domain.step1d')),
      (context.tr('domain.step2'), context.tr('domain.step2d')),
      (context.tr('domain.step3'), context.tr('domain.step3d')),
    ];
    return GlassCard(
      radius: AppRadius.lg,
      padding: const EdgeInsets.fromLTRB(18, 22, 18, 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 58,
              height: 58,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: tone.accent.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: Icon(Icons.alternate_email_rounded, size: 26, color: tone.accent),
            ),
          ),
          const SizedBox(height: 14),
          Text(
            context.tr('domain.empty'),
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, letterSpacing: -0.2),
          ),
          const SizedBox(height: 6),
          Text(
            context.tr('domain.emptyHint'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, height: 1.55, color: tone.textSoft),
          ),
          const SizedBox(height: 18),
          for (var i = 0; i < steps.length; i++) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 20,
                  height: 20,
                  margin: const EdgeInsets.only(top: 1),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: tone.surfaceAlt,
                    shape: BoxShape.circle,
                    border: Border.all(color: tone.border.withValues(alpha: 0.9)),
                  ),
                  child: Text(
                    '${i + 1}',
                    style: context.mono(10.5, color: tone.textSoft).copyWith(fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        steps[i].$1,
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        steps[i].$2,
                        style: TextStyle(fontSize: 11.5, height: 1.5, color: tone.textFaint),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (i != steps.length - 1) const SizedBox(height: 12),
          ],
          const SizedBox(height: 18),
          FilledButton(
            onPressed: _openRegister,
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(AppControl.button)),
            child: Text(context.tr('domain.register')),
          ),
        ],
      ),
    );
  }

  Widget _domainCard(BuildContext context, SuiNsDomain domain) {
    final tone = context.tone;
    final expired = domain.isExpired;
    final soon = !expired && (domain.daysLeft ?? 999) <= 30;
    return GlassCard(
      radius: AppRadius.lg,
      padding: const EdgeInsets.fromLTRB(14, 14, 12, 14),
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => DomainDetailScreen(
              controller: widget.controller,
              domain: domain,
            ),
          ),
        );
        if (mounted) load();
      },
      child: Row(
        children: [
          _NameBadge(name: domain.name, disabled: expired),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        domain.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.2,
                          color: expired ? tone.textFaint : tone.text,
                        ),
                      ),
                    ),
                    if (expired) ...[
                      const SizedBox(width: 6),
                      Tag(context.tr('domain.expired'), color: tone.danger),
                    ] else if (soon) ...[
                      const SizedBox(width: 6),
                      Tag(context.trArgs('domain.daysLeft', {'n': '${domain.daysLeft}'}), color: tone.warning),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  domain.target == null
                      ? context.tr('domain.targetUnset')
                      : shortAddress(domain.target, head: 8, tail: 6),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.mono(11.5, color: domain.target == null ? tone.textFaint : tone.textSoft),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, size: 20, color: tone.textFaint),
        ],
      ),
    );
  }
}

/// 域名首字母徽章。不依赖 IPFS 图片：国内网络下 `ipfs.io` 基本取不到。
class _NameBadge extends StatelessWidget {
  const _NameBadge({required this.name, this.disabled = false});
  final String name;
  final bool disabled;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final letter = name.isEmpty ? '?' : name.substring(0, 1).toUpperCase();
    // 用名字的首字符做色相，同一个域名每次进来颜色一致。
    final hue = (name.codeUnits.fold<int>(0, (sum, c) => sum + c) % 360).toDouble();
    final base = disabled
        ? tone.surfaceAlt
        : HSVColor.fromAHSV(1, hue, 0.42, tone.isDark ? 0.62 : 0.86).toColor();
    return Container(
      width: 46,
      height: 46,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [base, Color.lerp(base, Colors.black, 0.28)!],
        ),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      alignment: Alignment.center,
      child: Text(
        letter,
        style: TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w900,
          color: disabled ? tone.textFaint : Colors.white,
        ),
      ),
    );
  }
}
