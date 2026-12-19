import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/sui_api.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import 'detail_screen.dart';

/// 区块详情页（Checkpoint detail）。
///
/// 对齐 OKX Web3 / Suiscan 的 Sui 区块浏览器：
/// - 区块头：高度、摘要、父块摘要、时间、epoch、参考 gas 价格、
///   全网交易数、提议者、区块大小、epoch 起始时间；
/// - Epoch 时间线：epoch id、起止时间、已过百分比、剩余时间；
/// - 区块内交易列表（可点进交易详情）；
/// - 验证者 / 签名列表：名字、地址、质押量、票权、签名标记，
///   以及总验证者数与总质押量。
///
/// 数据来源与字段名（均为生产节点 introspection 实测）：
/// - `previousCheckpointDigest` —— 父块摘要的真名；
/// - `validatorSignatures { signature signersMap }` —— 聚合签名 + 签名者位图；
/// - `epoch.validatorSet.activeValidators` —— 验证者名单（名字/质押量在
///   `contents.json` 里，GraphQL 的 `Validator` 类型本身没有这些字段）。
///
/// **Proposer**：Sui GraphQL schema 里不存在 proposer 字段
/// （全 schema 检索 `propos`/`authorit` 零命中，JSON-RPC 已废弃，
/// gRPC 的 CheckpointSummary proto 也没有）。
/// 这里用「本区块签名者中票权最高者」作为推算值展示，并在 UI 上明确标注是推算值。
class CheckpointScreen extends StatefulWidget {
  const CheckpointScreen({
    super.key,
    required this.controller,
    required this.sequence,
  });

  final WalletController controller;
  final int sequence;

  @override
  State<CheckpointScreen> createState() => _CheckpointScreenState();
}

class _CheckpointScreenState extends State<CheckpointScreen> {
  CheckpointDetail? detail;
  List<CheckpointValidator> validators = const [];
  int totalValidators = 0;
  BigInt totalStaked = BigInt.zero;
  bool loading = true;
  bool validatorsLoading = false;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() {
      loading = detail == null;
      error = null;
    });
    try {
      final network = widget.controller.network;
      final data = await SuiApi.instance.checkpointDetail(widget.sequence, network: network);
      if (!mounted) return;
      setState(() {
        detail = data;
        loading = false;
      });
      // 验证者名单单独加载：它约 280 KB，与区块头并行拉，先出头部再补名单。
      await _loadValidators(data, network);
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = exception.toString();
      });
    }
  }

  Future<void> _loadValidators(CheckpointDetail data, String network) async {
    setState(() => validatorsLoading = true);
    try {
      final list = await SuiApi.instance.checkpointValidators(
        widget.sequence,
        network: network,
        signers: data.signers,
      );
      final totals = await SuiApi.instance.checkpointValidatorTotals(widget.sequence, network: network);
      if (!mounted) return;
      setState(() {
        validators = list;
        totalValidators = totals.total == 0 ? list.length : totals.total;
        totalStaked = totals.staked == BigInt.zero
            ? list.fold<BigInt>(BigInt.zero, (sum, item) => sum + item.stakingAmount)
            : totals.staked;
        validatorsLoading = false;
      });
    } catch (_) {
      // 验证者名单拿不到不该拖垮整页：头部、交易列表照常显示。
      if (!mounted) return;
      setState(() {
        validatorsLoading = false;
      });
    }
  }

  // ---------------------------------------------------------------------------
  // 文案：全部走自包含 fallback，绝不裸露 i18n key
  // ---------------------------------------------------------------------------

  String _t(String key, String zh, String en) {
    final value = context.tr(key);
    if (value != key) return value;
    return context.langCode == 'en' ? en : zh;
  }

  String _tArgs(String key, Map<String, String> args, String zh, String en) {
    final value = context.trArgs(key, args);
    if (!value.contains('{')) return value;
    final text = context.langCode == 'en' ? en : zh;
    var result = text;
    args.forEach((name, replacement) {
      result = result.replaceAll('{$name}', replacement);
    });
    return result;
  }

  // ---------------------------------------------------------------------------
  // 页面
  // ---------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final data = detail;
    return Scaffold(
      appBar: AppBar(
        title: Text(_t('detail.pageTitleCheckpoint', '区块详情', 'Checkpoint')),
        actions: [
          IconButton(
            tooltip: context.tr('common.refresh'),
            onPressed: loading ? null : load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: AppBackground(
        child: SafeArea(
          top: false,
          child: loading && data == null
              ? const LoadingView()
              : error != null && data == null
                  ? MessageView(
                      icon: Icons.search_off_rounded,
                      title: _t('checkpoint.loadFailed', '区块加载失败', 'Failed to load checkpoint'),
                      message: error!,
                      actionLabel: context.tr('common.retry'),
                      onAction: load,
                    )
                  : data == null
                      ? const SizedBox.shrink()
                      : _body(data),
        ),
      ),
    );
  }

  Widget _body(CheckpointDetail data) {
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(AppSpace.page, 4, AppSpace.page, 0),
      children: [
        _hero(data),
        const SizedBox(height: AppSpace.gap),
        _headerCard(data),
        const SizedBox(height: AppSpace.section),
        _epochTimeline(data),
        const SizedBox(height: AppSpace.section),
        _gasCard(data),
        const SizedBox(height: AppSpace.section),
        _transactionsSection(data),
        const SizedBox(height: AppSpace.section),
        _validatorsSection(data),
        const SizedBox(height: 40),
      ],
    );
  }

  /// 顶部：区块高度 + 时间 + 关键指标。
  Widget _hero(CheckpointDetail data) {
    final tone = context.tone;
    final time = DateTime.tryParse(data.timestamp ?? '')?.toLocal();
    final stamp = time == null
        ? '—'
        : '${time.year.toString().padLeft(4, '0')}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')} '
            '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}:${time.second.toString().padLeft(2, '0')}';
    return GlassCard(
      radius: AppRadius.lg,
      padding: const EdgeInsets.fromLTRB(AppSpace.insetLoose, AppSpace.insetLoose, AppSpace.insetLoose, AppSpace.inset),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              // 区块高度是长数字（#340,931,363），26px 等宽字体在窄屏上
              // 单行就要 260px+，会把右侧「区块高度」标签顶出屏幕。
              // 用 Flexible + FittedBox 让它按可用宽度缩放。
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '#${formatInt(data.sequence)}',
                    style: context.mono(
                      26,
                      weight: FontWeight.w900,
                      color: tone.accent,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: AppSpace.tight),
              Padding(
                padding: const EdgeInsets.only(bottom: 3),
                child: Text(
                  _t('checkpoint.heightLabel', '区块高度', 'Height'),
                  style: AppType.caption.copyWith(color: tone.textFaint),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(stamp, style: context.mono(11.5, color: tone.textSoft)),
          const SizedBox(height: AppSpace.inset),
          Row(
            children: [
              Expanded(
                child: _heroStat(
                  _t('checkpoint.txCount', '区块内交易', 'Transactions'),
                  '${data.transactions.length}',
                  Icons.swap_horiz_rounded,
                ),
              ),
              const SizedBox(width: AppSpace.gap),
              Expanded(
                child: _heroStat(
                  _t('checkpoint.signerCount', '签名验证者', 'Signers'),
                  '${data.signerCount}',
                  Icons.verified_user_outlined,
                ),
              ),
              const SizedBox(width: AppSpace.gap),
              Expanded(
                child: _heroStat(
                  _t('checkpoint.size', '区块大小', 'Size'),
                  data.sizeLabel,
                  Icons.data_usage_rounded,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _heroStat(String label, String value, IconData icon) {
    final tone = context.tone;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: AppControl.iconXs, color: tone.textFaint),
            const SizedBox(width: AppSpace.hair),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.micro.copyWith(color: tone.textFaint),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.figure(15, weight: FontWeight.w800, color: tone.text),
        ),
      ],
    );
  }

  /// 区块头：每个字段右侧都有复制按钮（OKX 风格）。
  Widget _headerCard(CheckpointDetail data) {
    final tone = context.tone;
    final proposer = SuiApi.checkpointProposer(data);
    final rows = <Widget>[
      CopyableText(
        value: data.digest,
        label: _t('checkpoint.digest', '区块摘要', 'Digest'),
      ),
      const Divider(height: 18),
      CopyableText(
        value: data.previousDigest ?? '—',
        label: _t('checkpoint.parentDigest', '父块摘要', 'Parent digest'),
      ),
      const Divider(height: 18),
      CopyableText(
        value: data.contentDigest ?? '—',
        label: _t('checkpoint.contentDigest', '内容摘要', 'Content digest'),
      ),
      const Divider(height: 18),
      CopyableText(
        value: data.artifactsDigest ?? '—',
        label: _t('checkpoint.artifactsDigest', '制品摘要', 'Artifacts digest'),
      ),
      const Divider(height: 18),
      DetailRow(
        label: _t('checkpoint.epoch', '所属 Epoch', 'Epoch'),
        value: '${data.epoch}',
      ),
      const Divider(height: 18),
      CopyableText(
        value: data.timestamp ?? '—',
        label: _t('detail.timestamp', '时间', 'Time'),
      ),
      const Divider(height: 18),
      CopyableText(
        value: '${data.referenceGasPrice}',
        label: _t('explorer.gasPrice', '参考 Gas', 'Reference gas'),
      ),
      const Divider(height: 18),
      DetailRow(
        label: _t('detail.networkTotalTx', '全网交易数', 'Network total txs'),
        value: data.networkTotalTransactions == null
            ? '—'
            : formatInt(data.networkTotalTransactions),
      ),
      const Divider(height: 18),
      DetailRow(
        label: _t('checkpoint.epochStart', 'Epoch 起始', 'Epoch start'),
        value: _shortTime(data.epochStart),
      ),
      const Divider(height: 18),
      DetailRow(
        label: _t('checkpoint.proposer', '提议者', 'Proposer'),
        value: proposer == null || proposer.name.isEmpty ? '—' : proposer.name,
        valueColor: tone.text,
        trailing: proposer == null || proposer.name.isEmpty
            ? null
            : CopyButton(value: proposer.address),
      ),
      if (proposer != null && proposer.name.isNotEmpty) ...[
        const SizedBox(height: 6),
        Row(
          children: [
            const SizedBox(width: 102),
            Expanded(
              child: Text(
                _t(
                  'checkpoint.proposerDerived',
                  'Sui 链上未公开 proposer，此处为签名者中票权最高者的推算值',
                  'Sui does not expose a proposer on-chain — this is the highest-voting-power signer',
                ),
                style: AppType.micro.copyWith(color: tone.textFaint, height: 1.35),
              ),
            ),
          ],
        ),
      ],
    ];
    return GlassCard(
      radius: AppRadius.md,
      child: Column(children: rows),
    );
  }

  /// Epoch 时间线：起止时间 + 已过百分比 + 剩余时间。
  Widget _epochTimeline(CheckpointDetail data) {
    final tone = context.tone;
    final percent = data.epochProgressPercent;
    final remaining = data.epochRemaining;
    final start = DateTime.tryParse(data.epochStart ?? '');
    final end = DateTime.tryParse(data.epochEnd ?? '');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(
          _t('explorer.epochProgress', 'Epoch 进度', 'Epoch progress'),
          subtitle: _tArgs(
            'checkpoint.epochSubtitle',
            {'epoch': '${data.epoch}'},
            'Epoch {epoch} 时间线',
            'Epoch {epoch} timeline',
          ),
        ),
        const SizedBox(height: AppSpace.tight),
        GlassCard(
          radius: AppRadius.md,
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: _timeNode(
                      _t('checkpoint.epochStart', 'Epoch 起始', 'Epoch start'),
                      _shortTime(data.epochStart),
                      tone.down,
                      alignEnd: false,
                    ),
                  ),
                  Expanded(
                    child: _timeNode(
                      _t('checkpoint.epochEnd', 'Epoch 结束', 'Epoch end'),
                      end == null
                          ? _t('checkpoint.epochOngoing', '进行中', 'Ongoing')
                          : _shortTime(data.epochEnd),
                      tone.accent,
                      alignEnd: true,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpace.insetTight),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.pill),
                child: LinearProgressIndicator(
                  value: percent == null ? null : (percent / 100).clamp(0.0, 1.0),
                  minHeight: 6,
                  backgroundColor: tone.surfaceHigh,
                  valueColor: AlwaysStoppedAnimation(tone.accent),
                ),
              ),
              const SizedBox(height: AppSpace.tight),
              Row(
                children: [
                  Text(
                    percent == null
                        ? '—'
                        : '${percent.toStringAsFixed(2)}% ${_t('checkpoint.elapsed', '已过', 'elapsed')}',
                    style: context.figure(11, color: tone.textSoft),
                  ),
                  const Spacer(),
                  Text(
                    remaining == null
                        ? '—'
                        : '${_t('checkpoint.remaining', '剩余', 'remaining')} ${_duration(remaining)}',
                    style: context.figure(11, color: tone.textSoft),
                  ),
                ],
              ),
              const Divider(height: 22),
              DetailRow(
                label: _t('checkpoint.epochCheckpoints', 'Epoch 区块数', 'Epoch checkpoints'),
                value: data.epochTotalCheckpoints == 0
                    ? '—'
                    : formatInt(data.epochTotalCheckpoints),
              ),
              const Divider(height: 18),
              DetailRow(
                label: _t('checkpoint.epochTransactions', 'Epoch 交易数', 'Epoch transactions'),
                value: data.epochTotalTransactions == BigInt.zero
                    ? '—'
                    : formatInt(data.epochTotalTransactions),
              ),
              if (start != null && end == null) ...[
                const Divider(height: 18),
                Row(
                  children: [
                    const SizedBox(width: 102),
                    Expanded(
                      child: Text(
                        _t(
                          'checkpoint.epochOngoingHint',
                          '当前 epoch 尚未结束，结束时间为按上一 epoch 时长推算',
                          'The current epoch has not ended — the end time is projected from the previous epoch',
                        ),
                        style: AppType.micro.copyWith(color: tone.textFaint, height: 1.35),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _timeNode(String label, String value, Color color, {required bool alignEnd}) {
    final tone = context.tone;
    return Column(
      crossAxisAlignment: alignEnd ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: alignEnd ? MainAxisAlignment.end : MainAxisAlignment.start,
          children: [
            if (!alignEnd) ...[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 5),
            ],
            Text(label, style: AppType.micro.copyWith(color: tone.textFaint)),
            if (alignEnd) ...[
              const SizedBox(width: 5),
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              ),
            ],
          ],
        ),
        const SizedBox(height: 4),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.mono(12, weight: FontWeight.w700, color: tone.text),
        ),
      ],
    );
  }

  /// Gas 明细（rollingGasSummary）。
  Widget _gasCard(CheckpointDetail data) {
    final tone = context.tone;
    final rows = <({String label, BigInt value})>[
      (label: _t('detail.gasCompute', '计算', 'Computation'), value: data.gasComputation),
      (label: _t('detail.gasStorage', '存储', 'Storage'), value: data.gasStorage),
      (label: _t('detail.storageRebate', '存储返还', 'Storage rebate'), value: data.gasStorageRebate),
      (label: _t('detail.nonRefundable', '不可退还费用', 'Non-refundable fee'), value: data.gasNonRefundable),
    ];
    final any = rows.any((row) => row.value > BigInt.zero);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(_t('detail.gasSummary', 'Gas 明细', 'Gas breakdown')),
        const SizedBox(height: AppSpace.tight),
        GlassCard(
          radius: AppRadius.md,
          child: any
              ? Column(
                  children: [
                    for (var i = 0; i < rows.length; i++) ...[
                      if (i > 0) const Divider(height: 18),
                      DetailRow(
                        label: rows[i].label,
                        value: formatMist(rows[i].value.toString()),
                      ),
                    ],
                  ],
                )
              : Text(
                  _t('detail.noDataYet', '暂时拿不到数据', 'Data unavailable for now'),
                  style: AppType.body.copyWith(color: tone.textFaint),
                ),
        ),
      ],
    );
  }

  /// 区块内交易（可点进交易详情）。
  Widget _transactionsSection(CheckpointDetail data) {
    final tone = context.tone;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(
          _t('detail.checkpointTxs', '区块内交易', 'Transactions in checkpoint'),
          subtitle: _tArgs(
            'explorer.countTx',
            {'count': '${data.transactions.length}'},
            '{count} 笔',
            '{count}',
          ),
        ),
        const SizedBox(height: AppSpace.tight),
        if (data.transactions.isEmpty)
          GlassCard(
            radius: AppRadius.md,
            child: Text(
              _t(
                'detail.emptyCheckpoint',
                '这个区块里没有交易（Sui 允许空区块）',
                'This checkpoint has no transactions (Sui allows empty checkpoints)',
              ),
              style: AppType.body.copyWith(color: tone.textFaint),
            ),
          )
        else
          for (final tx in data.transactions)
            GlassCard(
              radius: AppRadius.md,
              padding: const EdgeInsets.fromLTRB(13, 11, 8, 11),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => DetailScreen(
                    controller: widget.controller,
                    kind: DetailKind.transaction,
                    value: tx.digest,
                  ),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    tx.success ? Icons.check_circle_rounded : Icons.error_rounded,
                    size: AppControl.iconSm,
                    color: tx.success ? tone.down : tone.danger,
                  ),
                  const SizedBox(width: AppSpace.tight),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          tx.digest.isEmpty ? '—' : shortAddress(tx.digest, head: 10, tail: 6),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.mono(11.5, weight: FontWeight.w700, color: tone.text),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          tx.sender == null ? '—' : shortAddress(tx.sender, head: 8, tail: 4),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: context.mono(10, color: tone.textFaint),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpace.tight),
                  Text(
                    formatTime(tx.timestamp, locale: context.langCode),
                    style: context.figure(10, color: tone.textFaint),
                  ),
                  CopyButton(value: tx.digest),
                ],
              ),
            ),
        if (data.hasMoreTransactions)
          Padding(
            padding: const EdgeInsets.only(top: AppSpace.tight),
            child: Text(
              _t(
                'checkpoint.moreTransactions',
                '该区块交易超过 50 笔，此处仅展示前 50 笔',
                'This checkpoint has more than 50 transactions — only the first 50 are shown',
              ),
              style: AppType.micro.copyWith(color: tone.textFaint),
            ),
          ),
      ],
    );
  }

  /// 验证者 / 签名列表：Sui 区块浏览器最有特色的一块。
  Widget _validatorsSection(CheckpointDetail data) {
    final tone = context.tone;
    final signed = validators.where((item) => item.signed).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(
          _t('checkpoint.validators', '验证者与签名', 'Validators & signatures'),
          subtitle: _tArgs(
            'checkpoint.validatorsSubtitle',
            {
              'total': '$totalValidators',
              'signed': '$signed',
            },
            '共 {total} 个验证者，本区块 {signed} 个完成签名',
            '{total} validators, {signed} signed this checkpoint',
          ),
        ),
        const SizedBox(height: AppSpace.tight),
        GlassCard(
          radius: AppRadius.md,
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: _validatorStat(
                      _t('checkpoint.totalValidators', '验证者总数', 'Total validators'),
                      '$totalValidators',
                      Icons.groups_2_outlined,
                    ),
                  ),
                  const SizedBox(width: AppSpace.gap),
                  Expanded(
                    child: _validatorStat(
                      _t('checkpoint.totalStaked', '总质押量', 'Total staked'),
                      totalStaked == BigInt.zero
                          ? '—'
                          : '${(totalStaked.toDouble() / mistPerSui).toStringAsFixed(0)} SUI',
                      Icons.savings_outlined,
                    ),
                  ),
                  const SizedBox(width: AppSpace.gap),
                  Expanded(
                    child: _validatorStat(
                      _t('checkpoint.signedCount', '签名数', 'Signers'),
                      '$signed',
                      Icons.verified_user_outlined,
                    ),
                  ),
                ],
              ),
              if (data.aggregatedSignature != null && data.aggregatedSignature!.isNotEmpty) ...[
                const Divider(height: 22),
                CopyableText(
                  value: data.aggregatedSignature!,
                  label: _t('checkpoint.aggregatedSignature', '聚合签名', 'Aggregated signature'),
                  display: shortAddress(data.aggregatedSignature!, head: 12, tail: 8),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: AppSpace.tight),
        if (validatorsLoading && validators.isEmpty)
          GlassCard(
            radius: AppRadius.md,
            child: Row(
              children: [
                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: AppSpace.tight),
                Text(
                  _t('checkpoint.loadingValidators', '正在加载验证者名单…', 'Loading validators…'),
                  style: AppType.body.copyWith(color: tone.textSoft),
                ),
              ],
            ),
          )
        else if (validators.isEmpty)
          GlassCard(
            radius: AppRadius.md,
            child: Text(
              _t(
                'checkpoint.validatorsUnavailable',
                '暂时拿不到验证者名单',
                'Validator list unavailable for now',
              ),
              style: AppType.body.copyWith(color: tone.textFaint),
            ),
          )
        else
          for (final validator in validators) _validatorTile(validator),
      ],
    );
  }

  Widget _validatorStat(String label, String value, IconData icon) {
    final tone = context.tone;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: AppControl.iconXs, color: tone.textFaint),
            const SizedBox(width: AppSpace.hair),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.micro.copyWith(color: tone.textFaint),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: context.figure(14, weight: FontWeight.w800, color: tone.text),
        ),
      ],
    );
  }

  Widget _validatorTile(CheckpointValidator validator) {
    final tone = context.tone;
    final name = validator.name.isEmpty ? shortAddress(validator.address) : validator.name;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.tight),
      child: GlassCard(
        radius: AppRadius.md,
        padding: const EdgeInsets.fromLTRB(13, 11, 8, 11),
        child: Row(
          children: [
            Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: (validator.signed ? tone.down : tone.textFaint).withValues(alpha: 0.14),
                shape: BoxShape.circle,
              ),
              child: Icon(
                validator.signed ? Icons.verified_rounded : Icons.remove_circle_outline_rounded,
                size: 15,
                color: validator.signed ? tone.down : tone.textFaint,
              ),
            ),
            const SizedBox(width: AppSpace.tight),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppType.cardTitle.copyWith(color: tone.text, fontSize: 13),
                        ),
                      ),
                      if (validator.signed) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: tone.down.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(AppRadius.chip),
                          ),
                          child: Text(
                            _t('checkpoint.signed', '已签名', 'Signed'),
                            style: AppType.badge.copyWith(color: tone.down),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    validator.address.isEmpty ? '—' : shortAddress(validator.address, head: 10, tail: 6),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.mono(10, color: tone.textFaint),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpace.tight),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${(validator.stakingSui).toStringAsFixed(0)} SUI',
                  style: context.figure(11.5, weight: FontWeight.w700, color: tone.textSoft),
                ),
                const SizedBox(height: 2),
                Text(
                  _tArgs(
                    'checkpoint.votingPower',
                    {'power': '${validator.votingPower}'},
                    '票权 {power}',
                    'Power {power}',
                  ),
                  style: context.figure(9.5, color: tone.textFaint),
                ),
              ],
            ),
            CopyButton(value: validator.address),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 工具
  // ---------------------------------------------------------------------------

  /// 时间戳缩短成「MM-DD HH:mm」（跨年补年份）。
  String _shortTime(String? iso) {
    final time = DateTime.tryParse(iso ?? '')?.toLocal();
    if (time == null) return '—';
    final now = DateTime.now();
    final y = time.year.toString().padLeft(4, '0');
    final mo = time.month.toString().padLeft(2, '0');
    final d = time.day.toString().padLeft(2, '0');
    final h = time.hour.toString().padLeft(2, '0');
    final mi = time.minute.toString().padLeft(2, '0');
    final s = time.second.toString().padLeft(2, '0');
    return time.year == now.year
        ? '$mo-$d $h:$mi:$s'
        : '$y-$mo-$d $h:$mi:$s';
  }

  /// 时长缩短成「3h 12m」「45s」。
  String _duration(Duration duration) {
    if (duration.inSeconds < 60) return '${duration.inSeconds}s';
    if (duration.inMinutes < 60) return '${duration.inMinutes}m';
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    if (hours < 24) return '${hours}h ${minutes}m';
    return '${duration.inDays}d ${hours.remainder(24)}h';
  }
}
