import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import 'common.dart';

/// 发布前的核对弹窗。
///
/// 把要上链的东西摊开给用户看：模块名、字节码大小、第三方依赖、gas 预算。
/// gas 预算可以改 —— 发布是不可逆操作，但预算还是应该让人自己拿主意。
class PublishSheet extends StatefulWidget {
  const PublishSheet({
    super.key,
    required this.moduleNames,
    required this.totalBytes,
    required this.dependencyCount,
    this.gasSui = '0.2',
    this.gasEstimateNote,
  });

  final List<String> moduleNames;
  final int totalBytes;
  final int dependencyCount;

  /// 默认 gas 预算（SUI 文本）。
  final String gasSui;

  /// gas 预算的估算依据说明（来自链上真实交易统计）。
  final String? gasEstimateNote;

  /// 返回 gas 预算（MIST）；用户取消返回 null。
  @override
  State<PublishSheet> createState() => _PublishSheetState();
}

class _PublishSheetState extends State<PublishSheet> {
  late final TextEditingController _gas = TextEditingController(text: widget.gasSui);

  @override
  void dispose() {
    _gas.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(context.tr('publish.title'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
          const SizedBox(height: 6),
          Text(
            context.tr('publish.intro'),
            style: TextStyle(fontSize: 11.5, height: 1.55, color: tone.textSoft),
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: tone.surfaceAlt,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              border: Border.all(color: tone.line),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _row(context, context.tr('publish.modules'), widget.moduleNames.isEmpty ? '—' : widget.moduleNames.join(', ')),
                const SizedBox(height: 6),
                _row(context, context.tr('publish.bytecode'), '${(widget.totalBytes / 1024).toStringAsFixed(1)} KB'),
                const SizedBox(height: 6),
                _row(
                  context,
                  context.tr('publish.dependencies'),
                  widget.dependencyCount == 0
                      ? context.tr('publish.noDependencies')
                      : '${widget.dependencyCount}',
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(context.tr('publish.gasBudget'), style: TextStyle(fontSize: 11.5, color: tone.textFaint, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          TextField(
            controller: _gas,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            autocorrect: false,
            style: const TextStyle(fontSize: 14, fontFamily: 'monospace'),
            decoration: const InputDecoration(isDense: true, hintText: '0.2'),
          ),
          const SizedBox(height: 6),
          Text(
            widget.gasEstimateNote ?? context.tr('publish.gasNote'),
            style: TextStyle(fontSize: 10.5, color: tone.textFaint, height: 1.4),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () {
              final value = double.tryParse(_gas.text.trim());
              if (value == null || value <= 0) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(context.tr('publish.gasInvalid'))),
                );
                return;
              }
              Navigator.pop(context, BigInt.from((value * 1e9).round()));
            },
            style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 50)),
            child: Text(context.tr('publish.nextSign')),
          ),
        ],
      ),
    );
  }

  Widget _row(BuildContext context, String label, String value) {
    final tone = context.tone;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 68, child: Text(label, style: TextStyle(fontSize: 11, color: tone.textFaint))),
        Expanded(
          child: Text(value, style: const TextStyle(fontSize: 11.5, fontFamily: 'monospace', height: 1.45)),
        ),
      ],
    );
  }
}

/// 发布成功后的回执卡片：Package ID 是以后调用入口函数的地址。
class PublishReceipt extends StatelessWidget {
  const PublishReceipt({
    super.key,
    required this.packageId,
    this.digest,
    this.note,
  });

  final String packageId;
  final String? digest;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
      decoration: BoxDecoration(
        color: tone.success.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(color: tone.success.withValues(alpha: 0.30)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.verified_rounded, size: 16, color: tone.success),
              const SizedBox(width: 7),
              Text(context.tr('publish.published'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
              const Spacer(),
              CopyButton(value: packageId),
            ],
          ),
          const SizedBox(height: 8),
          Text('Package ID', style: TextStyle(fontSize: 10, color: tone.textFaint, fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          SelectableText(packageId, style: const TextStyle(fontFamily: 'monospace', fontSize: 11, height: 1.5)),
          if (digest != null) ...[
            const SizedBox(height: 6),
            Text(context.tr('publish.txDigest'), style: TextStyle(fontSize: 10, color: tone.textFaint, fontWeight: FontWeight.w600)),
            const SizedBox(height: 3),
            SelectableText(digest!, style: const TextStyle(fontFamily: 'monospace', fontSize: 10.5, height: 1.5)),
          ],
          if (note != null) ...[
            const SizedBox(height: 8),
            Text(note!, style: TextStyle(fontSize: 11, color: tone.textSoft, height: 1.45)),
          ],
        ],
      ),
    );
  }
}
