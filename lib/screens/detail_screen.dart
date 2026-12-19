import '../widgets/sheets.dart';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/note_module.dart';
import '../core/object_kinds.dart';
import '../core/sui_api.dart';
import '../core/tx_kinds.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/liquid_tabs.dart';
import '../theme/page_transitions.dart';
import '../widgets/common.dart';
import 'address_screen.dart';
import 'checkpoint_screen.dart';

enum DetailKind { transaction, checkpoint, address, object }

/// 交易详情的分区。
///
/// 用户诉求：「我点开了一个我们制作钱包的某个交易详情，
/// 和 okx 的浏览器里面的交易详情，你可以自己看看」。
///
/// OKX 浏览器的交易详情是**五个分区**：
/// 概览 / 输入 / 交易 / 余额变化 / 对象变化。
/// 之前这里是一根长长的单列页面，什么都堆在一起，
/// 用户要找「余额变化」得往下划好几屏。
///
/// 现在改成顶部标签栏 + 单一分区内容。
///
/// | 分区 | 回答什么问题 |
/// |------|-------------|
/// | 概览 | 这笔交易是什么、成没成、谁发起、花了多少 gas |
/// | 输入 | 这笔交易消耗掉了哪些东西（PTB inputs） |
/// | 交易 | 这笔交易执行了哪些指令（PTB commands） |
/// | 余额变化 | 谁的哪个代币变了多少 |
/// | 对象变化 | 哪些链上对象被创建 / 删除 / 转移 |
enum _TxSection {
  overview('detail.section.overview', 'detail.tab.overview', Icons.dashboard_outlined),
  inputs('detail.section.inputs', 'detail.tab.inputs', Icons.download_outlined),
  commands('detail.section.commands', 'detail.tab.commands', Icons.bolt_outlined),
  balances('detail.section.balances', 'detail.tab.balances', Icons.swap_vert_rounded),
  objects('detail.section.objects', 'detail.tab.objects', Icons.inventory_2_outlined);

  const _TxSection(this.labelKey, this.tabKey, this.icon);

  /// 分区标题（正文用，完整说法）。
  final String labelKey;

  /// 顶部分段条用的短标签。
  ///
  /// 五个分段等分宽度，360dp 屏上每段只有 64dp：`余额变化`（4 字 + 图标）
  /// 刚好把分段撑满，`FittedBox` 再把字压小 —— 结果就是「余额变化」和
  /// 「对象变化」两段紧贴在一起、字号还比左边三段的更小。分段条里用
  /// `余额 / 对象` 就够读，完整说法留给下面的分区标题。
  final String tabKey;

  final IconData icon;

  String get label => AppLocalizations.tOf(labelKey);

  String get tabLabel => AppLocalizations.tOf(tabKey);
}

/// 交易 / 区块 / 对象详情。
///
/// 旧版本交易页会因为「某个自定义事件无法推算布局」整页报错，
/// 也会把代币与 NFT 变动藏起来。现在：
/// - 事件查询独立降级，查询失败只影响事件区块；
/// - 代币变动按地址聚合后逐条列出，正负号与颜色一眼可辨；
/// - NFT / 对象变动单独一块，标明「新建 / 转移 / 删除」；
/// - 地址可点进资产页，哈希 / 对象 ID 一键复制。
class DetailScreen extends StatefulWidget {
  const DetailScreen({super.key, required this.controller, required this.kind, required this.value});
  final WalletController controller;
  final DetailKind kind;
  final String value;

  @override
  State<DetailScreen> createState() => _DetailScreenState();
}

class _DetailScreenState extends State<DetailScreen> {
  bool loading = true;
  String? error;
  TransactionDetail? transaction;
  List<TxEventItem> events = [];
  List<ActivityItem> addressActivities = [];
  ChainObject? object;
  String? onChainMemo;

  /// 交易详情当前选中的分区。
  ///
  /// 用户诉求：「我点开了一个我们制作钱包的某个交易详情，
  /// 和 okx 的浏览器里面的交易详情，你可以自己看看」。
  ///
  /// OKX 浏览器的交易详情是**五个分区**：
  /// 概览 / 输入 / 交易 / 余额变化 / 对象变化。
  /// 之前这里是一根长长的单列页面，什么都堆在一起，
  /// 用户要找「余额变化」得往下划好几屏。
  ///
  /// 现在改成顶部标签栏 + 单一分区内容。
  _TxSection _section = _TxSection.overview;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final network = widget.controller.network;
      switch (widget.kind) {
        case DetailKind.transaction:
          // ⚠️ 事件查询与交易详情**并行**发起。
          //
          // 原来是串行的：先等 transactionDetail 返回，再发 transactionEvents，
          // 两个 HTTP 请求首尾相接 —— 打开详情页慢一倍。
          //
          // 事件可能因为节点无法解析自定义布局而失败，但它是**独立降级**的
          // （失败只影响事件区块），所以并行没有风险。
          final results = await Future.wait<Object?>([
            SuiApi.instance.transactionDetail(widget.value, network: network),
            SuiApi.instance.transactionEvents(widget.value, network: network)
                .catchError((_) => <TxEventItem>[]),
          ]);
          transaction = results[0] as TransactionDetail?;
          if (transaction == null) throw const SuiApiException('error.txNotFound');
          events = results[1] as List<TxEventItem>;
          onChainMemo = NoteModule.messageFromTypedEvents(events);
        case DetailKind.checkpoint:
          // 区块详情已独立成页（CheckpointScreen），这里不再重复拉取。
          break;
        case DetailKind.object:
          object = await SuiApi.instance.object(widget.value, network: network);
          if (object == null) throw const SuiApiException('error.objectNotFound');
        case DetailKind.address:
          final page = await SuiApi.instance.transactions(address: widget.value, network: network, count: 20);
          addressActivities = page.items;
      }
      if (!mounted) return;
      setState(() => loading = false);
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = exception.toString();
      });
    }
  }

  Future<void> _editMemo() async {
    final input = TextEditingController(text: widget.controller.memoFor(widget.value) ?? '');
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('detail.editMemo')),
        content: TextField(
          controller: input,
          autofocus: true,
          maxLength: 120,
          maxLines: 3,
          decoration: InputDecoration(hintText: context.tr('detail.memoLocalHint')),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text(context.tr('common.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, input.text),
            child: Text(context.tr('common.save')),
          ),
        ],
      ),
    );
    input.dispose();
    if (result == null || !mounted) return;
    await widget.controller.updateMemo(widget.value, result);
    if (mounted) setState(() {});
  }

  String get _title => switch (widget.kind) {
        DetailKind.transaction => context.tr('detail.pageTitleTx'),
        DetailKind.checkpoint => context.tr('detail.pageTitleCheckpoint'),
        DetailKind.address => context.tr('detail.pageTitleAddress'),
        DetailKind.object => context.tr('detail.pageTitleObject'),
      };

  @override
  Widget build(BuildContext context) {
    if (widget.kind == DetailKind.address) {
      return AddressScreen(controller: widget.controller, address: widget.value);
    }
    // 区块详情独立成页：区块头 / epoch 时间线 / 交易 / 验证者签名列表
    // 都在 CheckpointScreen 里实现，这里只做路由。
    if (widget.kind == DetailKind.checkpoint) {
      final sequence = int.tryParse(widget.value);
      if (sequence == null) {
        return Scaffold(
          appBar: AppBar(title: Text(_title)),
          body: AppBackground(
            child: SafeArea(
              top: false,
              child: MessageView(
                icon: Icons.search_off_rounded,
                title: context.tr('detail.noDataYet'),
                message: widget.value,
              ),
            ),
          ),
        );
      }
      return CheckpointScreen(controller: widget.controller, sequence: sequence);
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(_title),
        actions: [
          if (widget.kind == DetailKind.transaction)
            IconButton(
              tooltip: context.tr('detail.copyHash'),
              onPressed: () => copyToClipboard(
                context,
                widget.value,
                message: context.tr('detail.txHashCopied'),
              ),
              icon: const Icon(Icons.copy_rounded, size: 19),
            ),
          IconButton(onPressed: load, icon: const Icon(Icons.refresh_rounded, size: 20)),
        ],
      ),
      body: AppBackground(
        child: SafeArea(
          top: false,
          child: loading
              ? SkeletonList(
                  lines: widget.kind == DetailKind.transaction ? 7 : 5,
                  label: context.tr('detail.fetchingData'),
                )
              : error != null
                  ? MessageView(
                      icon: Icons.search_off_rounded,
                      title: context.tr('detail.noDataYet'),
                      message: error!,
                      actionLabel: context.tr('common.retry'),
                      onAction: load,
                    )
                  : RefreshIndicator(
                      onRefresh: load,
                      color: context.tone.accent,
                      child: ListView(
                        physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
                        padding: const EdgeInsets.fromLTRB(AppSpace.page, 4, AppSpace.page, 40),
                        children: switch (widget.kind) {
                          DetailKind.transaction => _transactionBody(transaction!),
                          _ => _objectBody(object!),
                        },
                      ),
                    ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 交易
  // ---------------------------------------------------------------------------

  /// 顶部分区标签栏。
  ///
  /// 改自绘的「点一下换底色」：五个分区之间没有位置关系，切换只能是跳变。
  /// [LiquidTabs] 让滑块有一个连续位置，点哪儿都是从当前位置滑过去。
  Widget _sectionTabs(Tone tone) {
    return LiquidTabs<_TxSection>(
      value: _section,
      height: 38,
      outerPadding: 2,
      onChanged: (next) {
        if (next == _section) return;
        setState(() => _section = next);
      },
      tabs: [
        for (final section in _TxSection.values)
          LiquidTab(value: section, label: section.tabLabel, icon: section.icon),
      ],
    );
  }

  List<Widget> _transactionBody(TransactionDetail tx) {
    // 先给结论：这笔交易是什么类型、做了什么。
    // 参考 OKX 浏览器 —— 用户打开详情页第一眼要看到的是「发生了什么」，
    // 而不是一堆 type 字符串和哈希。
    final insight = classifyTransaction(tx);

    // 状态头 + 人话结论在**所有分区**都要有 ——
    // 用户切到「余额变化」时，不应该看不出这笔交易成没成。
    return [
      _statusHero(
        success: tx.success,
        title: tx.success
            ? context.tr('detail.txSuccess')
            : context.tr('detail.txFailed'),
        subtitle: formatTime(tx.timestamp, locale: context.langCode),
        trailing: tx.checkpoint == null
            ? null
            : 'Checkpoint #${formatInt(tx.checkpoint)}',
      ),
      const SizedBox(height: 14),
      _txInsightCard(insight),
      const SizedBox(height: 14),
      _sectionTabs(context.tone),
      const SizedBox(height: 16),
      // 分区内容同样要有「切换」这件事发生：淡出旧内容、新内容从下方 3.5% 浮上来。
      // 直接把 5 个分区的 widget 平铺换掉，点标签就像整页刷新了一次。
      AnimatedSwitcher(
        duration: const Duration(milliseconds: 280),
        switchInCurve: AppMotionCurves.flow,
        // 旧内容必须**很快**消失。早先给到 0.6，90ms 那一帧新旧两套列表
        // 大面积叠在一起，文字互相压 —— 读起来不是「切换」，是画面花掉了。
        // 0.2 意味着 170ms 的退场里前 34ms 就淡完，肉眼只看到新内容在动。
        switchOutCurve: const Interval(0.78, 1, curve: Curves.easeOut),
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topCenter,
          children: [...previous, ?current],
        ),
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: Tween<Offset>(begin: const Offset(0, 0.035), end: Offset.zero).animate(anim),
            child: child,
          ),
        ),
        child: KeyedSubtree(
          key: ValueKey(_section),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: switch (_section) {
              _TxSection.overview => _overviewSection(tx),
              _TxSection.inputs => _inputsSection(tx),
              _TxSection.commands => _commandsSection(tx),
              _TxSection.balances => _balancesSection(tx),
              _TxSection.objects => _objectsSection(tx),
            },
          ),
        ),
      ),
    ];
  }

  // ── 概览 ──
  List<Widget> _overviewSection(TransactionDetail tx) {
    final tone = context.tone;
    final memo = onChainMemo ?? widget.controller.memoFor(widget.value);
    return [
      SectionTitle(context.tr('detail.txInfo')),
      const SizedBox(height: 10),
      GlassCard(
        radius: AppRadius.md,
        child: Column(
          children: [
            CopyableText(value: tx.digest, label: context.tr('detail.txHash')),
            const Divider(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  SizedBox(
                    width: 92,
                    child: Text(
                      context.tr('detail.senderLabel'),
                      style: TextStyle(fontSize: 12.5, color: tone.textFaint),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: tx.sender == null
                          ? Text(
                              context.tr('detail.systemLabel'),
                              style: TextStyle(fontSize: 12.5, color: tone.textSoft),
                            )
                          : AddressLink(address: tx.sender!, controller: widget.controller, head: 8, tail: 6, showIcon: true),
                    ),
                  ),
                  if (tx.sender != null) CopyButton(value: tx.sender!),
                ],
              ),
            ),
            // ── 接收方 ──
            //
            // 用户反馈「那个什么发送方，接收方，没有明确显示啊」——
            // 一笔转账只显示发送方，看不出钱给了谁。
            //
            // 数据来自 balanceChanges 里净增为正的地址（已在 API 层去重、
            // 并排除发送方本人）。多个接收方（分发场景）逐个列出。
            if (tx.recipients.isNotEmpty) ...[
              const Divider(height: 14),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 92,
                      child: Text(
                        context.tr('detail.recipientLabel'),
                        style: TextStyle(fontSize: 12.5, color: tone.textFaint),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          for (final r in tx.recipients)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 3),
                              child: AddressLink(
                                address: r,
                                controller: widget.controller,
                                head: 8,
                                tail: 6,
                                showIcon: true,
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (tx.recipients.length == 1) CopyButton(value: tx.recipients.first),
                  ],
                ),
              ),
            ],
            const Divider(height: 14),
            DetailRow(label: 'Checkpoint', value: tx.checkpoint == null ? '—' : '#${formatInt(tx.checkpoint)}'),
            const Divider(height: 14),
            DetailRow(label: 'Epoch', value: tx.epoch == null ? '—' : '${tx.epoch}'),
            const Divider(height: 14),
            DetailRow(label: context.tr('detail.execTime'), value: _fullTime(tx.timestamp)),
            // 「Gas 代付」只在**别人替你付**的时候才显示。
            //
            // 自己付 gas 时 gasSponsor == sender，这一行就是把上面的
            // 「发送方」原样再抄一遍 —— 用户看到的是同一个长地址出现两次，
            // 以为页面出错。截图里就是这样。
            if (tx.gasSponsor != null &&
                tx.sender != null &&
                tx.gasSponsor!.toLowerCase() != tx.sender!.toLowerCase()) ...[
              const Divider(height: 14),
              DetailRow(label: context.tr('detail.gasSponsor'), value: tx.gasSponsor!, monospace: true),
            ],
          ],
        ),
      ),
      if (memo != null) ...[
        const SizedBox(height: 16),
        SectionTitle(context.tr('detail.memoLabel')),
        const SizedBox(height: 10),
        GlassCard(
          radius: AppRadius.md,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.sticky_note_2_outlined, size: 16, color: tone.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Tag(
                          onChainMemo != null
                              ? context.tr('detail.memoOnChain')
                              : context.tr('detail.memoLocalOnly'),
                          color: onChainMemo != null ? tone.success : tone.textSoft,
                        ),
                        const Spacer(),
                        if (onChainMemo == null)
                          InkWell(
                            onTap: _editMemo,
                            child: Padding(
                              padding: const EdgeInsets.all(4),
                              child: Icon(Icons.edit_outlined, size: 14, color: tone.textFaint),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(memo, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, height: 1.5)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 18),
      SectionTitle(context.tr('detail.gasSummary')),
      const SizedBox(height: 10),
      GlassCard(
        radius: AppRadius.md,
        child: Column(
          children: [
            DetailRow(
              label: context.tr('detail.gasActual'),
              value: '${formatMist(tx.gasUsed.toString())} SUI',
            ),
            const Divider(height: 14),
            DetailRow(
              label: context.tr('detail.gasBudgetLabel'),
              value: '${formatMist(tx.gasBudget.toString())} SUI',
            ),
            const Divider(height: 14),
            DetailRow(
              label: context.tr('detail.gasUnitPrice'),
              value: '${formatInt(tx.gasPrice)} MIST',
            ),
            const Divider(height: 14),
            DetailRow(
              label: context.tr('detail.gasCompute'),
              value: '${formatInt(tx.computation)} MIST',
            ),
            const Divider(height: 14),
            DetailRow(
              label: context.tr('detail.gasStorage'),
              value: '${formatInt(tx.storage)} MIST',
            ),
            const Divider(height: 14),
            DetailRow(
              label: context.tr('detail.storageRebate'),
              value: '-${formatInt(tx.rebate)} MIST',
              valueColor: AppColors.down,
            ),
            const Divider(height: 14),
            // 净费用 = 计算费 + 存储费 − 存储返还。
            // **这个数字链上没有**，是前端算的（OKX 浏览器也是这么做的）：
            // 存储返还是链上「删除旧数据退你钱」的部分，所以净额可能比计算费还小。
            DetailRow(
              label: context.tr('detail.netGas'),
              value: '${formatMist((tx.computation + tx.storage - tx.rebate).toString())} SUI',
              valueColor: AppColors.down,
            ),
          ],
        ),
      ),
    ];
  }

  // ── 输入 ──
  List<Widget> _inputsSection(TransactionDetail tx) {
    final tone = context.tone;
    if (tx.inputs.isEmpty) {
      return [
        SectionTitle(context.tr('detail.section.inputs')),
        const SizedBox(height: 10),
        _hintCard(context.tr('detail.noTxInputs')),
      ];
    }
    return [
      SectionTitle(
        context.tr('detail.section.inputs'),
        subtitle: context.trArgs('detail.txInputsCount', {'count': '${tx.inputs.length}'}),
      ),
      const SizedBox(height: 10),
      for (final input in tx.inputs)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: GlassCard(
            radius: AppRadius.md,
            padding: const EdgeInsets.fromLTRB(13, 11, 13, 11),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: tone.surfaceAlt,
                    borderRadius: BorderRadius.circular(AppRadius.xs),
                  ),
                  child: Icon(_inputIcon(input.type), size: 15, color: tone.textSoft),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _inputLabel(input),
                        style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                      ),
                      const SizedBox(height: 3),
                      if (input.address != null && input.address!.isNotEmpty)
                        AddressLink(
                          address: input.address!,
                          controller: widget.controller,
                          head: 8,
                          tail: 6,
                        )
                      else
                        Text(
                          input.typeName ?? input.detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 10.5, fontFamily: 'monospace', color: tone.textFaint),
                        ),
                    ],
                  ),
                ),
                if (input.mutable)
                  Tag(context.tr('detail.inputMutable'), color: tone.warning),
              ],
            ),
          ),
        ),
    ];
  }

  IconData _inputIcon(String type) => switch (type) {
        'Pure' => Icons.tag_rounded,
        'MoveValue' => Icons.numbers_rounded,
        'OwnedOrImmutable' => Icons.account_balance_wallet_outlined,
        'SharedInput' => Icons.hub_outlined,
        'Receiving' => Icons.move_to_inbox_outlined,
        'BalanceWithdraw' => Icons.savings_outlined,
        _ => Icons.help_outline_rounded,
      };

  String _inputLabel(TxInput input) => switch (input.type) {
        'Pure' => context.tr('detail.inputPure'),
        'MoveValue' => context.tr('detail.inputMoveValue'),
        'OwnedOrImmutable' => context.tr('detail.inputOwned'),
        'SharedInput' => context.tr('detail.inputShared'),
        'Receiving' => context.tr('detail.inputReceiving'),
        'BalanceWithdraw' => context.tr('detail.inputWithdraw'),
        _ => input.type,
      };

  // ── 交易（指令序列） ──
  List<Widget> _commandsSection(TransactionDetail tx) {
    final tone = context.tone;
    if (tx.commands.isEmpty && tx.moveCalls.isEmpty) {
      return [
        SectionTitle(context.tr('detail.section.commands')),
        const SizedBox(height: 10),
        _hintCard(context.tr('detail.noTxCommands')),
      ];
    }
    return [
      // PTB 指令清单：按链上原始顺序列出每一步。
      // 只列 MoveCall 是不够的 —— SplitCoins 决定资金怎么分、
      // TransferObjects 决定东西发给谁，这些同样是「这笔交易做了什么」的核心。
      if (tx.commands.isNotEmpty) ...[
        SectionTitle(context.tr('detail.section.commands')),
        const SizedBox(height: 10),
        _commandCard(tx.commands),
      ],
      if (tx.moveCalls.isNotEmpty) ...[
        const SizedBox(height: 18),
        SectionTitle(context.tr('detail.calledMethods')),
        const SizedBox(height: 10),
        GlassCard(
          radius: AppRadius.md,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.bolt_rounded, size: 15, color: tone.accent),
                  const SizedBox(width: 5),
                  Text(
                    context.tr('detail.calledMethods'),
                    style: TextStyle(fontSize: 11.5, color: tone.textFaint, fontWeight: FontWeight.w700),
                  ),
                  const Spacer(),
                  Text(tx.kindLabel, style: TextStyle(fontSize: 10.5, color: tone.textFaint)),
                ],
              ),
              const SizedBox(height: 8),
              for (final call in tx.moveCalls)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          '${shortAddress(call.package, head: 6, tail: 4)}::${call.module}::${call.function}',
                          style: const TextStyle(fontSize: 12, fontFamily: 'monospace', fontWeight: FontWeight.w600, height: 1.5),
                        ),
                      ),
                      Tag(call.action, color: tone.accent),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 18),
      SectionTitle(
        context.tr('detail.events'),
        subtitle: events.isEmpty
            ? context.tr('detail.eventsEmptyOrUnparsed')
            : context.trArgs('detail.eventsCount', {'count': '${events.length}'}),
      ),
      const SizedBox(height: 10),
      if (events.isEmpty)
        _hintCard(context.tr('detail.eventsEmptyHint'))
      else
        for (final event in events)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _eventTile(event),
          ),
    ];
  }

  // ── 余额变化 ──
  List<Widget> _balancesSection(TransactionDetail tx) {
    final tone = context.tone;
    final groups = tx.balanceGroups;
    if (groups.isEmpty) {
      return [
        SectionTitle(context.tr('detail.section.balances')),
        const SizedBox(height: 10),
        _hintCard(context.tr('detail.noTokenChanges')),
      ];
    }
    return [
      SectionTitle(
        context.tr('detail.section.balances'),
        subtitle: context.trArgs('detail.txBalanceGroups', {'count': '${groups.length}'}),
      ),
      const SizedBox(height: 10),
      for (final group in groups)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: GlassCard(
            radius: AppRadius.md,
            padding: const EdgeInsets.fromLTRB(13, 11, 13, 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    TokenAvatar(
                      symbol: group.symbol,
                      iconUrl: TokenRegistry.metaOf(group.coinType)?.iconUrl,
                      coinType: group.coinType,
                      size: 28,
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Row(
                        children: [
                          Flexible(
                            child: Text(
                              group.symbol,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800),
                            ),
                          ),
                          const SizedBox(width: 5),
                          if (TokenRegistry.metaOf(group.coinType)?.verified == true)
                            Icon(Icons.verified_rounded, size: 12, color: tone.accent),
                        ],
                      ),
                    ),
                    Text(
                      '${group.net > BigInt.zero ? '+' : '-'}${formatMist(group.net.abs().toString(), coinType: group.coinType)}',
                      style: context.money(
                        14,
                        weight: FontWeight.w800,
                        color: group.net > BigInt.zero ? AppColors.down : tone.text,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                // 每个地址的增减明细。
                for (final change in group.changes)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Row(
                      children: [
                        Expanded(
                          child: AddressLink(
                            address: change.owner,
                            controller: widget.controller,
                            head: 6,
                            tail: 5,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${change.amount > BigInt.zero ? '+' : '-'}${formatMist(change.amount.abs().toString(), coinType: group.coinType)}',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: change.amount > BigInt.zero ? AppColors.down : tone.textSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
    ];
  }

  // ── 对象变化 ──
  List<Widget> _objectsSection(TransactionDetail tx) {
    final tone = context.tone;
    final objects = tx.objectTransfers;
    final packages = tx.packages;
    if (objects.isEmpty && packages.isEmpty) {
      return [
        SectionTitle(context.tr('detail.section.objects')),
        const SizedBox(height: 10),
        _hintCard(context.tr('detail.noObjectChanges')),
      ];
    }
    return [
      if (objects.isNotEmpty) ...[
        SectionTitle(
          context.tr('detail.nftObjects'),
          subtitle: context.tr('detail.nftObjectsSubtitle'),
        ),
        const SizedBox(height: 10),
        for (final object in objects.take(12))
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: GlassCard(
              radius: AppRadius.md,
              padding: const EdgeInsets.fromLTRB(13, 11, 13, 11),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => DetailScreen(controller: widget.controller, kind: DetailKind.object, value: object.address)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: tone.surfaceAlt, borderRadius: BorderRadius.circular(AppRadius.xs)),
                    child: Icon(Icons.auto_awesome_rounded, size: 15, color: tone.textSoft),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(object.name ?? object.typeName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 3),
                        Text(shortAddress(object.address, head: 8, tail: 6), style: TextStyle(fontSize: 10, fontFamily: 'monospace', color: tone.textFaint)),
                      ],
                    ),
                  ),
                  if (object.created)
                    Tag(context.tr('detail.tagCreated'), color: tone.success)
                  else if (object.deleted)
                    Tag(context.tr('detail.tagDeleted'), color: tone.danger)
                  else
                    Tag(context.tr('detail.tagTransferred'), color: tone.textSoft),
                ],
              ),
            ),
          ),
      ],
      if (packages.isNotEmpty) ...[
        const SizedBox(height: 18),
        SectionTitle(context.tr('detail.publishedPackages')),
        const SizedBox(height: 10),
        for (final package in packages)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: GlassCard(
              radius: AppRadius.md,
              child: Row(
                children: [
                  Icon(Icons.memory_rounded, size: 18, color: tone.accent),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(package.modules.join(' · '), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 3),
                        Text(package.address, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10, fontFamily: 'monospace', color: tone.textFaint)),
                      ],
                    ),
                  ),
                  CopyButton(value: package.address),
                ],
              ),
            ),
          ),
      ],
    ];
  }
  Widget _eventTile(TxEventItem event) {
    final tone = context.tone;
    final json = event.json;
    return GlassCard(
      radius: AppRadius.md,
      padding: const EdgeInsets.fromLTRB(13, 11, 13, 11),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.radio_button_checked_rounded, size: 12, color: tone.accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  event.shortType,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, fontFamily: 'monospace', fontWeight: FontWeight.w700),
                ),
              ),
              if (json != null)
                IconButton(
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                  padding: EdgeInsets.zero,
                  onPressed: () => showLiquidSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (sheetContext) => SafeArea(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(event.shortType, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, fontFamily: 'monospace')),
                            const SizedBox(height: 10),
                            Flexible(
                              child: SingleChildScrollView(
                                child: SelectableText(
                                  const JsonEncoder.withIndent('  ').convert(json),
                                  style: const TextStyle(fontSize: 11, fontFamily: 'monospace', height: 1.55),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  icon: Icon(Icons.expand_more_rounded, size: 16, color: tone.textFaint),
                ),
            ],
          ),
          if (json != null) ...[
            const SizedBox(height: 4),
            Text(
              _eventSummary(json),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: tone.textFaint, fontFamily: 'monospace', height: 1.5),
            ),
          ] else
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                context.tr('detail.eventLayoutUnknown'),
                style: TextStyle(fontSize: 10.5, color: tone.textFaint),
              ),
            ),
        ],
      ),
    );
  }

  String _eventSummary(Map<String, dynamic> json) {
    final entries = json.entries.take(3).map((e) {
      final value = e.value;
      final text = value is Map || value is List ? '…' : '$value';
      return '${e.key}: ${text.length > 28 ? '${text.substring(0, 28)}…' : text}';
    });
    return entries.join('  ·  ');
  }

  // ---------------------------------------------------------------------------
  // 对象
  // ---------------------------------------------------------------------------

  List<Widget> _objectBody(ChainObject object) {
    final tone = context.tone;
    final pretty = const JsonEncoder.withIndent('  ').convert(object.contents ?? <String, dynamic>{});
    // 识别这个对象「是什么」和「谁拥有它」——
    // 用户反馈「什么对象我也完全不懂」，光丢 type 字符串没人看得懂。
    final insight = identifyObject(object, ownerTypeName: object.ownerType);
    return [
      if (object.imageUrl != null)
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          child: Image.network(
            object.imageUrl!,
            height: 260,
            width: double.infinity,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        )
      else
        _statusHero(success: true, title: object.displayName, subtitle: objectTypeName(object)),
      const SizedBox(height: 16),
      // ── 人话层：这是什么 / 谁拥有 / 能干嘛 ──
      _objectInsightCard(insight),
      const SizedBox(height: 14),
      GlassCard(
        radius: AppRadius.md,
        child: Column(
          children: [
            CopyableText(value: object.id, label: context.tr('detail.objectId')),
            const Divider(height: 14),
            DetailRow(label: context.tr('detail.type'), value: object.type ?? '—', monospace: true),
            const Divider(height: 14),
            DetailRow(label: context.tr('detail.version'), value: '${object.version}'),
            const Divider(height: 14),
            CopyableText(value: object.digest, label: context.tr('detail.latestTx')),
            if (object.owner != null) ...[
              const Divider(height: 14),
              DetailRow(label: context.tr('detail.owner'), value: object.owner!, monospace: true),
            ],
          ],
        ),
      ),
      const SizedBox(height: 20),
      SectionTitle(context.tr('detail.onchainContents')),
      const SizedBox(height: 10),
      GlassCard(
        radius: AppRadius.md,
        child: SizedBox(
          width: double.infinity,
          child: SelectableText(
            pretty,
            style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, height: 1.6, color: tone.textSoft),
          ),
        ),
      ),
    ];
  }

  /// 对象「这是什么 / 谁拥有 / 能干嘛」的人话卡片。
  ///
  /// 这是本次重做的核心：Sui 的对象模型对新手极不友好，
  /// 同一个页面上要同时给出「技术类型」和「人能懂的解释」。
  Widget _objectInsightCard(ObjectInsight insight) {
    final tone = context.tone;
    final kind = insight.kind;
    return GlassCard(
      radius: AppRadius.md,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: kind.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Icon(kind.icon, size: 20, color: kind.accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      kind.label,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: tone.text,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      insight.typeLabel,
                      style: context.mono(11, color: tone.textFaint),
                    ),
                  ],
                ),
              ),
              Tag(ownershipLabel(insight.ownership), color: kind.accent),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            kind.explain,
            style: TextStyle(fontSize: 12.5, height: 1.6, color: tone.textSoft),
          ),
          const SizedBox(height: 10),
          // 归属解释：让「公共对象」这类词不再是无解释的术语。
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: tone.surfaceHigh,
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Text(
              ownershipExplain(insight.ownership),
              style: TextStyle(fontSize: 11.5, height: 1.55, color: tone.textFaint),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 组件
  // ---------------------------------------------------------------------------

  /// 交易「人话结论」卡片。
  ///
  /// 参考 OKX 区块浏览器：详情页顶部先给结论（这笔交易是什么类型、做了什么），
  /// 再给该类型专属的重点字段，最后才展开技术明细。
  /// 用户抱怨「我看不懂」，根因就是技术字段直接糊在脸上，没有结论层。
  Widget _txInsightCard(TxInsight insight) {
    final tone = context.tone;
    return GlassCard(
      radius: AppRadius.md,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: insight.accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Icon(insight.icon, size: 20, color: insight.accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      insight.title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: tone.text,
                        height: 1.2,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      insight.category.name,
                      style: context.mono(10.5, color: tone.textFaint),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            insight.summary,
            style: TextStyle(fontSize: 12.5, height: 1.6, color: tone.textSoft),
          ),
          // 该类型专属的重点字段：转账给谁 / 调用了哪个函数 / 铸了什么。
          if (insight.highlights.isNotEmpty) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
              decoration: BoxDecoration(
                color: tone.surfaceHigh,
                borderRadius: BorderRadius.circular(AppRadius.sm),
              ),
              child: Column(
                children: [
                  for (var i = 0; i < insight.highlights.length; i++) ...[
                    if (i > 0) const SizedBox(height: 8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 78,
                          child: Text(
                            insight.highlights[i].$1,
                            style: TextStyle(
                              fontSize: 11,
                              color: tone.textFaint,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            insight.highlights[i].$2,
                            style: context.mono(11, color: tone.text),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// PTB 指令清单卡片。
  Widget _commandCard(List<TxCommand> commands) {
    final tone = context.tone;
    return GlassCard(
      radius: AppRadius.md,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.account_tree_outlined, size: 15, color: tone.accent),
              const SizedBox(width: 5),
              Text(
                _t(context, 'detail.commandsTitle', '指令清单', 'Instructions'),
                style: TextStyle(fontSize: 11.5, color: tone.textFaint, fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              Text(
                '${commands.length}',
                style: TextStyle(fontSize: 10.5, color: tone.textFaint, fontFeatures: const [FontFeature.tabularFigures()]),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            _t(context, 'detail.commandsSub', '按链上原始顺序列出这笔交易执行的每一步', 'Every step of this transaction, in on-chain order'),
            style: TextStyle(fontSize: 10.5, color: tone.textFaint, height: 1.45),
          ),
          const SizedBox(height: 10),
          for (var i = 0; i < commands.length; i++) _commandRow(i, commands[i]),
        ],
      ),
    );
  }

  Widget _commandRow(int index, TxCommand command) {
    final tone = context.tone;
    final isCall = command.isMoveCall;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 22,
            child: Text(
              '$index',
              style: TextStyle(
                fontSize: 10.5,
                color: tone.textFaint,
                fontFamily: 'monospace',
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      command.label,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isCall ? tone.text : tone.textSoft,
                        fontWeight: FontWeight.w700,
                        fontFamily: 'monospace',
                      ),
                    ),
                    if (command.detail.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          command.detail,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.mono(10.5, color: tone.textFaint),
                        ),
                      ),
                    ],
                  ],
                ),
                if (isCall && command.package.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    '${shortAddress(command.package, head: 6, tail: 4)}::${command.module}::${command.function}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.mono(10, color: tone.textFaint),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _statusHero({required bool success, required String title, required String subtitle, String? trailing}) {
    final tone = context.tone;
    final color = success ? context.tone.success : context.tone.danger;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
      decoration: BoxDecoration(
        color: tone.surface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: color.withValues(alpha: 0.12), shape: BoxShape.circle),
            child: Icon(success ? Icons.check_rounded : Icons.close_rounded, color: color, size: 24),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, letterSpacing: -0.3)),
                const SizedBox(height: 3),
                Text(subtitle, style: TextStyle(fontSize: 11.5, color: tone.textFaint)),
              ],
            ),
          ),
          if (trailing != null)
            // ⚠️ Checkpoint 号很长（9 位），窄屏下会把整行撑爆
            // （360dp 实测溢出 22px）。必须可收缩 + 省略号。
            Flexible(
              child: Text(
                trailing,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: 10.5, color: tone.textFaint, fontFamily: 'monospace'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _hintCard(String text, {Color? color}) => GlassCard(
        radius: AppRadius.md,
        child: Text(text, style: TextStyle(fontSize: 12, height: 1.55, color: color ?? context.tone.textFaint)),
      );

  static String _fullTime(String? iso) {
    final time = DateTime.tryParse(iso ?? '')?.toLocal();
    if (time == null) return '—';
    final y = time.year.toString().padLeft(4, '0');
    final mo = time.month.toString().padLeft(2, '0');
    final d = time.day.toString().padLeft(2, '0');
    final h = time.hour.toString().padLeft(2, '0');
    final mi = time.minute.toString().padLeft(2, '0');
    final s = time.second.toString().padLeft(2, '0');
    return '$y-$mo-$d $h:$mi:$s';
  }
}

/// 兜底翻译：key 还没进 `_values` 时用内置文案，避免界面裸露 key。
String _t(BuildContext context, String key, String zh, String en) {
  final value = context.tr(key);
  if (value != key) return value;
  return Localizations.localeOf(context).languageCode == 'en' ? en : zh;
}
