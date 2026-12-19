import '../widgets/sheets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/sui_api.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// 单次测速结果。
class _Probe {
  const _Probe(this.id, this.ms, this.ok);
  final String id;
  final int? ms;
  final bool ok;
}

class NodeScreen extends StatefulWidget {
  const NodeScreen({super.key, required this.network});
  final String network;
  @override
  State<NodeScreen> createState() => _NodeScreenState();
}

class _NodeScreenState extends State<NodeScreen> {
  List<SuiNode> nodes = [];
  bool loading = true;
  String? loadError;
  bool testing = false;

  /// 正在测速的节点 id：每行单独显示 loading。
  final Set<String> probing = <String>{};
  bool automatic = true;
  String? selected;
  String? error;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (mounted) {
      setState(() {
        loading = true;
        loadError = null;
      });
    }
    try {
      final preferences = await SharedPreferences.getInstance();
      final custom = await SuiApi.instance.customNodes();
      if (!mounted) return;
      // 保留上一次的测速结果，避免切换/删除后整列延迟变回「未测速」。
      final previous = {for (final node in nodes) node.id: node};
      setState(() {
        automatic = preferences.getBool('node_auto') ?? true;
        selected = preferences.getString('selected_node_${widget.network}');
        nodes = [...SuiApi.builtInNodes(widget.network), ...custom].map((node) {
          final old = previous[node.id];
          return old == null
              ? node
              : node.copyWith(latency: old.latency, healthy: old.healthy);
        }).toList();
        loading = false;
      });
    } catch (exception) {
      if (mounted) {
        setState(() {
          loading = false;
          loadError = _humanize(exception);
        });
      }
    }
  }

  String _humanize(Object error) => error
      .toString()
      .split('\n')
      .first
      .replaceFirst(RegExp(r'^[A-Za-z]+Exception:\s*'), '');

  SuiNode? _nodeOf(String id) =>
      nodes.where((node) => node.id == id).firstOrNull;

  Future<void> _toast(String message) async {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    messenger?.hideCurrentSnackBar();
    messenger?.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(milliseconds: 1800),
      ),
    );
  }

  Future<void> testAll() async {
    if (testing || nodes.isEmpty) return;
    setState(() {
      testing = true;
      error = null;
      probing.addAll(nodes.map((node) => node.id));
    });
    final results = await Future.wait(
      nodes.map((node) async {
        _Probe result;
        try {
          result = _Probe(node.id, await SuiApi.instance.ping(node.url), true);
        } catch (_) {
          // 失败就是「超时」，不再塞一个 9999 假延迟给界面。
          result = _Probe(node.id, null, false);
        }
        // 每个节点测完立刻更新该行，不必等最慢的一个。
        if (mounted) {
          setState(() {
            nodes = nodes.map((item) {
              return item.id == node.id
                  ? item.copyWith(latency: result.ms ?? 0, healthy: result.ok)
                  : item;
            }).toList();
            probing.remove(node.id);
          });
        }
        return result;
      }),
    );
    if (!mounted) return;
    setState(() => testing = false);
    final healthy = results.where((item) => item.ok && item.ms != null).toList()
      ..sort((a, b) => a.ms!.compareTo(b.ms!));
    if (healthy.isEmpty) {
      setState(() => error = context.tr('node.allUnreachable'));
      return;
    }
    final fastest = healthy.first;
    if (automatic) {
      // 自动模式：只落盘选择，不关掉自动开关。
      await _persistSelected(fastest.id);
      if (!mounted) return;
      setState(() => selected = fastest.id);
      HapticFeedback.selectionClick();
      await _toast(
        context.trArgs('node.autoPicked', {
          'name': _nodeOf(fastest.id)?.name ?? fastest.id,
          'ms': '${fastest.ms}',
        }),
      );
    } else {
      await _toast(
        context.trArgs('node.testDone', {
          'name': _nodeOf(fastest.id)?.name ?? fastest.id,
          'ms': '${fastest.ms}',
        }),
      );
    }
  }

  Future<void> _persistSelected(String id) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('selected_node_${widget.network}', id);
  }

  Future<void> select(String id) async {
    if (selected == id) {
      await _toast(context.trArgs('node.alreadyInUse', {'name': _nodeOf(id)?.name ?? id}));
      return;
    }
    await _persistSelected(id);
    if (automatic) {
      // 手动切换意味着用户不再想让测速结果覆盖他的选择。
      final preferences = await SharedPreferences.getInstance();
      await preferences.setBool('node_auto', false);
    }
    if (!mounted) return;
    setState(() {
      selected = id;
      automatic = false;
    });
    HapticFeedback.selectionClick();
    await _toast(context.trArgs('node.switched', {'name': _nodeOf(id)?.name ?? id}));
  }

  Future<void> setAutomatic(bool value) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool('node_auto', value);
    if (!mounted) return;
    setState(() => automatic = value);
    if (value) {
      await _toast(context.tr('node.autoEnabled'));
      await testAll();
    } else {
      await _toast(context.tr('node.autoDisabled'));
    }
  }

  Future<void> addNode() async {
    final added = await showLiquidSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _AddNodeSheet(),
    );
    if (added == true && mounted) {
      final message = context.tr('node.added');
      await load();
      await _toast(message);
    }
  }

  Future<void> _delete(SuiNode node) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.tr('node.deleteTitle')),
        content: Text(
          context.trArgs('node.deleteConfirm', {'name': node.name}),
          style: const TextStyle(height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(context.tr('common.cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: context.tone.danger),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(context.tr('common.delete')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await SuiApi.instance.removeCustomNode(node.id);
      final preferences = await SharedPreferences.getInstance();
      if (selected == node.id) {
        await preferences.remove('selected_node_${widget.network}');
        selected = null;
      }
      if (!mounted) return;
      final message = context.trArgs('node.deleted', {'name': node.name});
      await load();
      await _toast(message);
    } catch (exception) {
      if (!mounted) return;
      setState(() => error = context.trArgs('node.deleteFailed', {'reason': _humanize(exception)}));
    }
  }

  Color _latencyColor(Tone tone, int ms) {
    // 阈值：<200 绿、<600 黄、其余红。只给数字上色，不做整块底色。
    if (ms < 200) return tone.success;
    if (ms < 600) return tone.warning;
    return tone.danger;
  }

  Widget _latency(SuiNode node, Tone tone) {
    if (probing.contains(node.id)) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 10,
            height: 10,
            child: CircularProgressIndicator(
              strokeWidth: 1.6,
              color: tone.accent,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            context.tr('node.testing'),
            style: TextStyle(fontSize: 11, color: tone.textFaint),
          ),
        ],
      );
    }
    if (node.healthy == false) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(
              color: tone.danger,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
          Text(
            context.tr('node.timeout'),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: tone.danger,
            ),
          ),
        ],
      );
    }
    if (node.latency == null) {
      return Text(
        context.tr('node.notTested'),
        style: TextStyle(fontSize: 11.5, color: tone.textFaint),
      );
    }
    final ms = node.latency!;
    final color = _latencyColor(tone, ms);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          '$ms ms',
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w800,
            color: color,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  /// 按「官方直连 / 公共网关 / 自定义」分段。
  ///
  /// 之前是一长条平铺，用户分不清哪个是自家节点、哪个是第三方；
  /// 分组之后一眼能看出当前走的是官方还是备份线路。
  List<Widget> _groupedNodes(Tone tone) {
    final sections = <(String, NodeTier)>[
      (context.tr('node.tierOfficial'), NodeTier.official),
      (context.tr('node.tierPublic'), NodeTier.public),
      (context.tr('node.tierCustom'), NodeTier.custom),
    ];
    final widgets = <Widget>[];
    for (final (title, tier) in sections) {
      final group = nodes.where((node) => node.tier == tier).toList();
      if (group.isEmpty) continue;
      widgets.add(
        Padding(
          padding: const EdgeInsets.only(top: 6, bottom: 10),
          child: Row(
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: tone.textSoft,
                  letterSpacing: 0.2,
                ),
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Container(height: 1, color: tone.line.withValues(alpha: 0.6)),
              ),
              const SizedBox(width: 7),
              Text(
                '${group.length}',
                style: TextStyle(fontSize: 11, color: tone.textFaint),
              ),
            ],
          ),
        ),
      );
      for (final node in group) {
        widgets.add(_nodeCard(node, tone));
      }
    }
    return widgets;
  }

  Widget _nodeCard(SuiNode node, Tone tone) {
    final active = selected == null
        ? node.id == 'official'
        : selected == node.id;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GlassCard(
        radius: 18,
        padding: EdgeInsets.zero,
        onTap: () => select(node.id),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: active
                      ? tone.accent.withValues(alpha: 0.12)
                      : tone.surfaceAlt,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Icon(
                  node.healthy == false
                      ? Icons.cloud_off_rounded
                      : Icons.cloud_done_outlined,
                  size: 18,
                  color: node.healthy == false
                      ? tone.danger
                      : (active ? tone.accent : tone.textSoft),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            node.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13.5,
                            ),
                          ),
                        ),
                        if (active) ...[
                          const SizedBox(width: 6),
                          Tag(context.tr('node.inUse'), color: tone.accent),
                        ],
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      node.url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.3,
                        color: tone.textFaint,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        _latency(node, tone),
                        const SizedBox(width: 6),
                        if (node.needsApiKey) ...[
                          Tag(context.tr('node.needsKey'), color: tone.warning),
                          const SizedBox(width: 6),
                        ],
                        if (node.note.isNotEmpty)
                          Flexible(
                            child: Text(
                              '· ${node.note}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: tone.textFaint,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              if (node.needsApiKey && node.signupUrl != null)
                SizedBox(
                  width: 44,
                  height: 44,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    tooltip: context.tr('node.getApiKey'),
                    onPressed: () => _openUrl(node.signupUrl!),
                    icon: Icon(
                      Icons.open_in_new_rounded,
                      size: 18,
                      color: tone.accent,
                    ),
                  ),
                ),
              if (!node.builtIn)
                SizedBox(
                  width: 44,
                  height: 44,
                  child: IconButton(
                    padding: EdgeInsets.zero,
                    tooltip: context.tr('node.delete'),
                    onPressed: () => _delete(node),
                    icon: Icon(
                      Icons.delete_outline_rounded,
                      size: 19,
                      color: tone.textFaint,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('node.title'))),
      body: AppBackground(
        child: SafeArea(
          child: loading
              ? const LoadingView()
              : loadError != null
              ? MessageView(
                  icon: Icons.cloud_off_rounded,
                  title: context.tr('node.listLoadFailed'),
                  message: loadError!,
                  actionLabel: context.tr('common.retry'),
                  onAction: load,
                )
              : ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    GlassCard(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 6,
                      ),
                      child: SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(
                          context.tr('node.auto'),
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        subtitle: Text(
                          '${context.tr('node.autoSub')}\n${context.trArgs('node.currentNetwork', {'network': widget.network.toUpperCase()})}',
                          style: TextStyle(
                            fontSize: 11,
                            height: 1.45,
                            color: tone.textFaint,
                          ),
                        ),
                        value: automatic,
                        onChanged: setAutomatic,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                context.tr('node.sectionTitle'),
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                  color: tone.text,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                context.trArgs('node.countSummary', {
                                  'count': '${nodes.length}',
                                  'builtIn': '${nodes.where((n) => n.builtIn).length}',
                                }),
                                style: TextStyle(
                                  fontSize: 11,
                                  color: tone.textFaint,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton.icon(
                          onPressed: testing ? null : testAll,
                          icon: testing
                              ? SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                    color: tone.accent,
                                  ),
                                )
                              : const Icon(Icons.speed_rounded, size: 17),
                          label: Text(
                            testing
                                ? context.tr('node.testing')
                                : context.tr('node.testAll'),
                          ),
                        ),
                      ],
                    ),
                    if (error != null)
                      Container(
                        margin: const EdgeInsets.only(top: 4, bottom: 10),
                        padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
                        decoration: BoxDecoration(
                          color: tone.danger.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.error_outline_rounded,
                              size: 15,
                              color: tone.danger,
                            ),
                            const SizedBox(width: 7),
                            Expanded(
                              child: Text(
                                error!,
                                style: TextStyle(
                                  fontSize: 12,
                                  height: 1.4,
                                  color: tone.danger,
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 44,
                              height: 44,
                              child: InkResponse(
                                onTap: () => setState(() => error = null),
                                radius: 22,
                                child: Icon(
                                  Icons.close_rounded,
                                  size: 15,
                                  color: tone.danger,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 6),
                    ..._groupedNodes(tone),
                    const SizedBox(height: 4),
                    Text(
                      context.tr('node.latencyHint'),
                      style: TextStyle(
                        fontSize: 10.5,
                        height: 1.5,
                        color: tone.textFaint,
                      ),
                    ),
                    const SizedBox(height: 14),
                    OutlinedButton.icon(
                      onPressed: addNode,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: Text(context.tr('node.add')),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(double.infinity, 52),
                      ),
                    ),
                    const SizedBox(height: 26),
                    _providerDirectory(tone),
                    const SizedBox(height: 16),
                    Text(
                      context.tr('node.privacy'),
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.55,
                        color: tone.textFaint,
                      ),
                    ),
                    const SizedBox(height: 24),
                  ],
                ),
        ),
      ),
    );
  }

  /// 官方认可的服务商目录。
  ///
  /// 这些服务商的地址都含个人 API Key，没法内置，只能给注册入口，
  /// 让用户自己申请后在「添加自定义节点」里填。
  /// 列表来源：Sui 官方文档 RPC Providers 表格。
  Widget _providerDirectory(Tone tone) {
    final providers = SuiApi.providers;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.verified_outlined, size: 15, color: tone.textSoft),
            const SizedBox(width: 6),
            Text(
              '官方认可服务商',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: tone.textSoft,
                letterSpacing: 0.2,
              ),
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Container(height: 1, color: tone.line.withValues(alpha: 0.6)),
            ),
            const SizedBox(width: 7),
            Text(
              '${providers.length}',
              style: TextStyle(fontSize: 11, color: tone.textFaint),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          '以下为 Sui 官方文档收录的 RPC 服务商。点击可前往其控制台申请 API Key，'
          '再通过「添加自定义节点」填入你的专属地址。',
          style: TextStyle(
            fontSize: 10.5,
            height: 1.55,
            color: tone.textFaint,
          ),
        ),
        const SizedBox(height: 10),
        GlassCard(
          radius: 18,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
          child: Column(
            children: [
              for (var i = 0; i < providers.length; i++) ...[
                if (i > 0)
                  Divider(height: 1, color: tone.line.withValues(alpha: 0.5)),
                _providerRow(providers[i], tone),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _providerRow(SuiProvider provider, Tone tone) {
    return InkWell(
      onTap: () => _openUrl(provider.signupUrl),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: tone.surfaceAlt,
                borderRadius: BorderRadius.circular(AppRadius.xs),
              ),
              child: Icon(
                Icons.cloud_outlined,
                size: 16,
                color: tone.textSoft,
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    provider.name,
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 13.5,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    provider.note,
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.35,
                      color: tone.textFaint,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.open_in_new_rounded,
              size: 15,
              color: tone.textFaint,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok && mounted) {
      _toast(context.tr('node.cannotOpenLink'));
    }
  }
}

/// 添加自定义节点：先做本地校验（https / host），再实测一次才保存。
class _AddNodeSheet extends StatefulWidget {
  const _AddNodeSheet();

  @override
  State<_AddNodeSheet> createState() => _AddNodeSheetState();
}

class _AddNodeSheetState extends State<_AddNodeSheet> {
  final name = TextEditingController();
  final url = TextEditingController(text: 'https://');
  String? error;
  bool saving = false;

  @override
  void dispose() {
    name.dispose();
    url.dispose();
    super.dispose();
  }

  /// 裸域名自动补 https://，避免用户把 `example.com/graphql` 当完整地址。
  String get _normalizedUrl {
    final raw = url.text.trim();
    if (raw.isEmpty) return raw;
    return raw.contains('://') ? raw : 'https://$raw';
  }

  /// 返回具体原因，而不是一个「操作失败」。
  String? _validate() {
    if (name.text.trim().isEmpty) return context.tr('node.errNameRequired');
    final raw = _normalizedUrl;
    if (raw.isEmpty || raw == 'https://') return context.tr('node.errUrlRequired');
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty) {
      return context.tr('node.errUrlIncomplete');
    }
    if (uri.scheme != 'https') return context.tr('node.errHttpsOnly');
    if (uri.host.contains(' ')) return context.tr('node.errUrlSpace');
    return null;
  }

  Future<void> _save() async {
    final invalid = _validate();
    if (invalid != null) {
      setState(() => error = invalid);
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      // addCustomNode 内部会先 ping 一次：连不上不会保存。
      await SuiApi.instance.addCustomNode(name.text.trim(), _normalizedUrl);
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (exception) {
      if (!mounted) return;
      final message = exception
          .toString()
          .split('\n')
          .first
          .replaceFirst(RegExp(r'^[A-Za-z]+Exception:\s*'), '');
      setState(() {
        saving = false;
        error = message.toLowerCase().contains('timeout')
            ? context.tr('node.errTimeout')
            : message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.tr('node.addTitle'),
                style: context.text.titleLarge?.copyWith(
                  fontWeight: FontWeight.w900,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                context.tr('node.httpsOnlyHint'),
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: tone.textFaint,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: name,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  hintText: context.tr('node.name'),
                  prefixIcon: const Icon(Icons.dns_outlined),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: url,
                autocorrect: false,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => saving ? null : _save(),
                onChanged: (_) {
                  if (error != null) setState(() => error = null);
                },
                decoration: InputDecoration(
                  hintText: context.tr('node.graphqlHint'),
                  prefixIcon: const Icon(Icons.link_rounded),
                ),
              ),
              if (error != null) ...[
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.error_outline_rounded,
                      size: 15,
                      color: tone.danger,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        error!,
                        style: TextStyle(
                          fontSize: 12,
                          height: 1.45,
                          color: tone.danger,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: saving ? null : _save,
                icon: saving
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.speed_rounded),
                label: Text(saving ? context.tr('node.savingTest') : context.tr('node.save')),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(double.infinity, 54),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
