/// 统一滑点 + 优先费组件（兑换页 / 打狗页 / 发射配置页共用同一套）。
///
/// 用户 2026-11-06 逐条指定（本轮返工口径）：
/// 1. 折叠箭头必须**贴到最右边**，和下方汇率行的「更多」像素级对齐；
/// 2. 滑条上限是 **100%**（不是 50%），100% 等于没有滑点保护 → 显示**破盾**；
/// 3. 收起态最右侧显示的是**优先费**，不是网络费；
/// 4. 滑点 / 优先费的数字**只留输入框**，标题行右上角不再重复一个小数值；
/// 5. 优先费也能直接输入（0–2 SUI）；
/// 6. 滑条必须跟手（拖动零延迟）—— 用 [ValueNotifier] 局部重建，
///    绝不在拖动帧里 `setState` 整棵树（`GlassCard` 模糊层是最贵的元凶）；
/// 7. 兑换页与打狗页是**同一套页面**，只有默认值不同（兑换 0.5%、打狗 30%）。
///
/// ## 语义（Sui 官方文档）
/// - 滑点保护只有 `min_amount_out` 一个链上参数（见 core/slippage.dart）。
/// - 优先费是真实存在的 Tip：`ComputationPrice = ReferencePrice + Tip`，
///   默认 0（参考价），需要抢跑才加价；换算后由 `tx.setGasPrice` 写进交易
///   （见 core/priority_fee.dart），不是装饰。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/priority_fee.dart' show PriorityFee;
import '../core/slippage.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'common.dart';

class SlippageSettings extends StatefulWidget {
  const SlippageSettings({
    super.key,
    required this.config,
    required this.onChanged,
    this.autoPercent,
    this.networkFeeText,
    this.feeFiatText,
    this.accentLabel,
    this.flat = false,
    this.autoFloorPercent = 0.5,
    this.autoCeilingPercent = 20,
  });

  final SlippageConfig config;
  final ValueChanged<SlippageConfig> onChanged;

  /// 报价给出的自动建议滑点；null 表示暂时拿不到（不编造）。
  final double? autoPercent;

  /// 展开态显示的**网络费**（SUI 文本），不再占用折叠摘要行。
  final String? networkFeeText;

  /// 优先费的法币估值（例如 `<$0.01`）；tip=0 时组件不显示它。
  final String? feeFiatText;

  /// 可选的小标签（例如打狗页标「风险」）。
  final String? accentLabel;

  /// true = 兑换页 OKX 式：无卡片、纯一行，与兑换卡/汇率行左右对齐。
  final bool flat;

  /// 自动档的下限 / 上限（只用于文案说明，真正的收敛在
  /// [SlippageConfig.suggestAutoPercent] 里完成）。
  final double autoFloorPercent;
  final double autoCeilingPercent;

  @override
  State<SlippageSettings> createState() => _SlippageSettingsState();
}

class _SlippageSettingsState extends State<SlippageSettings> {
  bool _expanded = false;

  late final TextEditingController _fixedCtrl;
  late final TextEditingController _tipCtrl;
  late final ValueNotifier<double> _fixedVN;
  late final ValueNotifier<double> _tipVN;

  bool _draggingFixed = false;
  bool _draggingTip = false;
  bool _fixedFocused = false;
  bool _tipFocused = false;

  /// 手动/自动两档交叉淡化时长。两档一直在树上（Stack 叠放），
  /// 所以切换时**没有任何 widget 被插入/移除**，布局不会跳动。
  static const Duration _crossFade = Duration(milliseconds: 180);

  /// 用户从手动切到自动时，手动档的那个值。
  ///
  /// 用来在自动档里显示一行 `手动 50.8% → 自动 0.7%`：
  /// 用户两次反馈「切自动上面的值没变」，只给一个静态数字他无法判断
  /// 到底是重算了还是卡住了；把 from→to 摆出来，是"确实变了"的直接证据。
  double? _switchedFromManual;

  /// 切到自动时，手动档的优先费。和滑点同样的理由：光看到 `0 SUI`
  /// 无法区分「重算成 0」和「读不到值」，把 from→to 摆出来。
  double? _switchedFromTip;

  SlippageConfig get _c => widget.config;

  double get _applied => _c.appliedPercent(widget.autoPercent);

  @override
  void initState() {
    super.initState();
    _fixedVN = ValueNotifier<double>(_clampFixed(_c.fixed));
    _tipVN = ValueNotifier<double>(PriorityFee.clampSui(_c.tipSui));
    _fixedCtrl = TextEditingController(text: SlippageConfig.percentText(_fixedVN.value));
    _tipCtrl = TextEditingController(text: PriorityFee.suiText(_tipVN.value));
  }

  @override
  void didUpdateWidget(covariant SlippageSettings old) {
    super.didUpdateWidget(old);
    final wasManual = old.config.mode == SlippageMode.manual;
    final nowAuto = widget.config.mode == SlippageMode.auto;
    if (wasManual && nowAuto) {
      _switchedFromManual = old.config.fixed;
      _switchedFromTip = old.config.tipSui;
    } else if (!nowAuto) {
      _switchedFromManual = null;
      _switchedFromTip = null;
    }
    // 拖动/编辑中不覆盖本地值；其余情况跟随外部 config（例如切页/恢复草稿）。
    if (!_draggingFixed && !_fixedFocused) {
      final next = _clampFixed(_c.fixed);
      if ((_fixedVN.value - next).abs() > 1e-9) {
        _fixedVN.value = next;
        _fixedCtrl.text = SlippageConfig.percentText(next);
      }
    }
    if (!_draggingTip && !_tipFocused) {
      final next = PriorityFee.clampSui(_c.tipSui);
      if ((_tipVN.value - next).abs() > 1e-9) {
        _tipVN.value = next;
        _tipCtrl.text = PriorityFee.suiText(next);
      }
    }
  }

  @override
  void dispose() {
    _fixedVN.dispose();
    _tipVN.dispose();
    _fixedCtrl.dispose();
    _tipCtrl.dispose();
    super.dispose();
  }

  double _clampFixed(double v) => v
      .clamp(SlippageConfig.minPercent, SlippageConfig.maxPercent)
      .toDouble();

  void _emit(SlippageConfig next) => widget.onChanged(next);

  // ───────────────────────────────────────────── 滑条（跟手关键）

  /// 拖动帧里**只写 ValueNotifier + 输入框**，不调用 setState。
  /// Slider 由 ValueListenableBuilder 单独重建，`GlassCard` / 模式卡 / 说明文字
  /// 全部不参与重绘 —— 这就是"跟手"与"有延迟"的分界线。
  void _onFixedChanged(double v) {
    final clamped = _clampFixed(v);
    _fixedVN.value = clamped;
    final text = SlippageConfig.percentText(clamped);
    // 只有文本真的变了才写 controller：每帧无脑赋值会让 EditableText
    // 反复重建（拖动时的额外开销，用户感知就是"慢半拍"）。
    if (_fixedCtrl.text != text) _fixedCtrl.text = text;
  }

  void _onFixedEnd(double v) {
    final clamped = _clampFixed(v);
    _fixedVN.value = clamped;
    _draggingFixed = false;
    _emit(_c.copyWith(fixedPercent: clamped));
  }

  void _onTipChanged(double v) {
    final clamped = PriorityFee.clampSui(v);
    _tipVN.value = clamped;
    final text = PriorityFee.suiText(clamped);
    if (_tipCtrl.text != text) _tipCtrl.text = text;
  }

  void _onTipEnd(double v) {
    final clamped = PriorityFee.clampSui(v);
    _tipVN.value = clamped;
    _draggingTip = false;
    _emit(_c.copyWith(priorityFeeSui: clamped));
  }

  // ───────────────────────────────────────────── 布局

  @override
  Widget build(BuildContext context) {
    final tr = AppLocalizations.of(context);
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _summaryRow(context),
        if (_expanded) ...[
          const Divider(height: 1),
          const SizedBox(height: AppSpace.gap),
          _buildExpanded(context, tr),
        ],
      ],
    );

    if (widget.flat) return content;

    return GlassCard(
      radius: AppRadius.md,
      padding: const EdgeInsets.fromLTRB(AppSpace.inset, 4, AppSpace.inset, 12),
      child: content,
    );
  }

  /// 收起态一行：`自动  ⚙0.5%          ⚡0 SUI  🛡⌄`
  ///
  /// 优先费被 `Spacer` 推到**最右**（用户要求），破盾图标紧邻其后，
  /// 展开箭头用 18dp 与下方汇率行「更多」完全同尺寸、同右边缘。
  Widget _summaryRow(BuildContext context) {
    final tone = context.tone;
    final applied = _applied;
    final unprotected = SlippageConfig.isUnprotected(applied);
    final isAuto = _c.mode == SlippageMode.auto;
    // 摘要行显示的是**这一单实际会付的**优先费：自动档恒为 0，
    // 手动档是用户设的值。用 `_c.tipSui` 会让切到自动后仍挂着 `$1.72`
    // ——用户 2026-11-08 正是拿这张截图问「为什么没刷新」。
    final tip = _c.effectiveTipSui;

    return InkWell(
      onTap: () => setState(() => _expanded = !_expanded),
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: AppControl.tapTarget),
        child: Row(
          children: [
            // 左侧（模式 + 滑点）：用 Expanded 独占剩余空间，右侧元素才能精确贴边。
            // 不能用 Flexible + Spacer：两者平分 flex，Flexible 用不满的那部分
            // 会变成行尾空白（实测差 1.75dp），这正是"箭头没跑到最右边"的根因。
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _c.modeLabel(),
                      style: context.figure(13,
                          weight: FontWeight.w700,
                          color: isAuto ? tone.accent : tone.text),
                    ),
                    const SizedBox(width: 10),
                    const _Glyph(kind: _GlyphKind.slippage, size: 15),
                    const SizedBox(width: 5),
                    // 数字变化时做一次淡入：切模式的一瞬间，旧值"退场"、
                    // 新值"进场"，变化本身是看得见的。
                    //
                    // 不加 SlideTransition：摘要行是单行定高，上滑位移会
                    // 让文字先出框再回来，切档时看着就是"抖"。
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      transitionBuilder: (child, anim) =>
                          FadeTransition(opacity: anim, child: child),
                      child: Text(
                        '${SlippageConfig.percentText(applied)}%',
                        key: ValueKey(
                            '${_c.mode.name}:${applied.toStringAsFixed(2)}'),
                        style: context.figure(12.5,
                            weight: FontWeight.w700,
                            color: unprotected ? tone.warning : tone.text),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // 右侧：优先费在最右（用户指定），100% 时补破盾。
            _Glyph(
              kind: _GlyphKind.fee,
              size: 15,
              color: unprotected ? tone.textFaint : tone.accent,
            ),
            const SizedBox(width: 5),
            Text(
              tip <= 0
                  ? '0 SUI'
                  : (widget.feeFiatText ?? '${PriorityFee.suiText(tip)} SUI'),
              style: context.figure(12.5,
                  weight: FontWeight.w700,
                  color: unprotected ? tone.textFaint : tone.text),
            ),
            if (unprotected) ...[
              const SizedBox(width: 6),
              _Glyph(kind: _GlyphKind.shieldBroken, size: 15, color: tone.warning),
            ],
            const SizedBox(width: 4),
            // 与下方「更多」同尺寸，保证两个箭头像素级对齐。
            AnimatedRotation(
              turns: _expanded ? 0.5 : 0,
              duration: const Duration(milliseconds: 180),
              child: Icon(Icons.expand_more_rounded, size: 18, color: tone.accent),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExpanded(BuildContext context, AppLocalizations tr) {
    final tone = context.tone;
    final applied = _applied;
    final unprotected = SlippageConfig.isUnprotected(applied);
    final isAuto = _c.mode == SlippageMode.auto;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── 两张模式卡互斥高亮：选中蓝、未选灰 ──────────────────
        Row(
          children: [
            Expanded(
              child: _modeCard(
                context,
                title: tr.t('slippage.auto'),
                subtitle: tr.t('slippage.autoCard'),
                icon: Icons.auto_mode_rounded,
                selected: isAuto,
                onTap: () => _emit(_c.copyWith(mode: SlippageMode.auto)),
              ),
            ),
            const SizedBox(width: AppSpace.tight),
            Expanded(
              child: _modeCard(
                context,
                title: tr.t('slippage.fixed'),
                subtitle: tr.t('slippage.fixedCard'),
                icon: Icons.tune_rounded,
                selected: !isAuto,
                onTap: () => _emit(_c.copyWith(mode: SlippageMode.manual)),
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.gap),

        // 两档内容高度差很大（手动档多两个滑条 + 网络费行）。原来用
        // if/else 直接换控件：点下去那一瞬间整块高度突变，下方按钮跟着
        // 上下跳 —— 这就是用户 2026-11-08 说的「切换的时候会抖动」。
        //
        // 改成两层叠放 + 交叉淡化：Stack 取两档较大高度，切换过程中
        // 外部布局完全不动，只有内容在 fade，不会把页面顶来顶去。
        // AnimatedSwitcher 负责**内容**交叉淡化，AnimatedSize 负责**高度**
        // 平滑过渡：
        //   - 直接 if/else 换控件 = 高度瞬跳，下方按钮被顶一下（用户："会抖动"）；
        //   - 两档都留在树上（Stack + opacity）= 不抖，但无障碍会读到两套
        //     滑条、自动档里其实还"存在"一个看不见的 Slider。
        // 这个组合两头都占：动画期间旧内容淡出、新内容淡入，高度在
        // 180ms 内平滑过渡；settle 之后隐藏的一档**真的从树里移除**。
        AnimatedSize(
          duration: _crossFade,
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          // 高度动画期间允许溢出绘制：硬裁会把正在淡出的文字切成两半。
          clipBehavior: Clip.none,
          child: AnimatedSwitcher(
            duration: _crossFade,
            switchInCurve: Curves.easeOut,
            switchOutCurve: Curves.easeIn,
            transitionBuilder: (child, anim) => FadeTransition(opacity: anim, child: child),
            // 默认 layoutBuilder 用 Alignment.center，矮的一档会垂直居中，
            // 切换瞬间内容像"跳了一下"；改成顶部对齐。
            layoutBuilder: (current, previous) => Stack(
              alignment: Alignment.topLeft,
              children: [
                ...previous,
                ?current,
              ],
            ),
            child: isAuto
                ? KeyedSubtree(
                    key: const ValueKey('auto-controls'),
                    child: SizedBox(
                      width: double.infinity,
                      child: _autoControls(context, tr,
                          applied: applied, unprotected: unprotected),
                    ),
                  )
                : KeyedSubtree(
                    key: const ValueKey('manual-controls'),
                    child: SizedBox(
                      width: double.infinity,
                      child: _manualControls(context, tr),
                    ),
                  ),
          ),
        ),

        const SizedBox(height: AppSpace.gap),
        _protectionBlock(context, tr, applied: applied, unprotected: unprotected),

        if (widget.accentLabel != null) ...[
          const SizedBox(height: 6),
          Text(widget.accentLabel!, style: AppType.micro.copyWith(color: tone.warning)),
        ],

        const SizedBox(height: AppSpace.tight),
        Text(
          tr.t('slippage.officialNote'),
          style: AppType.micro.copyWith(color: tone.textFaint, height: 1.45),
        ),
      ],
    );
  }

  /// 手动档内容：滑点滑条 + 优先费滑条 + 网络费。
  Widget _manualControls(BuildContext context, AppLocalizations tr) {
    final tone = context.tone;
    final applied = _applied;
    final unprotected = SlippageConfig.isUnprotected(applied);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _valueRow(
          context,
          glyph: _GlyphKind.slippage,
          label: tr.t('slippage.fixedLabel'),
          hint: tr.t('slippage.fixedHint'),
          notifier: _fixedVN,
          min: SlippageConfig.minPercent,
          max: SlippageConfig.maxPercent,
          step: 0.1,
          fieldWidth: 84,
          suffix: '%',
          danger: unprotected,
          onStart: () => _draggingFixed = true,
          onChanged: _onFixedChanged,
          onEnd: _onFixedEnd,
          onFieldFocus: (f) => _fixedFocused = f,
          fieldController: _fixedCtrl,
          fieldParser: (text) {
            final v = double.tryParse(text.trim());
            if (v == null || !v.isFinite || v < SlippageConfig.minPercent) {
              return null; // 未输完/非法不写回，保留文本继续编辑。
            }
            return _clampFixed(v);
          },
          fieldEmit: (v) => _emit(_c.copyWith(fixedPercent: v)),
        ),
        const SizedBox(height: AppSpace.gap),
        _valueRow(
          context,
          glyph: _GlyphKind.fee,
          label: tr.t('slippage.tipLabel'),
          hint: tr.t('slippage.tipHint'),
          notifier: _tipVN,
          min: PriorityFee.minSui,
          max: PriorityFee.maxSui,
          step: PriorityFee.stepSui,
          fieldWidth: 88,
          suffix: 'SUI',
          danger: false,
          onStart: () => _draggingTip = true,
          onChanged: _onTipChanged,
          onEnd: _onTipEnd,
          onFieldFocus: (f) => _tipFocused = f,
          fieldController: _tipCtrl,
          fieldParser: (text) {
            final v = double.tryParse(text.trim());
            if (v == null || !v.isFinite || v < 0) return null;
            return PriorityFee.clampSui(v);
          },
          fieldEmit: (v) => _emit(_c.copyWith(priorityFeeSui: v)),
        ),
        if (widget.networkFeeText != null) ...[
          const SizedBox(height: 6),
          Text(
            tr.tArgs('slippage.networkFeeLine', {'value': widget.networkFeeText!}),
            style: AppType.micro.copyWith(color: tone.textFaint),
          ),
        ],
      ],
    );
  }

  /// 自动档内容：大字滑点 + 来源说明 + 优先费归零说明。
  ///
  /// 优先费在这里必须有一行 —— 自动档不收 Tip（[SlippageConfig.effectiveTipSui]
  /// 恒为 0），但摘要行只会从 `$1.72` 变成 `0 SUI`，不解释就等于"数字突然没了"。
  Widget _autoControls(
    BuildContext context,
    AppLocalizations tr, {
    required double applied,
    required bool unprotected,
  }) {
    final tone = context.tone;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 自动档必须把「这个数从哪来」写清楚。
        //
        // 旧版只有一句「自动跟随报价建议滑点 0.5%」，而 0.5% 恰好等于
        // 手动默认值 —— 用户切过来看不到任何变化，自然会认为功能坏了
        // （2026-11-07 原话："切换自动，那上面的那些值怎么没有按自动的来变化"）。
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              // 只做淡入，不做缩放/位移：任何位移动画都会和高度变化叠加，
              // 观感上就是"抖一下"（用户 2026-11-08 的原话）。
              transitionBuilder: (child, anim) => FadeTransition(opacity: anim, child: child),
              child: Text(
                '${SlippageConfig.percentText(applied)}%',
                key: ValueKey('big:${applied.toStringAsFixed(2)}'),
                style: context.figure(26,
                    weight: FontWeight.w800,
                    color: unprotected ? tone.warning : tone.accent),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  tr.t('slippage.autoHint'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.micro.copyWith(color: tone.textSoft, height: 1.35),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          tr.t('slippage.autoSource'),
          style: AppType.micro.copyWith(color: tone.textFaint, height: 1.4),
        ),
        const SizedBox(height: 3),
        Text(
          tr.tArgs('slippage.autoFloorNote', {
            'floor': SlippageConfig.percentText(widget.autoFloorPercent),
            'ceiling': SlippageConfig.percentText(widget.autoCeilingPercent),
          }),
          style: AppType.micro.copyWith(color: tone.textFaint, height: 1.4),
        ),
        // 手动值没丢 —— 明确告知，避免用户以为"我的设置被吃了"。
        const SizedBox(height: 3),
        // 刚手动切过来：把「从多少变成多少」摆出来（accent 色，一眼能看到）。
        // 其余情况只提示手动值被保留，避免用户以为设置被吃掉。
        if (_switchedFromManual != null &&
            (_switchedFromManual! - applied).abs() >= 0.05)
          Text(
            tr.tArgs('slippage.autoSwitched', {
              'from': SlippageConfig.percentText(_switchedFromManual!),
              'to': SlippageConfig.percentText(applied),
            }),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppType.micro.copyWith(
              color: tone.accent,
              fontWeight: FontWeight.w700,
              height: 1.4,
            ),
          )
        else
          Text(
            tr.tArgs('slippage.manualKept', {
              'value': SlippageConfig.percentText(_c.fixed),
            }),
            style: AppType.micro.copyWith(color: tone.textFaint, height: 1.4),
          ),
        // ── 优先费：自动档恒为 0 ──────────────────────────────
        const SizedBox(height: 3),
        if ((_switchedFromTip ?? 0) > 0)
          Text(
            tr.tArgs('slippage.autoTipSwitched', {
              'from': PriorityFee.suiText(_switchedFromTip!),
            }),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppType.micro.copyWith(
              color: tone.accent,
              fontWeight: FontWeight.w700,
              height: 1.4,
            ),
          )
        else
          Text(
            tr.t('slippage.autoTipNote'),
            style: AppType.micro.copyWith(color: tone.textFaint, height: 1.4),
          ),
      ],
    );
  }

  /// 安全状态块：正常=盾；100%=破盾（红黄警示）。
  /// 这段信息**不可折叠**，因为它是"这单到底受不受保护"的唯一说明。
  Widget _protectionBlock(
    BuildContext context,
    AppLocalizations tr, {
    required double applied,
    required bool unprotected,
  }) {
    final tone = context.tone;
    final color = unprotected ? tone.warning : tone.accent;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: unprotected
            ? Border.all(color: color.withValues(alpha: 0.35))
            : null,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _Glyph(
            kind: unprotected ? _GlyphKind.shieldBroken : _GlyphKind.shield,
            size: 16,
            color: color,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  unprotected
                      ? tr.t('slippage.unprotectedTitle')
                      : tr.tArgs('slippage.protectedTitle', {
                          'value': SlippageConfig.percentText(applied),
                        }),
                  style: AppType.micro
                      .copyWith(color: color, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 3),
                Text(
                  unprotected
                      ? tr.t('slippage.unprotectedBody')
                      : tr.tArgs('slippage.protectedBody', {
                          'value': SlippageConfig.percentText(applied),
                        }),
                  style: AppType.micro.copyWith(color: tone.textSoft, height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 选中=蓝底蓝框蓝字，未选=灰底灰字灰图标（用户："自动开启变蓝，右边变灰；
  /// 右边开启则自动变灰"）。两张卡天然互斥，配色把联动做足。
  Widget _modeCard(
    BuildContext context, {
    required String title,
    required String subtitle,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final tone = context.tone;
    final fg = selected ? tone.accent : tone.textFaint;
    return Pressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.md),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: selected ? tone.accent.withValues(alpha: 0.10) : tone.surfaceAlt,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: selected ? tone.accent : tone.line,
            width: selected ? 1.6 : 1,
          ),
        ),
        // 用户："文字跟符号应该对齐，整体偏左了"。
        // 旧版是左对齐 Column（图标贴左、副标题又回到最左），两张卡放一起看着
        // 整块内容向左沉。现在整卡内容居中：图标+标题一组居中，副标题也居中，
        // 两张卡左右留白一致，视觉上不会再往左倒。
        // 勾选图标用 Positioned 浮在右上角，不占 Row 的宽度 —— 否则选中卡
        // 的文字会被它挤离中心，两张卡又会不一样。
        child: Stack(
          children: [
            SizedBox(
              width: double.infinity,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    // 左右各留 14：右边给勾选图标让位，左边对称留白，
                    // 保证图标+标题这组依然居中。
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(icon, size: 15, color: fg),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: AppType.body.copyWith(
                              fontWeight: FontWeight.w700,
                              color: fg,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: AppType.micro.copyWith(color: fg, height: 1.3),
                  ),
                ],
              ),
            ),
            if (selected)
              Positioned(
                top: 0,
                right: 0,
                child: Icon(Icons.check_circle_rounded, size: 14, color: tone.accent),
              ),
          ],
        ),
      ),
    );
  }

  /// 一行「图标 + 标题 + 滑条 + 输入框」。
  ///
  /// 数字**只出现在输入框里**（用户明确不要标题行右上角再挂一个小数值）。
  /// 滑条由 [ValueListenableBuilder] 单独重建，拖动不触发整棵树 `setState`。
  Widget _valueRow(
    BuildContext context, {
    required _GlyphKind glyph,
    required String label,
    required String hint,
    required ValueNotifier<double> notifier,
    required double min,
    required double max,
    required double step,
    required double fieldWidth,
    required String suffix,
    required bool danger,
    required VoidCallback onStart,
    required ValueChanged<double> onChanged,
    required ValueChanged<double> onEnd,
    required ValueChanged<bool> onFieldFocus,
    required TextEditingController fieldController,
    required double? Function(String text) fieldParser,
    required ValueChanged<double> fieldEmit,
  }) {
    final tone = context.tone;
    final accent = danger ? tone.warning : tone.accent;
    final divisions = ((max - min) / step).round().clamp(1, 9999);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _Glyph(kind: glyph, size: 14, color: accent),
            const SizedBox(width: 6),
            Text(label,
                style: AppType.micro
                    .copyWith(color: tone.text, fontWeight: FontWeight.w700)),
          ],
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            Expanded(
              child: SliderTheme(
                // 压缩轨道与拇指，减少拖动时的重绘面积，也让行高更紧凑。
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3,
                  activeTrackColor: accent,
                  inactiveTrackColor: tone.line,
                  thumbColor: accent,
                  overlayColor: accent.withValues(alpha: 0.14),
                  thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                  overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                  trackShape: const RoundedRectSliderTrackShape(),
                ),
                child: ValueListenableBuilder<double>(
                  valueListenable: notifier,
                  builder: (context, value, _) => Slider(
                    value: value.clamp(min, max).toDouble(),
                    min: min,
                    max: max,
                    divisions: divisions,
                    onChangeStart: (_) => onStart(),
                    onChanged: onChanged,
                    onChangeEnd: onEnd,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(
              width: fieldWidth,
              height: AppControl.inputSm,
              child: Focus(
                onFocusChange: onFieldFocus,
                child: TextField(
                  controller: fieldController,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  textAlign: TextAlign.right,
                  style: context.figure(12.5, weight: FontWeight.w700),
                  cursorColor: accent,
                  inputFormatters: [
                    FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                  ],
                  decoration: InputDecoration(
                    isCollapsed: true,
                    filled: true,
                    fillColor: tone.surfaceAlt,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      borderSide: BorderSide.none,
                    ),
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    suffixText: suffix,
                    suffixStyle: AppType.micro.copyWith(color: tone.textFaint),
                  ),
                  onChanged: (text) {
                    final v = fieldParser(text);
                    if (v == null) return;
                    notifier.value = v;
                    fieldEmit(v);
                  },
                ),
              ),
            ),
          ],
        ),
        Text(hint,
            style: AppType.micro.copyWith(color: tone.textFaint, height: 1.4)),
      ],
    );
  }
}

// ---------------------------------------------------------------- 自绘图标

enum _GlyphKind { slippage, fee, shield, shieldBroken }

/// 摘要行 / 滑条标题 / 安全块用的小图标：不依赖外部图片资源，直接自绘。
/// - slippage：轨道 + 中央滑块
/// - fee：闪电（优先加速 / tip）
/// - shield：合拢的盾（有滑点保护）
/// - shieldBroken：中间裂开的盾（100% 无保护）
class _Glyph extends StatelessWidget {
  const _Glyph({required this.kind, required this.size, this.color});

  final _GlyphKind kind;
  final double size;

  /// 为 null 时取主题 accent（保持历史调用点行为）。
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? context.tone.accent;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(painter: _GlyphPainter(kind: kind, color: c)),
    );
  }
}

class _GlyphPainter extends CustomPainter {
  const _GlyphPainter({required this.kind, required this.color});

  final _GlyphKind kind;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.11
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    switch (kind) {
      case _GlyphKind.slippage:
        final y = size.height * 0.5;
        final pad = size.width * 0.08;
        canvas.drawLine(Offset(pad, y), Offset(size.width - pad, y), stroke);
        final rrect = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(size.width * 0.42, y),
            width: size.width * 0.24,
            height: size.height * 0.42,
          ),
          Radius.circular(size.width * 0.09),
        );
        canvas.drawRRect(rrect, fill);
      case _GlyphKind.fee:
        final path = Path()
          ..moveTo(size.width * 0.56, size.height * 0.06)
          ..lineTo(size.width * 0.24, size.height * 0.56)
          ..lineTo(size.width * 0.46, size.height * 0.56)
          ..lineTo(size.width * 0.40, size.height * 0.94)
          ..lineTo(size.width * 0.78, size.height * 0.42)
          ..lineTo(size.width * 0.54, size.height * 0.42)
          ..close();
        canvas.drawPath(path, fill);
      case _GlyphKind.shield:
        canvas.drawPath(_shieldPath(size), stroke);
      case _GlyphKind.shieldBroken:
        canvas.drawPath(_shieldPath(size), stroke);
        // 裂缝：从上沿锯齿状劈到下方尖角，左右两半在视觉上"断开"。
        final w = size.width;
        final h = size.height;
        final crack = Path()
          ..moveTo(w * 0.55, h * 0.10)
          ..lineTo(w * 0.44, h * 0.40)
          ..lineTo(w * 0.60, h * 0.46)
          ..lineTo(w * 0.46, h * 0.90);
        canvas.drawPath(
          crack,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = size.width * 0.13
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
    }
  }

  Path _shieldPath(Size size) {
    final w = size.width;
    final h = size.height;
    return Path()
      ..moveTo(w * 0.5, h * 0.07)
      ..lineTo(w * 0.88, h * 0.24)
      ..lineTo(w * 0.88, h * 0.52)
      ..quadraticBezierTo(w * 0.88, h * 0.82, w * 0.5, h * 0.94)
      ..quadraticBezierTo(w * 0.12, h * 0.82, w * 0.12, h * 0.52)
      ..lineTo(w * 0.12, h * 0.24)
      ..close();
  }

  @override
  bool shouldRepaint(covariant _GlyphPainter old) =>
      old.color != color || old.kind != kind;
}
