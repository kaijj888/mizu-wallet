/// 发射配置页：参考 pump.fun 创建页 + Sui 侧可自定义项，覆盖发射前全部配置。
///
/// 分组：基础 / 视觉 / 社交 / 代币经济 / 发射交易 / 安全不可变 / 费用明细。
/// 右侧（窄屏为顶部）有实时预览卡。
///
/// ⚠️ 官方 core 包未部署时，提交只保存本地草稿 + 走完整校验，
/// 绝不发起真实部署交易（fail-closed）。
library;

import '../widgets/sheets.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/launchpad_models.dart';
import '../core/launchpad_policy.dart';
import '../core/launchpad_protocol.dart';
import '../core/launchpad_repository.dart';
import '../core/priority_fee.dart';
import '../core/slippage.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/launch_widgets.dart';
import '../widgets/slippage_settings.dart';

class LaunchCreateScreen extends StatefulWidget {
  const LaunchCreateScreen({super.key, required this.controller});
  final WalletController controller;

  @override
  State<LaunchCreateScreen> createState() => _LaunchCreateScreenState();
}

class _LaunchCreateScreenState extends State<LaunchCreateScreen> {
  LaunchDraft _d = const LaunchDraft();
  final _name = TextEditingController();
  final _symbol = TextEditingController();
  final _desc = TextEditingController();
  final _x = TextEditingController();
  final _tg = TextEditingController();
  final _web = TextEditingController();
  final _dc = TextEditingController();
  final _rewardTo = TextEditingController();
  final _vanity = TextEditingController();
  final _firstBuy = TextEditingController(text: '0');
  final _supply = TextEditingController(text: '1000000000');
  final _virtual = TextEditingController(text: '30');
  final _graduation = TextEditingController(text: '85');
  final _bond = TextEditingController(text: '0');

  /// §八.1 三页统一滑点组件：发射配置页用 launchCreate scope（默认手动 30%）。
  /// 草稿仍是唯一数据源：回填时从草稿 bps 初始化，保存时写回草稿 bps，
  /// 不另开一份 SharedPreferences，避免两套值打架。
  SlippageConfig _config = const SlippageConfig(scope: SlippageScope.launchCreate);

  int _decimals = 6;
  int _creatorFeeBps = 50;
  int _vestingMonths = 0;
  String _pair = 'SUI';
  bool _logoPicked = false;
  bool _bannerPicked = false;
  bool _videoPicked = false;
  String? _errorKey;
  String? _saved;

  static const _draftKey = 'launchpad.draft.v1';

  /// 分组折叠状态。交互对齐钱包主页「总资产走势」：
  /// 带文字的「展开 / 收起」入口 + 箭头指示点击后的方向，状态落盘。
  /// 40 项配置一次性全展开要滚很久，默认只展开「基础信息」，其余收起。
  static const _sectionsKey = 'launchpad.sections.collapsed.v1';
  static const _sectionKeys = <String>[
    'basic', 'visual', 'social', 'tokenomics', 'trade', 'safety',
  ];
  final Set<String> _collapsed = {
    'visual', 'social', 'tokenomics', 'trade', 'safety',
  };

  @override
  void initState() {
    super.initState();
    _loadDraft();
    _loadSectionState();
  }

  Future<void> _loadSectionState() async {
    try {
      final p = await SharedPreferences.getInstance();
      final saved = p.getStringList(_sectionsKey);
      if (saved == null || !mounted) return;
      setState(() {
        _collapsed
          ..clear()
          ..addAll(saved.where(_sectionKeys.contains));
      });
    } catch (_) {
      // 读不到就用默认状态，不阻塞填写。
    }
  }

  Future<void> _persistSections() async {
    try {
      final p = await SharedPreferences.getInstance();
      await p.setStringList(_sectionsKey, _collapsed.toList());
    } catch (_) {
      // 存不进去只影响下次默认展开状态。
    }
  }

  void _toggleSection(String key) {
    setState(() {
      if (!_collapsed.remove(key)) _collapsed.add(key);
    });
    _persistSections();
  }

  void _setAllSections(bool collapse) {
    setState(() {
      _collapsed.clear();
      if (collapse) _collapsed.addAll(_sectionKeys);
    });
    _persistSections();
  }

  @override
  void dispose() {
    for (final c in [
      _name, _symbol, _desc, _x, _tg, _web, _dc, _rewardTo,
      _vanity, _firstBuy, _supply, _virtual, _graduation, _bond,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadDraft() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_draftKey);
      if (raw == null || raw.isEmpty || !mounted) return;

      // v1 之前用 `名称|代号|简介|X` 的管道串存过 4 个字段。
      // 遇到旧格式要能读出来（别把用户的老草稿直接丢掉），
      // 但只能恢复那 4 项 —— 其余配置当时根本没存。
      LaunchDraft? d;
      if (raw.trimLeft().startsWith('{')) {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          d = LaunchDraft.fromJson(decoded);
        }
      } else {
        final parts = raw.split('|');
        if (parts.length < 4) return;
        d = const LaunchDraft().copyWith(
          name: parts[0],
          symbol: parts[1],
          description: parts[2],
          x: parts[3],
        );
      }
      if (!mounted) return;
      setState(() {
        _applyDraft(d!);
        _saved = context.tr('launch.create.saved');
      });
    } catch (_) {
      // 草稿读取失败不阻塞表单。
    }
  }

  /// 把草稿回填到各个输入框。**整份配置都要回填**，
  /// 只回填一部分等于用户白填了一遍。
  void _applyDraft(LaunchDraft d) {
    _name.text = d.name;
    _symbol.text = d.symbol;
    _desc.text = d.description;
    _x.text = d.x;
    _tg.text = d.telegram;
    _web.text = d.website;
    _dc.text = d.discord;
    _rewardTo.text = d.creatorRewardTo;
    _vanity.text = d.vanitySuffix;
    _firstBuy.text = _trimNum(d.firstBuySui);
    _supply.text = '${d.totalSupply}';
    _virtual.text = _trimNum(d.virtualSuiReserve);
    _graduation.text = _trimNum(d.graduationSui);
    _bond.text = _trimNum(d.creatorBondSui);
    // 草稿 bps → 统一滑点配置的「手动」值（发射页默认就在手动档）。
    // 发射交易若为链上 PTB，草稿里的 priorityFeeMist 也回填成 tip（MIST→SUI）。
    _config = SlippageConfig(
      scope: SlippageScope.launchCreate,
      mode: SlippageMode.manual,
      fixedPercent: (d.slippageBps / 100)
          .clamp(SlippageConfig.minPercent, SlippageConfig.maxPercent)
          .toDouble(),
      priorityFeeSui: d.priorityFeeMist / 1e9,
    );
    _decimals = d.decimals;
    _creatorFeeBps = d.creatorFeeBps;
    _vestingMonths = d.devVestingMonths;
    _pair = d.pairAsset;
    _logoPicked = d.logoBlobId != null;
    _bannerPicked = d.bannerBlobId != null;
    _videoPicked = d.videoBlobId != null;
  }

  static String _trimNum(double v) {
    if (v == v.roundToDouble()) return v.toStringAsFixed(0);
    return v.toString();
  }

  LaunchDraft get _draft => _d.copyWith(
        name: _name.text.trim(),
        symbol: _symbol.text.trim().toUpperCase(),
        description: _desc.text.trim(),
        x: _x.text.trim(),
        telegram: _tg.text.trim(),
        website: _web.text.trim(),
        discord: _dc.text.trim(),
        creatorRewardTo: _rewardTo.text.trim(),
        vanitySuffix: _vanity.text.trim(),
        firstBuySui: double.tryParse(_firstBuy.text.trim()) ?? 0,
        totalSupply: int.tryParse(_supply.text.trim()) ?? 1000000000,
        virtualSuiReserve: double.tryParse(_virtual.text.trim()) ?? 30,
        graduationSui: double.tryParse(_graduation.text.trim()) ?? 85,
        creatorBondSui: double.tryParse(_bond.text.trim()) ?? 0,
        // 统一组件真正生效的滑点（已含保护上限 clamp）→ 草稿 bps。
        slippageBps: (_config.appliedPercent(null) * 100).round(),
        // 手动档优先费 tip（SUI→MIST）：默认 0，用户可加价；写进草稿，
        // 将来发射 PTB 上链时由 controller 换算成 gas_price（见 priority_fee.dart）。
        priorityFeeMist: PriorityFee.mist(_config.effectiveTipSui),
        decimals: _decimals,
        creatorFeeBps: _creatorFeeBps,
        devVestingMonths: _vestingMonths,
        pairAsset: _pair,
        logoBlobId: _logoPicked ? 'local_draft_logo' : null,
        bannerBlobId: _bannerPicked ? 'local_draft_banner' : null,
        videoBlobId: _videoPicked ? 'local_draft_video' : null,
      );

  /// 费用口径：全部由创作者在部署 PTB 里原子支付。
  ///
  /// 数值统一取自 [LaunchpadProtocol]（协议默认费率），
  /// 不在这里另写一份 —— 否则界面显示的费用会和报价里扣的手续费对不上。
  LaunchFeeQuote get _fee {
    final d = _draft;
    return LaunchFeeQuote(
      deployFeeMist: BigInt.from(LaunchpadProtocol.deployFeeMist),
      platformFeeMist: BigInt.from(LaunchpadProtocol.platformFeeMist),
      firstBuyMist: BigInt.from((d.firstBuySui * 1e9).round()),
      gasMist: BigInt.from(LaunchpadProtocol.deployGasBudgetMist),
      storageMist: BigInt.from(LaunchpadProtocol.storageFeeMist),
      creatorBondMist: BigInt.from((d.creatorBondSui * 1e9).round()),
    );
  }

  String? _validate() {
    final d = _draft;
    if (d.name.isEmpty) return 'launch.err.nameRequired';
    if (d.symbol.length < 3 || d.symbol.length > 10 ||
        !RegExp(r'^[A-Z0-9]+$').hasMatch(d.symbol)) {
      return 'launch.err.symbolRequired';
    }
    if (!_logoPicked) return 'launch.err.logoRequired';
    if (d.totalSupply < 10000 || d.totalSupply > 1000000000000) {
      return 'launch.err.supplyRange';
    }
    if (d.creatorFeeBps < 0 || d.creatorFeeBps > 500) {
      return 'launch.err.feeRange';
    }
    if (d.slippageBps < 10 || d.slippageBps > LaunchpadPolicy.maxSlippageBps) {
      return 'launch.err.slippageRange';
    }
    if (d.firstBuySui < 0 || d.firstBuySui * 1e9 > LaunchpadPolicy.maxTradeMist) {
      return 'launch.err.firstBuyTooLarge';
    }
    if (d.graduationSui < 1 || d.graduationSui > 10000) {
      return 'launch.err.graduationRange';
    }
    return null;
  }

  Future<void> _submit() async {
    final err = _validate();
    setState(() {
      _errorKey = err;
      _saved = null;
    });
    if (err != null) return;

    // fail-closed：未部署时不发起真实交易，只保存草稿并给出明确提示。
    // 草稿存**整份配置**（JSON），不是四个字段。
    final p = await SharedPreferences.getInstance();
    await p.setString(_draftKey, jsonEncode(_draft.toJson()));
    if (!mounted) return;
    final canTrade = launchpadRepository().canTrade;
    await showLiquidSheet<void>(
      context: context,
      builder: (sheet) => _ReviewSheet(
        draft: _draft,
        fee: _fee,
        canTrade: canTrade,
      ),
    );
    if (mounted) {
      setState(() => _saved = context.tr('launch.create.saved'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Scaffold(
      backgroundColor: tone.bg,
      appBar: AppBar(title: Text(context.tr('launch.create.title'))),
      body: AppBackground(
        child: SafeArea(
          child: ListView(
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.fromLTRB(AppSpace.page, 8, AppSpace.page, 60),
            children: [
              Text(context.tr('launch.create.subtitle'),
                  style: AppType.body.copyWith(color: tone.textSoft)),
              const SizedBox(height: 14),
              _preview(context),
              const SizedBox(height: 12),
              _immutableNote(context),
              const SizedBox(height: AppSpace.section),
              _sectionToolbar(context),
              const SizedBox(height: 12),
              _section(context, 'basic', 'launch.create.section.basic', Icons.badge_outlined, [
                _field(context, 'launch.field.name', _name, 'launch.field.nameHint'),
                _field(context, 'launch.field.symbol', _symbol, 'launch.field.symbolHint',
                    uppercase: true, maxLength: 10),
                _field(context, 'launch.field.description', _desc, 'launch.field.descriptionHint',
                    maxLines: 3),
              ]),
              _section(context, 'visual', 'launch.create.section.visual', Icons.image_outlined, [
                _mediaTile(context, 'launch.field.logo', 'launch.field.logoHint', _logoPicked,
                    () => setState(() => _logoPicked = !_logoPicked), Icons.add_photo_alternate_outlined),
                _mediaTile(context, 'launch.field.banner', 'launch.create.previewHint', _bannerPicked,
                    () => setState(() => _bannerPicked = !_bannerPicked), Icons.panorama_outlined),
                _mediaTile(context, 'launch.field.video', 'launch.field.videoHint', _videoPicked,
                    () => setState(() => _videoPicked = !_videoPicked), Icons.videocam_outlined),
                _note(context, 'launch.field.walrusNote', Icons.cloud_upload_outlined),
              ]),
              _section(context, 'social', 'launch.create.section.social', Icons.link_rounded, [
                _field(context, 'launch.field.x', _x, 'https://x.com/…'),
                _field(context, 'launch.field.telegram', _tg, 'https://t.me/…'),
                _field(context, 'launch.field.website', _web, 'https://…'),
                _field(context, 'launch.field.discord', _dc, 'https://discord.gg/…'),
                _note(context, 'launch.field.socialHint', Icons.lock_outline_rounded),
              ]),
              _section(context, 'tokenomics', 'launch.create.section.tokenomics', Icons.pie_chart_outline, [
                _field(context, 'launch.field.totalSupply', _supply, '1000000000',
                    numeric: true),
                _dropdown<int>(context, 'launch.field.decimals', _decimals,
                    [0, 3, 6, 9], (v) => setState(() => _decimals = v),
                    (v) => '$v'),
                _dropdown<String>(context, 'launch.field.pairAsset', _pair,
                    ['SUI', 'USDC', 'CUSTOM'], (v) => setState(() => _pair = v),
                    (v) => v),
                _readonly(context, 'launch.field.curveKind',
                    context.tr('launch.field.curveKind.cp')),
                _field(context, 'launch.field.virtualReserve', _virtual, '30', numeric: true),
                _note(context, 'launch.field.virtualReserveHint', Icons.info_outline_rounded),
                _field(context, 'launch.field.graduation', _graduation, '85', numeric: true,
                    suffix: 'SUI'),
                _note(context, 'launch.field.graduationHint', Icons.flag_outlined),
                _slider(context, 'launch.field.creatorFee', _creatorFeeBps / 100.0,
                    0, 5, 10, (v) => setState(() => _creatorFeeBps = (v * 100).round()),
                    (v) => '${v.toStringAsFixed(2)}%'),
                _field(context, 'launch.field.creatorRewardTo', _rewardTo,
                    'launch.field.creatorRewardToHint'),
                _switch(context, 'launch.field.shareHolders', _d.shareWithHolders,
                    (v) => setState(() => _d = _d.copyWith(shareWithHolders: v))),
                _switch(context, 'launch.field.shareCharity', _d.shareWithCharity,
                    (v) => setState(() => _d = _d.copyWith(shareWithCharity: v))),
                _switch(context, 'launch.field.mayhem', _d.mayhem,
                    (v) => setState(() => _d = _d.copyWith(mayhem: v))),
                _note(context, 'launch.field.mayhemHint', Icons.local_fire_department_outlined),
                _switch(context, 'launch.field.cashback', _d.cashback,
                    (v) => setState(() => _d = _d.copyWith(cashback: v))),
              ]),
              _section(context, 'trade', 'launch.create.section.trade', Icons.bolt_outlined, [
                _field(context, 'launch.field.firstBuy', _firstBuy, '0.0',
                    numeric: true, suffix: 'SUI'),
                _note(context, 'launch.field.firstBuyHint', Icons.shield_outlined),
                // §八.1 统一组件：默认手动 30% + tip 0，手动档内含
                // 滑点/优先费双滑条，无快捷预设。变更写回 _config，草稿
                // 序列化时转成 bps + priorityFeeMist，保持单一数据源。
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: SlippageSettings(
                    config: _config,
                    onChanged: (c) => setState(() => _config = c),
                    // 发射前还没有池子、没有报价，自动档无从推导 ——
                    // 如实给出发射场景的起步值（30%），不假装这里能"算"。
                    autoPercent: SlippageConfig.defaultFixed(SlippageScope.launchCreate),
                    autoFloorPercent: 3,
                    autoCeilingPercent: 50,
                    accentLabel: context.tr('launch.create.slippageNote'),
                  ),
                ),
                _field(context, 'launch.field.vanity', _vanity, 'launch.field.vanityHint'),
                _note(context, 'launch.field.vanityHint', Icons.auto_awesome_outlined),
              ]),
              _section(context, 'safety', 'launch.create.section.safety', Icons.shield_outlined, [
                _switch(context, 'launch.field.immutable', _d.immutableCore,
                    (v) => setState(() => _d = _d.copyWith(immutableCore: v))),
                _note(context, 'launch.field.immutableHint', Icons.lock_rounded),
                _switch(context, 'launch.field.freezeMetadata', _d.freezeMetadata,
                    (v) => setState(() => _d = _d.copyWith(freezeMetadata: v))),
                _note(context, 'launch.field.freezeMetaHint', Icons.no_photography_outlined),
                _switch(context, 'launch.field.burnLP', _d.burnLiquidity,
                    (v) => setState(() => _d = _d.copyWith(burnLiquidity: v))),
                _note(context, 'launch.field.burnLPHint', Icons.local_fire_department_outlined),
                _switch(context, 'launch.field.independentCurve', _d.independentCurve,
                    (v) => setState(() => _d = _d.copyWith(independentCurve: v))),
                _note(context, 'launch.field.independentCurveHint', Icons.account_tree_outlined),
                _dropdown<int>(context, 'launch.field.vesting', _vestingMonths,
                    [0, 1, 3, 6, 12, 24], (v) => setState(() => _vestingMonths = v),
                    (v) => v == 0
                        ? (context.langCode == 'zh' ? '不锁仓' : 'None')
                        : '$v ${context.langCode == 'zh' ? '个月' : 'mo'}'),
                _field(context, 'launch.field.bond', _bond, '0.0', numeric: true, suffix: 'SUI'),
                _note(context, 'launch.field.bondHint', Icons.gavel_outlined),
              ]),
              const SizedBox(height: AppSpace.section),
              _fees(context),
              if (_errorKey != null) ...[
                const SizedBox(height: 12),
                _errorBox(context, context.tr(_errorKey!)),
              ],
              if (_saved != null) ...[
                const SizedBox(height: 12),
                _successBox(context, _saved!),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _submit,
                  icon: const Icon(Icons.rocket_launch_rounded, size: 18),
                  label: Text(context.tr('launch.create.submit')),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                launchpadRepository().canTrade
                    ? context.tr('launch.fee.note')
                    : context.tr('launch.create.blocked'),
                style: AppType.micro.copyWith(color: tone.textFaint),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ---------------- widgets ----------------

  Widget _preview(BuildContext context) {
    final tone = context.tone;
    final d = _draft;
    return GlassCard(
      elevated: true,
      padding: const EdgeInsets.all(AppSpace.insetLoose),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 320dp + 1.3x 字号下，右侧长说明会把整行撑爆（实测溢出 72px）。
          // 左右都用 Flexible 并按 ellipsis 截断，标题优先、说明其次。
          Row(
            children: [
              Icon(Icons.visibility_outlined, size: 15, color: tone.accent),
              const SizedBox(width: 6),
              Flexible(
                child: Text(context.tr('launch.create.preview'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.cardTitle.copyWith(color: tone.text)),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(context.tr('launch.create.previewHint'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: AppType.micro.copyWith(color: tone.textFaint)),
              ),
            ],
          ),
          const SizedBox(height: 13),
          Row(
            children: [
              LaunchLogo(
                symbol: d.symbol.isEmpty ? '?' : d.symbol,
                seed: d.name.hashCode.abs(),
                size: 52,
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      d.name.isEmpty
                          ? (context.langCode == 'zh' ? '代币名称' : 'Coin name')
                          : d.name,
                      style: AppType.cardTitle.copyWith(color: tone.text, fontSize: 16),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '\$${d.symbol.isEmpty ? "TICKER" : d.symbol}  ·  ${d.pairAsset}',
                      style: AppType.micro.copyWith(color: tone.textFaint),
                    ),
                  ],
                ),
              ),
              LaunchStagePill(LaunchStage.fresh, compact: true),
            ],
          ),
          if (d.description.isNotEmpty) ...[
            const SizedBox(height: 11),
            Text(d.description, style: AppType.body.copyWith(color: tone.textSoft)),
          ],
          const SizedBox(height: 12),
          // 徽标数量不固定，窄屏用 Wrap 自动折行，别让 Row 硬撑。
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SocialRow(d.socials, size: 14),
              if (d.mayhem)
                LaunchTag(context.tr('launch.mayhem'), color: tone.danger,
                    icon: Icons.local_fire_department_rounded),
              if (d.cashback)
                LaunchTag(context.tr('launch.cashback'), color: AppColors.violet,
                    icon: Icons.redeem_rounded),
            ],
          ),
          const SizedBox(height: 12),
          CurveProgress(progress: 0, showLabel: false, height: 5),
        ],
      ),
    );
  }

  Widget _immutableNote(BuildContext context) {
    final tone = context.tone;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: tone.warning.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: tone.warning.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.lock_outline_rounded, size: 16, color: tone.warning),
          const SizedBox(width: 8),
          Expanded(
            child: Text(context.tr('launch.create.immutableNote'),
                style: AppType.micro.copyWith(color: tone.textSoft)),
          ),
        ],
      ),
    );
  }

  /// 可折叠的配置分组。
  ///
  /// 标题行整行可点，右侧是「字段数 + 展开/收起 + 箭头」——和钱包主页
  /// 总资产 K 线那个入口同一个范式：收起时点「展开」箭头朝下，展开时点
  /// 「收起」箭头朝上，用户不用猜图标含义。折叠状态持久化到 SharedPreferences。
  Widget _section(BuildContext context, String sectionKey, String titleKey,
      IconData icon, List<Widget> children) {
    final tone = context.tone;
    final collapsed = _collapsed.contains(sectionKey);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.gap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Pressable(
            onTap: () => _toggleSection(sectionKey),
            borderRadius: BorderRadius.circular(AppRadius.sm),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(0, 2, 0, 10),
              child: Row(
                children: [
                  Icon(icon, size: 17, color: tone.accent),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(context.tr(titleKey),
                        style: AppType.sectionTitle.copyWith(color: tone.text)),
                  ),
                  Text(
                    context.langCode == 'zh'
                        ? '${children.length} 项'
                        : '${children.length} items',
                    style: AppType.micro.copyWith(color: tone.textFaint),
                  ),
                  const SizedBox(width: 9),
                  Text(
                    context.tr(collapsed
                        ? 'launch.create.expand'
                        : 'launch.create.collapse'),
                    style: AppType.micro.copyWith(
                        color: tone.accent, fontWeight: FontWeight.w700),
                  ),
                  Icon(
                    collapsed
                        ? Icons.keyboard_arrow_down_rounded
                        : Icons.keyboard_arrow_up_rounded,
                    size: 15,
                    color: tone.accent,
                  ),
                ],
              ),
            ),
          ),
          AnimatedCrossFade(
            duration: AppMotion.normal,
            crossFadeState: collapsed
                ? CrossFadeState.showFirst
                : CrossFadeState.showSecond,
            // firstChild 必须撑满宽度，否则收起→展开时会发生横向尺寸跳变。
            firstChild: const SizedBox(width: double.infinity, height: 0),
            secondChild: GlassCard(
              padding: const EdgeInsets.all(AppSpace.inset),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var i = 0; i < children.length; i++) ...[
                    if (i > 0) const SizedBox(height: 13),
                    children[i],
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 分组工具条：一眼说明可折叠，并提供一键全展开 / 全收起。
  Widget _sectionToolbar(BuildContext context) {
    final tone = context.tone;
    final allCollapsed = _collapsed.length == _sectionKeys.length;
    return Row(
      children: [
        Icon(Icons.unfold_more_rounded, size: 14, color: tone.textFaint),
        const SizedBox(width: 6),
        Expanded(
          child: Text(context.tr('launch.create.sectionsHint'),
              style: AppType.micro.copyWith(color: tone.textSoft)),
        ),
        Pressable(
          onTap: () => _setAllSections(!allCollapsed),
          borderRadius: BorderRadius.circular(AppRadius.xs),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: Text(
              context.tr(allCollapsed
                  ? 'launch.create.expandAll'
                  : 'launch.create.collapseAll'),
              style: AppType.micro.copyWith(
                  color: tone.accent, fontWeight: FontWeight.w700),
            ),
          ),
        ),
      ],
    );
  }

  Widget _fieldLabel(BuildContext context, String key) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(context.tr(key),
            style: AppType.micro.copyWith(color: context.tone.textSoft)),
      );

  Widget _field(
    BuildContext context,
    String labelKey,
    TextEditingController c,
    String hintKey, {
    bool uppercase = false,
    int? maxLength,
    int maxLines = 1,
    bool numeric = false,
    String? suffix,
  }) {
    final hint = hintKey.startsWith('launch.') ? context.tr(hintKey) : hintKey;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _fieldLabel(context, labelKey),
        TextField(
          controller: c,
          maxLength: maxLength,
          maxLines: maxLines,
          keyboardType: numeric ? const TextInputType.numberWithOptions(decimal: true) : null,
          inputFormatters: [
            if (uppercase) UpperCaseTextFormatter(),
            if (numeric) FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
          ],
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: hint,
            counterText: '',
            suffixText: suffix,
            isDense: maxLines == 1,
          ),
          style: TextStyle(fontSize: 13.5, color: context.tone.text),
        ),
      ],
    );
  }

  Widget _mediaTile(BuildContext context, String labelKey, String hintKey, bool picked,
      VoidCallback onTap, IconData icon) {
    final tone = context.tone;
    final hint = hintKey.startsWith('launch.') ? context.tr(hintKey) : hintKey;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _fieldLabel(context, labelKey),
        Pressable(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.md),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 14),
            decoration: BoxDecoration(
              color: picked ? tone.success.withValues(alpha: 0.10) : tone.surfaceHigh,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(
                color: picked ? tone.success.withValues(alpha: 0.4) : tone.border,
              ),
            ),
            child: Row(
              children: [
                Icon(picked ? Icons.check_circle_rounded : icon,
                    size: 19, color: picked ? tone.success : tone.textFaint),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    picked
                        ? (context.langCode == 'zh'
                            ? '已选择（本地图片，尚未上链）'
                            : 'Selected (local file, not on-chain yet)')
                        : hint,
                    style: AppType.micro.copyWith(color: tone.textSoft),
                    maxLines: 2,
                  ),
                ),
                Icon(Icons.add_rounded, size: 17, color: tone.textFaint),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _note(BuildContext context, String key, IconData icon) {
    final tone = context.tone;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 13, color: tone.accent.withValues(alpha: 0.75)),
        const SizedBox(width: 6),
        Expanded(
          child: Text(context.tr(key),
              style: AppType.micro.copyWith(color: tone.textSoft)),
        ),
      ],
    );
  }

  Widget _switch(BuildContext context, String labelKey, bool value, ValueChanged<bool> onChanged) {
    final tone = context.tone;
    return Row(
      children: [
        Expanded(
          child: Text(context.tr(labelKey),
              style: AppType.body.copyWith(color: tone.text)),
        ),
        Switch(value: value, onChanged: onChanged),
      ],
    );
  }

  Widget _dropdown<T>(
    BuildContext context,
    String labelKey,
    T value,
    List<T> items,
    ValueChanged<T> onChanged,
    String Function(T) label,
  ) {
    final tone = context.tone;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _fieldLabel(context, labelKey),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 13),
          decoration: BoxDecoration(
            color: tone.surfaceAlt,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: tone.border),
          ),
          child: DropdownButton<T>(
            value: value,
            isExpanded: true,
            underline: const SizedBox.shrink(),
            dropdownColor: tone.surface,
            items: [
              for (final it in items)
                DropdownMenuItem(
                  value: it,
                  child: Text(label(it),
                      style: TextStyle(fontSize: 13.5, color: tone.text)),
                ),
            ],
            onChanged: (v) {
              if (v != null) onChanged(v);
            },
          ),
        ),
      ],
    );
  }

  Widget _slider(BuildContext context, String labelKey, double value, double min,
      double max, int divisions, ValueChanged<double> onChanged, String Function(double) fmt) {
    final tone = context.tone;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(context.tr(labelKey), style: AppType.micro.copyWith(color: tone.textSoft)),
            const Spacer(),
            Text(fmt(value), style: context.figure(12, weight: FontWeight.w800, color: tone.accent)),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _readonly(BuildContext context, String labelKey, String value) {
    final tone = context.tone;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _fieldLabel(context, labelKey),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 14),
          decoration: BoxDecoration(
            color: tone.surfaceHigh,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: tone.border),
          ),
          child: Text(value, style: AppType.body.copyWith(color: tone.textSoft)),
        ),
      ],
    );
  }

  Widget _fees(BuildContext context) {
    final tone = context.tone;
    final f = _fee;
    final rows = [
      (context.tr('launch.fee.deploy'), f.deployFeeMist),
      (context.tr('launch.fee.platform'), f.platformFeeMist),
      (context.tr('launch.fee.firstBuy'), f.firstBuyMist),
      (context.tr('launch.fee.gas'), f.gasMist),
      (context.tr('launch.fee.storage'), f.storageMist),
      (context.tr('launch.fee.bond'), f.creatorBondMist),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(context.tr('launch.create.section.fees'),
            subtitle: context.tr('launch.fee.breakdown')),
        const SizedBox(height: 10),
        GlassCard(
          padding: const EdgeInsets.all(AppSpace.inset),
          child: Column(
            children: [
              for (final r in rows)
                Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: Row(
                    children: [
                      Text(r.$1, style: AppType.body.copyWith(color: tone.textSoft)),
                      const Spacer(),
                      Text('${formatSui(r.$2.toDouble() / 1e9)} SUI',
                          style: context.figure(12.5, weight: FontWeight.w700, color: tone.text)),
                    ],
                  ),
                ),
              Divider(color: tone.line, height: 1),
              const SizedBox(height: 11),
              Row(
                children: [
                  Text(context.tr('launch.fee.total'),
                      style: AppType.cardTitle.copyWith(color: tone.text)),
                  const Spacer(),
                  Text('${formatSui(f.totalSui)} SUI',
                      style: context.money(18, color: tone.accent)),
                ],
              ),
              const SizedBox(height: 10),
              Text(context.tr('launch.fee.note'),
                  style: AppType.micro.copyWith(color: tone.textFaint)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _errorBox(BuildContext context, String text) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: context.tone.danger.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Row(
          children: [
            Icon(Icons.error_outline_rounded, size: 16, color: context.tone.danger),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: AppType.body.copyWith(color: context.tone.text))),
          ],
        ),
      );

  Widget _successBox(BuildContext context, String text) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: context.tone.success.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: Row(
          children: [
            Icon(Icons.check_circle_outline_rounded, size: 16, color: context.tone.success),
            const SizedBox(width: 8),
            Expanded(child: Text(text, style: AppType.body.copyWith(color: context.tone.text))),
          ],
        ),
      );
}

/// 大写格式化（ticker）。
class UpperCaseTextFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue old, TextEditingValue newV) =>
      newV.copyWith(text: newV.text.toUpperCase());
}

/// 提交前的复核面板：配置摘要 + 费用 + 安全项 + fail-closed 说明。
class _ReviewSheet extends StatelessWidget {
  const _ReviewSheet({required this.draft, required this.fee, required this.canTrade});
  final LaunchDraft draft;
  final LaunchFeeQuote fee;
  final bool canTrade;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final rows = [
      (context.tr('launch.field.name'), draft.name),
      (context.tr('launch.field.symbol'), draft.symbol),
      (context.tr('launch.field.pairAsset'), draft.pairAsset),
      (context.tr('launch.field.totalSupply'), '${draft.totalSupply}'),
      (context.tr('launch.field.decimals'), '${draft.decimals}'),
      (context.tr('launch.field.graduation'), '${draft.graduationSui} SUI'),
      (context.tr('launch.field.firstBuy'), '${draft.firstBuySui} SUI'),
      (context.tr('launch.field.creatorFee'), '${(draft.creatorFeeBps / 100).toStringAsFixed(2)}%'),
      (context.tr('launch.field.slippage'), '${(draft.slippageBps / 100).toStringAsFixed(1)}%'),
    ];
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(AppSpace.page, 8, AppSpace.page, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36, height: 4,
                decoration: BoxDecoration(color: tone.line, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 16),
            Text(context.tr('launch.create.submit'),
                style: AppType.sectionTitle.copyWith(color: tone.text, fontSize: 18)),
            const SizedBox(height: 4),
            Text(context.tr('launch.detail.confirmHint'),
                style: AppType.caption.copyWith(color: tone.textFaint)),
            const SizedBox(height: 14),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final r in rows)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Text(r.$1, style: AppType.body.copyWith(color: tone.textSoft)),
                          const Spacer(),
                          Text(r.$2,
                              style: context.figure(12.5, weight: FontWeight.w700, color: tone.text)),
                        ],
                      ),
                    ),
                  Divider(color: tone.line),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text(context.tr('launch.fee.total'),
                          style: AppType.cardTitle.copyWith(color: tone.text)),
                      const Spacer(),
                      Text('${formatSui(fee.totalSui)} SUI',
                          style: context.money(17, color: tone.accent)),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${context.tr('launch.fee.platform')}: ${formatSui(fee.platformSui)} SUI',
                    style: AppType.micro.copyWith(color: tone.success),
                  ),
                  const SizedBox(height: 4),
                  // 费率口径必须说清楚：这是**协议默认值**，
                  // 不能让用户以为这就是链上实际扣掉的数。
                  Text(
                    LaunchpadProtocol.feeBasisNote,
                    style: AppType.micro.copyWith(
                        color: tone.textFaint, fontSize: 10),
                  ),
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: (canTrade ? tone.success : tone.warning).withValues(alpha: 0.09),
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(canTrade ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                            size: 16, color: canTrade ? tone.success : tone.warning),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            canTrade
                                ? context.tr('launch.fee.note')
                                : context.tr('launch.create.blocked'),
                            style: AppType.micro.copyWith(color: tone.textSoft),
                          ),
                        ),
                      ],
                    ),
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
