import 'dart:async';

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/sui_api.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/activity_tile.dart';
import '../widgets/common.dart';
import 'detail_screen.dart';

class ActivityScreen extends StatefulWidget {
  const ActivityScreen({super.key, required this.controller});
  final WalletController controller;
  @override
  State<ActivityScreen> createState() => _ActivityScreenState();
}

class _ActivityScreenState extends State<ActivityScreen> {
  final List<ActivityItem> items = [];
  final scroll = ScrollController();
  bool loading = true;
  bool loadingMore = false;
  bool hasMore = false;
  String? cursor;
  String? error;
  int filter = 0;
  Timer? timer;

  /// 会话级缓存：切回页面时先展示上次的交易列表，后台再刷新。
  static final Map<String, List<ActivityItem>> cache = {};

  @override
  void initState() {
    super.initState();
    final address = widget.controller.address;
    final cached = address == null ? null : cache['${widget.controller.network}:$address'];
    if (cached != null && cached.isNotEmpty) {
      items
        ..clear()
        ..addAll(cached);
      loading = false;
    }
    load();
    scroll.addListener(() {
      if (scroll.position.pixels > scroll.position.maxScrollExtent - 350) loadMore();
    });
    timer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!loading && !loadingMore) load(silent: true);
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    scroll.dispose();
    super.dispose();
  }

  Future<void> load({bool silent = false}) async {
    final address = widget.controller.address;
    if (address == null) {
      if (mounted) setState(() => loading = false);
      return;
    }
    if (!silent) {
      setState(() {
        loading = true;
        error = null;
      });
    }
    try {
      final page = await SuiApi.instance.transactions(address: address, network: widget.controller.network);
      if (!mounted) return;
      // 统一按链上时间倒序，最新永远在最上面。
      final ordered = sortActivityDesc(page.items);
      cache['${widget.controller.network}:$address'] = ordered;
      setState(() {
        if (silent && items.length > page.items.length) {
          // 静默刷新不能把用户已翻到第 2 页的内容重置回第 1 页：
          // 只合并新增记录，保留已加载的历史。
          final known = items.map((e) => e.digest).toSet();
          final merged = [...page.items, ...items.where((e) => !known.contains(e.digest))];
          items
            ..clear()
            ..addAll(sortActivityDesc(merged));
          // 游标必须保留用户已翻到的位置：这里重置成第 1 页的游标，
          // 下次 loadMore 会把同一批交易再次追加进来。
        } else {
          items
            ..clear()
            ..addAll(ordered);
          cursor = page.cursor;
          hasMore = page.hasMore;
        }
        loading = false;
      });
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        loading = false;
        // 已有数据时不清空列表：静默刷新失败不应把用户已有记录换成错误页。
        if (items.isEmpty) error = exception.toString();
      });
    }
  }

  Future<void> loadMore() async {
    if (!hasMore || loadingMore || loading) return;
    setState(() => loadingMore = true);
    try {
      final page = await SuiApi.instance.transactions(
        address: widget.controller.address,
        before: cursor,
        network: widget.controller.network,
      );
      if (!mounted) return;
      setState(() {
        // 按 digest 去重：翻页与静默刷新可能取回重叠的交易，
        // 直接 addAll 会让同一笔交易在列表里出现多次。
        final known = items.map((e) => e.digest).toSet();
        items
          ..addAll(page.items.where((e) => !known.contains(e.digest)))
          ..sort((a, b) {
            final ta = DateTime.tryParse(a.timestamp ?? '');
            final tb = DateTime.tryParse(b.timestamp ?? '');
            if (ta == null && tb == null) return 0;
            if (ta == null) return 1;
            if (tb == null) return -1;
            return tb.compareTo(ta);
          });
        cursor = page.cursor;
        hasMore = page.hasMore;
        loadingMore = false;
      });
      final address = widget.controller.address;
      if (address != null) {
        cache['${widget.controller.network}:$address'] = [...items];
      }
    } catch (exception) {
      // 分页失败必须提示：静默吞掉会让人以为已经到底了。
      if (mounted) {
        setState(() => loadingMore = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${context.tr('activity.loadMoreFailed')}: $exception')),
        );
      }
    }
  }

  /// 按自然日分组：一屏十几笔交易时，没有日期锚点根本找不到「三天前那笔」。
  /// 返回混合列表，`String` 是分组头，`ActivityItem` 是记录本身。
  List<Object> _groupByDay(List<ActivityItem> list) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final out = <Object>[];
    String? last;
    for (final item in list) {
      final time = DateTime.tryParse(item.timestamp ?? '')?.toLocal();
      final label = switch (time) {
        null => context.tr('common.timeUnknown'),
        final t when DateTime(t.year, t.month, t.day) == today => context.tr('common.today'),
        final t when today.difference(DateTime(t.year, t.month, t.day)).inDays == 1 => context.tr('common.yesterday'),
        final t when t.year == now.year =>
          context.trArgs('common.dateMonthDay', {'m': '${t.month}', 'd': '${t.day}'}),
        final t => context.trArgs('common.dateYearMonthDay', {
            'y': '${t.year}',
            'm': '${t.month}',
            'd': '${t.day}',
          }),
      };
      if (label != last) {
        out.add(label);
        last = label;
      }
      out.add(item);
    }
    return out;
  }

  Widget _dayHeader(BuildContext context, String label) => Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 8, left: 2),
        child: Row(
          children: [
            Text(
              label,
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: context.tone.textFaint, letterSpacing: 0.3),
            ),
            const SizedBox(width: 8),
            Expanded(child: Container(height: 1, color: context.tone.line)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final self = widget.controller.address?.toLowerCase();
    // 转入/转出必须看余额变动方向，不能只看 sender：
    // 给自己转账时 sender==self，转账给别人时对方也是 sender 转出的，
    // 只看 sender 会把「自己给自己」误判成转出，也看不出真正的接收方。
    final filtered = filter == 0
        ? items
        : items.where((item) {
            final summary = item.summaryFor(self);
            if (summary == null) return false;
            return filter == 1 ? !summary.incoming : summary.incoming;
          }).toList();
    return AppBackground(
      child: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: load,
          child: CustomScrollView(
            controller: scroll,
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
                sliver: SliverToBoxAdapter(
                  child: Column(
                    children: [
                      PageIntro(
                        title: context.tr('activity.title'),
                        subtitle: '${widget.controller.network == 'mainnet' ? 'Sui Mainnet' : widget.controller.network} · ${context.tr('activity.autoSync')}',
                        trailing: Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(color: context.colors.primary.withValues(alpha: 0.1), shape: BoxShape.circle),
                          child: Icon(Icons.receipt_long_rounded, color: context.colors.primary, size: 21),
                        ),
                      ),
                      const SizedBox(height: 22),
                      SegmentedButton<int>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(value: 0, label: Text(context.tr('activity.all'))),
                          ButtonSegment(value: 1, label: Text(context.tr('activity.outgoing'))),
                          ButtonSegment(value: 2, label: Text(context.tr('activity.incoming'))),
                        ],
                        selected: {filter},
                        onSelectionChanged: (value) => setState(() => filter = value.first),
                      ),
                    ],
                  ),
                ),
              ),
              if (loading && items.isEmpty)
                SliverFillRemaining(child: LoadingView(label: context.tr('activity.loading')))
              else if (error != null && items.isEmpty)
                SliverFillRemaining(
                  child: MessageView(icon: Icons.cloud_off_rounded, title: context.tr('activity.loadFailed'), message: error!, actionLabel: context.tr('common.retry'), onAction: load),
                )
              else if (filtered.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: MessageView(
                    icon: Icons.receipt_long_outlined,
                    title: filter == 0 ? context.tr('activity.noTx') : context.tr('activity.noFiltered'),
                    message: context.tr('activity.hint'),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 120),
                  sliver: Builder(
                    builder: (context) {
                      final rows = _groupByDay(filtered);
                      return SliverList.builder(
                        itemCount: rows.length + (loadingMore ? 1 : 0),
                        itemBuilder: (context, index) {
                          if (index == rows.length) {
                            return const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()));
                          }
                          final row = rows[index];
                          if (row is String) return _dayHeader(context, row);
                          final item = row as ActivityItem;
                          return ActivityTile(
                            item: item,
                            selfAddress: widget.controller.address,
                            // 全量列表同样显示方法名，不然「交易类型」还是看不出来。
                            showMethod: true,
                            onTap: () => Navigator.push(
                              context,
                              MaterialPageRoute(builder: (_) => DetailScreen(controller: widget.controller, kind: DetailKind.transaction, value: item.digest)),
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
