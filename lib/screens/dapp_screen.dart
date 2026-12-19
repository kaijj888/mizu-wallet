import '../widgets/sheets.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:sui_dart/grpc/sui_grpc_client.dart';
import 'package:sui_dart/sui.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../core/dapps.dart';
import '../core/models.dart';
import '../core/tx_intent.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/motion.dart';
import '../widgets/sign_auth.dart';
import 'explorer_screen.dart';

/// 搜索兜底：DuckDuckGo（国内可达性比 Google 好）。
const _searchBase = 'https://duckduckgo.com/?q=';

/// 地址输入的解析结果。
///
/// 把「能不能打开」和「有什么风险」跟 URL 分开，界面才能给出人话提示，
/// 而不是把非法输入直接塞给 WebView 变成一张白屏。
class UrlParseResult {
  const UrlParseResult({this.url = '', this.error, this.warning});

  /// 规范化后的可加载地址（错误时为空）。
  final String url;

  /// 无法解析时给用户看的原因。
  final String? error;

  /// 能打开但需要提醒的风险（例如 http 被升级成 https）。
  final String? warning;

  bool get ok => error == null && url.isNotEmpty;
}

/// 用户习惯只输 `baidu.com`。这里按浏览器的做法补全：
/// - `example.com` → `https://example.com`；
/// - `http://example.com` → 尝试升级成 `https://example.com`（失败页可退回 http）；
/// - 其它协议、残缺地址 → 返回明确错误，不加载；
/// - 关键词 → DuckDuckGo 搜索。
UrlParseResult parseUrlInput(String input) {
  final value = input.trim();
  if (value.isEmpty) {
    return UrlParseResult(error: AppLocalizations.tOf('dapp.urlEmpty'));
  }
  final lower = value.toLowerCase();

  // 明文 http：先升级 https。真正的 http 站点可以在失败页手动降级。
  if (lower.startsWith('http://')) {
    final rest = value.substring(7).trim();
    if (rest.isEmpty) {
      return UrlParseResult(error: AppLocalizations.tOf('dapp.urlMissingHostHttp'));
    }
    final authority = rest.split(RegExp(r'[/?#]')).first;
    if (!_isValidAuthority(authority)) {
      return UrlParseResult(
        error: AppLocalizations.tOf('dapp.urlInvalidHost', {'host': authority}),
      );
    }
    return UrlParseResult(
      url: 'https://$rest',
      warning: AppLocalizations.tOf('dapp.urlUpgradedToHttps'),
    );
  }

  if (lower.startsWith('https://')) {
    final rest = value.substring(8).trim();
    if (rest.isEmpty) {
      return UrlParseResult(error: AppLocalizations.tOf('dapp.urlMissingHostHttps'));
    }
    final authority = rest.split(RegExp(r'[/?#]')).first;
    if (!_isValidAuthority(authority)) {
      return UrlParseResult(
        error: AppLocalizations.tOf('dapp.urlInvalidHost', {'host': authority}),
      );
    }
    return UrlParseResult(url: value);
  }

  // 其它协议一律不在钱包里打开（javascript:/intent:/file: 等）。
  final scheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]*:').firstMatch(value);
  if (scheme != null) {
    final name = scheme.group(0)!;
    return UrlParseResult(
      error: AppLocalizations.tOf('dapp.urlUnsupportedScheme', {
        'scheme': name.substring(0, name.length - 1),
      }),
    );
  }

  // 带空格 / 0x 开头：当搜索词处理（"cetus sui"、链上哈希）。
  if (value.contains(RegExp(r'\s')) || lower.startsWith('0x')) {
    return UrlParseResult(
      url: '$_searchBase${Uri.encodeQueryComponent(value)}',
    );
  }

  if (_looksLikeHost(value)) {
    final authority = value.split(RegExp(r'[/?#]')).first;
    if (!_isValidAuthority(authority)) {
      return UrlParseResult(error: AppLocalizations.tOf('dapp.urlInvalidAddress', {'value': value}));
    }
    return UrlParseResult(url: 'https://$value');
  }

  // 普通词组：交给搜索引擎，不报错。
  return UrlParseResult(url: '$_searchBase${Uri.encodeQueryComponent(value)}');
}

/// 兼容旧调用：解析失败返回空字符串。
String normalizeUrl(String input) => parseUrlInput(input).url;

/// 是否为 normalizeUrl 生成的搜索页地址。
bool isSearchUrl(String url) => url.startsWith(_searchBase);

/// 输入是否能当网址看（用于首页搜索框：是网址就不当关键词过滤目录）。
bool _isUrlLike(String input) {
  final value = input.trim();
  if (value.isEmpty) return false;
  final lower = value.toLowerCase();
  if (lower.startsWith('http://') || lower.startsWith('https://')) return true;
  if (value.contains(' ')) return false;
  return _looksLikeHost(value);
}

/// host 段是否可信：非空、不含用户信息（避免 user@host 钓鱼）、端口合法。
bool _isValidAuthority(String authority) {
  if (authority.isEmpty || authority.contains('@')) return false;
  try {
    final uri = Uri.parse('https://$authority');
    final host = uri.host;
    if (host.isEmpty) return false;
    if (host == 'localhost') return true;
    if (host.startsWith('[')) return true; // IPv6 字面量
    if (RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host)) return true;
    if (!host.contains('.')) return false;
    // 排除 1.5 这类「版本号」，但不限制国际化域名。
    return !RegExp(r'^\d+$').hasMatch(host.split('.').last);
  } catch (_) {
    return false;
  }
}

/// 判定「像域名」：localhost、IP、或含点的 host 且 TLD 像字母。
bool _looksLikeHost(String value) {
  // 去掉路径 / 查询后再判断主机段。
  final hostPart = value.split(RegExp(r'[/?#]')).first;
  if (hostPart.isEmpty) return false;
  final host = hostPart.contains(':') ? hostPart.split(':').first : hostPart;
  if (host.isEmpty) return false;
  if (host.toLowerCase() == 'localhost') return true;
  // IPv6 字面量 [::1]
  if (host.startsWith('[')) return true;
  // IPv4
  if (RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(host)) return true;
  if (!host.contains('.')) return false;
  final tld = host.split('.').last;
  // TLD 至少两位字母（含 xn-- 国际化域名），把 `1.5` 这类数字排除掉。
  return RegExp(r'^[a-zA-Z]{2,}$').hasMatch(tld) ||
      tld.toLowerCase().startsWith('xn--');
}

/// DApp 首页：搜索 + 认证应用目录。
class DappScreen extends StatefulWidget {
  const DappScreen({super.key, required this.controller});
  final WalletController controller;
  @override
  State<DappScreen> createState() => _DappScreenState();
}

class _DappScreenState extends State<DappScreen> {
  final search = TextEditingController();
  String keyword = '';

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> _open(String input) async {
    // 所有入口统一走 parseUrlInput：不带协议也能开，非法输入先给提示。
    final parsed = parseUrlInput(input);
    if (!parsed.ok) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(parsed.error!)));
      return;
    }
    final target = parsed.url;
    // 搜索词直接进浏览器，不弹未知站点确认（否则每搜一次都要点一次）。
    if (!isSearchUrl(target) && !DappCatalog.isVerified(target)) {
      final host = Uri.tryParse(target)?.host ?? target;
      var agreed = false;
      final ok = await showLiquidSheet<bool>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        builder: (sheetContext) => StatefulBuilder(
          builder: (sheetContext, setSheetState) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Icons.gpp_maybe_outlined,
                        color: context.tone.warning,
                        size: 30,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          context.tr('dapp.riskTitle'),
                          style: sheetContext.text.titleLarge?.copyWith(
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    context.tr('dapp.riskBody').replaceAll('{host}', host),
                    style: const TextStyle(height: 1.6, fontSize: 13),
                  ),
                  const SizedBox(height: 10),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: agreed,
                    onChanged: (value) =>
                        setSheetState(() => agreed = value ?? false),
                    title: Text(
                      context.tr('dapp.riskAgree'),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(sheetContext, false),
                          child: Text(context.tr('common.cancel')),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: agreed
                              ? () => Navigator.pop(sheetContext, true)
                              : null,
                          child: Text(context.tr('dapp.custom')),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      if (ok != true || !mounted) return;
    }
    if (!mounted) return;
    // 统一使用应用内浏览器（WebView + Sui 钱包注入），不再跳外部浏览器。
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            DappWebView(controller: widget.controller, initialUrl: target),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    // 顶部三段（标题 / 连接引导 / 自建浏览器）是静态的，和搜索结果无关；
    // 目录部分单独做成一个 sliver group（`_DappCatalog`），它自己有 state。
    // 这样在搜索框里打字时只有目录重建，上面的引导卡不会被牵连 ——
    // 旧写法把 keyword 放在本页 state 里，每按一个键整页（含 17 张卡片）
    // 全部重建，键盘输入会明显掉帧。
    return AppBackground(
      child: SafeArea(
        bottom: false,
        child: CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpace.page,
                14,
                AppSpace.page,
                0,
              ),
              sliver: SliverList.list(children: [
            stagger(
              0,
              PageIntro(
                title: context.tr('dapp.title'),
                subtitle: context.tr('dapp.subtitle'),
              ),
            ),
            const SizedBox(height: 16),
            // 「在 dApp 里怎么选到我的钱包」——这是用户问得最多、也最容易卡住的一步。
            stagger(1, Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                gradient: tone.heroGradient,
                borderRadius: BorderRadius.circular(AppRadius.xl),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const MizuLogo(size: 28),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          context.tr('dapp.connectGuideTitle'),
                          maxLines: 2,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14.5,
                            fontWeight: FontWeight.w900,
                            height: 1.3,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  for (final step in const [
                    ('1', 'dapp.connectStep1'),
                    ('2', 'dapp.connectStep2'),
                    ('3', 'dapp.connectStep3'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 7),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            width: 17,
                            height: 17,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.14),
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              step.$1,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              context.tr(step.$2),
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.78),
                                fontSize: 12,
                                height: 1.5,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 6),
                  Text(
                    context.tr('dapp.connectGuideNote'),
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.42),
                      fontSize: 10.5,
                      height: 1.55,
                    ),
                  ),
                ],
              ),
            ), offset: 18),
            const SizedBox(height: 20),
            // 「钱包原生工具」区块：区块浏览器是 Mizu 自己做的链上工具，
            // 与「连接钱包」一样属于钱包自带能力，所以放在页面顶部、
            // 紧挨连接钱包引导卡；绝不混进下面「认证应用」目录 ——
            // 那个目录里全是第三方 DApp，混在一起会让用户误以为
            // 浏览器也是外部站点、需要连接钱包才能用。
            // 标题和卡片必须同一批入场：只动卡片会让标题孤零零地悬在
            // 一片空白上，看起来像渲染到一半。
            stagger(
              2,
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SectionTitle(context.tr('dapp.selfExplorer.section')),
                  const SizedBox(height: 10),
                  _selfExplorerCard(context),
                ],
              ),
              offset: 14,
            ),
            const SizedBox(height: 20),
            ]),
            ),
            // 目录：搜索框 + 结果列表。内部自己管关键词，打字不牵动上面。
            _DappCatalog(search: search, onOpen: _open),
            const SliverToBoxAdapter(child: SizedBox(height: 130)),
          ],
        ),
      ),
    );
  }

  /// 自建区块浏览器入口卡片。
  ///
  /// 位置刻意放在页面顶部「连接钱包」引导卡相邻处，并明确标注
  /// 「Mizu 自建 · 非第三方 DApp」：它是钱包原生能力，不是下面的外部应用，
  /// 用户不需要连接钱包、也不需要打开 WebView 就能用。
  Widget _selfExplorerCard(BuildContext context) {
    final tone = context.tone;
    return Pressable(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ExplorerScreen(controller: widget.controller),
        ),
      ),
      borderRadius: BorderRadius.circular(AppRadius.lg),
      child: Container(
        padding: const EdgeInsets.all(AppSpace.inset),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              tone.accent.withValues(alpha: tone.isDark ? 0.16 : 0.10),
              tone.surfaceAlt,
            ],
          ),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: tone.accent.withValues(alpha: 0.28)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: tone.accent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(AppRadius.sm),
                  ),
                  child: Icon(Icons.explore_rounded, size: 21, color: tone.accent),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 320dp + 1.3x 缩放时「标题 + 徽标」一行放不下会溢出，
                      // 用 Wrap 让徽标自动折到下一行（窄屏自适应）。
                      Wrap(
                        spacing: 7,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            context.tr('dapp.selfExplorer.title'),
                            style: AppType.cardTitle.copyWith(color: tone.text),
                          ),
                          Tag(
                            context.tr('dapp.selfExplorer.badge'),
                            color: tone.accent,
                            icon: Icons.verified_outlined,
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        context.tr('dapp.selfExplorer.sub'),
                        style: AppType.micro.copyWith(color: tone.textSoft),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, size: 19, color: tone.accent),
              ],
            ),
            const SizedBox(height: 11),
            Text(
              context.tr('dapp.selfExplorer.note'),
              style: AppType.caption.copyWith(color: tone.textSoft),
            ),
            const SizedBox(height: 11),
            Row(
              children: [
                Icon(Icons.arrow_forward_rounded, size: 14, color: tone.accent),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    context.tr('dapp.selfExplorer.open'),
                    style: AppType.badge.copyWith(color: tone.accent),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const Spacer(),
                // 与下方「认证应用」形成明确视觉区分：这里没有 URL、没有 WebView 标识。
                Icon(Icons.lock_outline_rounded, size: 12, color: tone.textFaint),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    context.langCode == 'zh' ? '钱包内原生' : 'Native in-wallet',
                    style: AppType.micro.copyWith(color: tone.textFaint),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.end,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 内置浏览器：WebView + Sui Wallet Standard 注入 + 签名确认。
///
/// 布局对齐 Chrome：顶部只有一条可编辑地址栏（不重复显示网址），
/// 底部是一条固定工具栏（后退 / 前进 / 主页 / 刷新 / 更多），
/// 主页是空白起始页 + dApp 目录，点小房子回这里而不是退出浏览器。
class DappWebView extends StatefulWidget {
  const DappWebView({
    super.key,
    required this.controller,
    required this.initialUrl,
  });
  final WalletController controller;
  final String initialUrl;
  @override
  State<DappWebView> createState() => _DappWebViewState();
}

class _DappWebViewState extends State<DappWebView> {
  late final WebViewController webView;
  final TextEditingController _urlController = TextEditingController();
  final FocusNode _urlFocus = FocusNode();

  double progress = 0;
  bool loading = false;
  String currentHost = '';
  bool connected = false;

  /// 加载失败：显示错误页 + 重试，避免白屏。
  String? loadError;

  /// 地址栏输入非法时的提示（不加载、不白屏）。
  String? _inputError;

  /// 当前地址（复制链接、刷新兜底都用它）。
  String _currentUrl = '';

  /// 最近一次请求的地址（页面还没回调时用它兜底）。
  String _lastUrl = '';

  /// 是否停在内部起始页：true 时 WebView 隐身，不销毁 controller。
  bool _showHome = false;

  /// WebView 是否已开始加载：未开始时 canGoBack/canGoForward 不可信。
  bool _started = false;

  /// 缓存的导航可用性，避免每帧 await canGoBack/canGoForward。
  bool _canBack = false;
  bool _canForward = false;

  /// 当前钱包公钥（hex），注入给 DApp。未解锁时为空。
  String _publicKeyHex = '';
  bool _backgroundApplied = false;

  bool get _isInsecure =>
      !_showHome && Uri.tryParse(_currentUrl)?.scheme == 'http';

  @override
  void initState() {
    super.initState();
    final address = widget.controller.address ?? '';
    // 入口也走 normalizeUrl：initialUrl 可能是裸域名。
    final start = normalizeUrl(widget.initialUrl);
    _showHome = start.isEmpty;
    _lastUrl = start;
    _urlController.text = start;
    _urlFocus.addListener(_onFocusChanged);
    webView = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.transparent)
      ..addJavaScriptChannel('MizuBridge', onMessageReceived: _onBridgeMessage)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (value) {
            if (!mounted || _showHome) return;
            setState(() {
              progress = value / 100;
              loading = value < 1;
            });
          },
          // 只放行 http/https。javascript:/file:/data: 等伪协议一律拦截，
          // 避免脚本或本地文件通过地址栏注入。
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (uri == null) return NavigationDecision.prevent;
            // 明文 http 一律拦下（2026-11-08 安全收紧）。
            //
            // 应用清单已关掉 usesCleartextTraffic，系统层也会拒绝；这里再拦
            // 一次是为了**给出人能看懂的提示**，而不是让页面白屏/报错码。
            // 钱包里打开的页面会请求签名，明文页面意味着页面本身可被篡改。
            if (uri.scheme == 'http') {
              _notifyInsecure(request.url);
              return NavigationDecision.prevent;
            }
            // about:blank 是 DApp 弹窗的常规落点，放行。
            final allowed =
                uri.scheme == 'https' || request.url == 'about:blank';
            return allowed
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onPageStarted: (url) {
            if (!mounted) return;
            setState(() {
              _started = true;
              _currentUrl = url;
              currentHost = Uri.tryParse(url)?.host ?? '';
              loadError = null;
              loading = true;
              progress = 0;
            });
            _syncAddressField(url);
            _refreshNav();
          },
          onPageFinished: (url) async {
            if (!mounted) return;
            setState(() {
              _started = true;
              _currentUrl = url;
              currentHost = Uri.tryParse(url)?.host ?? '';
              loading = false;
              progress = 1;
            });
            _syncAddressField(url);
            // 每次页面加载完成后注入钱包提供方
            try {
              await webView.runJavaScript(
                walletInjectionJs(
                  address: address,
                  network: widget.controller.network,
                  publicKeyHex: _publicKeyHex,
                ),
              );
            } catch (_) {}
            await _refreshNav();
          },
          // 单页应用内部路由不会触发 onPageStarted，这里也要同步地址与可用性。
          onUrlChange: (change) {
            if (!mounted) return;
            final url = change.url;
            if (url == null || url.isEmpty) return;
            setState(() {
              _currentUrl = url;
              currentHost = Uri.tryParse(url)?.host ?? '';
            });
            _syncAddressField(url);
            _refreshNav();
          },
          // 加载失败：显示可重试的人话错误页，而不是白屏。
          onWebResourceError: (error) {
            if (!mounted) return;
            // 只处理主文档错误，子资源失败（如统计脚本）不应打断页面。
            if (error.isForMainFrame ?? true) {
              setState(() {
                loadError = error.description;
                loading = false;
                progress = 1;
              });
            }
          },
          onHttpError: (error) {
            if (!mounted) return;
            final status = error.response?.statusCode;
            if (status == null || status < 400) return;
            // Android 的 onReceivedHttpError 对子资源（图片/脚本 404）也会回调，
            // 只有和主文档同 host+path 的响应才算「页面打不开」，否则会误盖错误页。
            final failed = error.request?.uri;
            final main = Uri.tryParse(_currentUrl);
            if (failed != null && main != null && main.host.isNotEmpty) {
              if (failed.host != main.host || failed.path != main.path) return;
            }
            setState(() {
              loadError = 'HTTP $status';
              loading = false;
              progress = 1;
            });
          },
        ),
      );
    // 起始页不预加载任何地址；有入口地址才真正发起请求。
    if (!_showHome) {
      _load(start, notify: false);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // WebView 底色跟随主题，避免浅色主题下加载瞬间闪一块黑。
    if (!_backgroundApplied) {
      _backgroundApplied = true;
      webView.setBackgroundColor(context.tone.bg);
    }
  }

  @override
  void dispose() {
    _urlFocus.removeListener(_onFocusChanged);
    _urlFocus.dispose();
    _urlController.dispose();
    super.dispose();
  }

  /// §五.1 收起地址栏键盘：只清焦点、不改动输入内容，也不触发导航。
  /// onTapOutside（Flutter 区域）与 WebView 外 Listener（原生视图区域）
  /// 共用这一个入口，保证两处行为一致。
  void _dismissKeyboard() {
    if (_urlFocus.hasFocus) {
      _urlFocus.unfocus();
    } else {
      // 某些输入法在焦点已丢但键盘仍浮着时，需要显式隐藏输入框。
      FocusManager.instance.primaryFocus?.unfocus();
    }
  }

  void _onFocusChanged() {
    if (!mounted) return;
    if (_urlFocus.hasFocus) {
      // 聚焦即全选，方便直接覆盖输入。
      final text = _urlController.text;
      _urlController.selection = TextSelection(
        baseOffset: 0,
        extentOffset: text.length,
      );
    } else {
      _syncAddressField(
        _showHome ? '' : (_currentUrl.isNotEmpty ? _currentUrl : _lastUrl),
      );
    }
    setState(() {});
  }

  /// 地址栏内容跟随页面地址；用户正在编辑时绝不覆盖。
  void _syncAddressField(String url) {
    if (_urlFocus.hasFocus) return;
    // 已经回到起始页时，后台页面加载完成也不应该把网址写回地址栏。
    final target = _showHome ? '' : url;
    if (_urlController.text == target) return;
    _urlController.value = TextEditingValue(
      text: target,
      selection: const TextSelection.collapsed(offset: 0),
    );
  }

  /// 真正发起请求：捕获 WebView 层的异常，失败落到错误页。
  Future<void> _load(String url, {bool notify = true, String? warning}) async {
    if (_urlFocus.hasFocus) _urlFocus.unfocus();
    setState(() {
      _showHome = false;
      loadError = null;
      _inputError = null;
      loading = true;
      progress = 0;
      _lastUrl = url;
      _currentUrl = url;
      currentHost = Uri.tryParse(url)?.host ?? '';
    });
    _syncAddressField(url);
    if (warning != null && notify) _toast(warning);
    try {
      await webView.loadRequest(Uri.parse(url));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        loadError = error.toString();
        loading = false;
      });
    }
  }

  /// 统一入口：规范化地址后加载。搜索词会变成 DuckDuckGo 结果页。
  Future<void> _navigate(String input) async {
    final parsed = parseUrlInput(input);
    if (!parsed.ok) {
      setState(() => _inputError = parsed.error);
      return;
    }
    await _load(parsed.url, warning: parsed.warning);
  }

  void _onSubmitAddress(String value) {
    final parsed = parseUrlInput(value);
    if (!parsed.ok) {
      setState(() => _inputError = parsed.error);
      return;
    }
    _navigate(value);
  }

  /// 重新加载当前页面（错误页的重试按钮用）。
  void _reload() {
    final url = _currentUrl.isNotEmpty ? _currentUrl : _lastUrl;
    if (url.isEmpty) return;
    _load(url);
  }

  /// 刷新：正常浏览时 reload 当前页；还没开始加载时退回上次地址。
  void _refresh() {
    if (_showHome) return;
    if (!_started) {
      _reload();
      return;
    }
    setState(() {
      loadError = null;
      loading = true;
      progress = 0;
    });
    webView.reload();
  }

  /// 停止加载：webview_flutter 没有暴露 stopLoading，用页面内的
  /// window.stop() 停掉剩余资源（与 Chrome 的停止行为一致）。
  Future<void> _stopLoading() async {
    try {
      await webView.runJavaScript('window.stop();');
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      loading = false;
      progress = 1;
    });
  }

  /// 缓存 canGoBack / canGoForward：异步查询只在这些时机做，不在每帧 build 里 await。
  Future<void> _refreshNav() async {
    if (!mounted) return;
    var back = false;
    var forward = false;
    if (_started) {
      try {
        back = await webView.canGoBack();
        forward = await webView.canGoForward();
      } catch (_) {
        back = false;
        forward = false;
      }
    }
    if (!mounted) return;
    if (back == _canBack && forward == _canForward) return;
    setState(() {
      _canBack = back;
      _canForward = forward;
    });
  }

  /// 退出 DApp 浏览器。
  ///
  /// 必须用 pop 而不是 maybePop：外层 PopScope(canPop: false) 会把 maybePop
  /// 原样挡回来，页面就永远退不出去（用户只能在后台杀钱包）。
  void _exitDapp() {
    if (mounted) Navigator.of(context).pop();
  }

  /// 系统返回键 / 侧滑手势：优先回退一层 WebView 历史，无历史才真正退出页面。
  Future<void> _handleSystemBack() async {
    if (!mounted) return;
    // 正在输入：先收起键盘，不退出页面。
    if (_urlFocus.hasFocus) {
      _urlFocus.unfocus();
      return;
    }
    // 起始页没有历史可退，直接退出浏览器。
    if (_showHome || !_started) {
      _exitDapp();
      return;
    }
    var back = false;
    try {
      back = await webView.canGoBack();
    } catch (_) {
      back = false;
    }
    if (!mounted) return;
    if (back) {
      await webView.goBack();
      if (!mounted) return;
      await _refreshNav();
      return;
    }
    _exitDapp();
  }

  /// 回到内部起始页：WebView 隐身但 controller 保留，不退出浏览器。
  void _goHome() {
    if (_showHome) return;
    _urlFocus.unfocus();
    setState(() {
      _showHome = true;
      loadError = null;
      _inputError = null;
      loading = false;
      progress = 0;
      _currentUrl = '';
      currentHost = '';
      _canBack = false;
      _canForward = false;
    });
    _urlController.clear();
  }

  Future<void> _copyCurrentUrl({String? message}) async {
    final url = _currentUrl.isNotEmpty ? _currentUrl : _lastUrl;
    if (url.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    _toast(message ?? context.tr('dapp.linkCopied'));
  }

  void _toast(String message) {
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(milliseconds: 1800),
      ),
    );
  }

  /// 「更多」菜单：复制、外部打开、刷新、回首页、清缓存。
  Future<void> _showActions() async {
    final action = await showLiquidSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        Widget item(
          String value,
          IconData icon,
          String label, {
          bool enabled = true,
        }) => ListTile(
          enabled: enabled,
          leading: Icon(
            icon,
            size: 20,
            color: enabled
                ? sheetContext.tone.textSoft
                : sheetContext.tone.textFaint.withValues(alpha: 0.4),
          ),
          title: Text(
            label,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          onTap: enabled ? () => Navigator.pop(sheetContext, value) : null,
        );
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              item('copy', Icons.copy_rounded, context.tr('dapp.copyCurrentLink'), enabled: !_showHome),
              item(
                'external',
                Icons.open_in_new_rounded,
                context.tr('dapp.copyToSystemBrowser'),
                enabled: !_showHome,
              ),
              item('reload', Icons.refresh_rounded, context.tr('common.refresh'), enabled: !_showHome),
              item('home', Icons.home_rounded, context.tr('common.home'), enabled: !_showHome),
              item('clear', Icons.delete_sweep_rounded, context.tr('dapp.clearCache')),
              const Divider(height: 8),
              item('exit', Icons.close_rounded, context.tr('dapp.exitBrowser')),
              const SizedBox(height: 6),
            ],
          ),
        );
      },
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'copy':
        await _copyCurrentUrl();
        break;
      case 'external':
        // 项目未引入 url_launcher，这里复制链接并提示粘到系统浏览器，避免新增依赖。
        await _copyCurrentUrl(message: context.tr('dapp.linkCopiedToBrowser'));
        break;
      case 'reload':
        _refresh();
        break;
      case 'home':
        _goHome();
        break;
      case 'clear':
        await webView.clearCache();
        if (!mounted) return;
        _toast(context.tr('dapp.cacheCleared'));
        break;
      case 'exit':
        _exitDapp();
        break;
    }
  }

  void _reply(String id, {String? result, String? error}) {
    webView.runJavaScript(dappResponseJs(id, result: result, error: error));
  }

  Future<void> _onBridgeMessage(JavaScriptMessage message) async {
    Map<String, dynamic> request;
    try {
      request = jsonDecode(message.message) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final id = request['id'] as String? ?? '';
    final method = request['method'] as String? ?? '';
    final params = (request['params'] as Map?)?.cast<String, dynamic>() ?? {};
    final embedded = _embeddedOrigin(request['origin'] as String?);

    switch (method) {
      case 'connect':
        final ok = await _approval(
          title: context.tr('dapp.connectTitle'),
          body: context
              .tr('dapp.connectBody')
              .replaceAll('{host}', currentHost),
          icon: Icons.link_rounded,
          embeddedOrigin: embedded,
        );
        if (!mounted) return;
        if (ok) {
          connected = true;
          // 同步连接状态到注入脚本：旧版 DApp 通过 window.__mizuConnected 判断授权。
          await webView.runJavaScript('window.__mizuConnected = true;');
          _reply(id, result: '{}');
        } else {
          _reply(id, error: context.tr('dapp.rejected'));
        }
        break;
      case 'disconnect':
        connected = false;
        await webView.runJavaScript('window.__mizuConnected = false;');
        _reply(id, result: '{}');
        break;
      case 'signAndExecuteTransaction':
        await _handleTransaction(id, params, execute: true, embeddedOrigin: embedded);
        break;
      case 'signTransaction':
        await _handleTransaction(id, params, execute: false, embeddedOrigin: embedded);
        break;
      case 'signPersonalMessage':
        await _handleMessage(id, params, embeddedOrigin: embedded);
        break;
      default:
        _reply(id, error: 'Unsupported method: $method');
    }
  }

  /// [embeddedOrigin]：请求实际发起方的源。与顶层地址栏不一致时，
  /// 说明它来自页面里内嵌的 iframe —— 弹窗必须把这件事说出来，
  /// 否则用户看到的永远是那个可信的顶层域名（典型 iframe 钓鱼）。
  Future<bool> _approval({
    required String title,
    required String body,
    required IconData icon,
    ParsedTxIntent? intent,
    String? embeddedOrigin,
  }) async {
    final result = await showLiquidSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: sheetContext.colors.primary.withValues(
                          alpha: 0.12,
                        ),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(icon, color: sheetContext.colors.primary),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        title,
                        style: sheetContext.text.titleLarge?.copyWith(
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ],
                ),
                if (currentHost.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  // 域名放最前面：钓鱼站最常见的套路就是伪造一个几乎一样的界面，
                  // 用户唯一能核对的锚点就是这个 host。
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
                    decoration: BoxDecoration(
                      color: sheetContext.tone.surfaceAlt,
                      borderRadius: BorderRadius.circular(AppRadius.xs),
                      border: Border.all(color: sheetContext.tone.line),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.lock_outline_rounded, size: 14, color: sheetContext.tone.success),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            currentHost,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, fontFamily: 'monospace'),
                          ),
                        ),
                        Text(
                          context.tr('dapp.requestAuth'),
                          style: TextStyle(fontSize: 10.5, color: sheetContext.tone.textFaint, fontWeight: FontWeight.w600),
                        ),
                      ],
                    ),
                  ),
                ],
                if (embeddedOrigin != null && embeddedOrigin.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
                      decoration: BoxDecoration(
                        color: sheetContext.tone.warning.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(AppRadius.xs),
                        border: Border.all(color: sheetContext.tone.warning.withValues(alpha: 0.45)),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.report_gmailerrorred_rounded, size: 16, color: sheetContext.tone.warning),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              context.trArgs('dapp.embeddedOrigin', {'origin': embeddedOrigin}),
                              style: TextStyle(
                                fontSize: 11.5,
                                height: 1.4,
                                fontWeight: FontWeight.w700,
                                color: sheetContext.tone.warning,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 14),
                Text(body, style: const TextStyle(height: 1.55, fontSize: 13)),
                const SizedBox(height: 10),
                GlassCard(
                  radius: 14,
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Icon(
                        Icons.account_balance_wallet_outlined,
                        size: 18,
                        color: sheetContext.colors.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${widget.controller.accountName} · ${shortAddress(widget.controller.address)}',
                          style: TextStyle(
                            fontSize: 12,
                            color: sheetContext.colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                // 待签交易内容：用户必须看清收款人 / 金额 / 合约调用，不能盲签。
                if (intent != null) ...[
                  const SizedBox(height: 12),
                  _intentCard(sheetContext, intent),
                ],
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => Navigator.pop(sheetContext, false),
                        child: Text(context.tr('dapp.reject')),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () => Navigator.pop(sheetContext, true),
                        child: Text(context.tr('dapp.approve')),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    return result == true;
  }

  /// 待签交易的可读明细。
  Widget _intentCard(BuildContext sheetContext, ParsedTxIntent intent) {
    final rows = <Widget>[];
    if (intent.function != null) {
      rows.add(
        _intentRow(
          sheetContext,
          Icons.code_rounded,
          sheetContext.tr('dapp.intentCall'),
          '${intent.module ?? '?'}::${intent.function}',
        ),
      );
    }
    for (final recipient in intent.recipients) {
      rows.add(
        _intentRow(
          sheetContext,
          Icons.call_received_rounded,
          sheetContext.tr('dapp.intentRecipient'),
          shortAddress(recipient, head: 10, tail: 8),
          valueColor: context.tone.warning,
          monospace: true,
        ),
      );
    }
    for (var i = 0; i < intent.amounts.length; i++) {
      final coinType = i < intent.coinTypes.length ? intent.coinTypes[i] : null;
      final text = coinType != null
          ? '${formatMist(intent.amounts[i].toString(), coinType: coinType)} ${displaySymbol(coinType)}'
          : intent.amounts[i].toString();
      rows.add(
        _intentRow(
          sheetContext,
          Icons.payments_outlined,
          sheetContext.tr('dapp.intentAmount'),
          text,
          valueColor: context.tone.danger,
        ),
      );
    }
    // 未知命令必须单独提示：kind 只表示主导命令，一笔交易里只要有
    // 一条命令没看懂（hasUnknown），就要明确告知用户。
    if (intent.hasUnknown) {
      rows.add(
        _intentRow(
          sheetContext,
          Icons.help_outline_rounded,
          sheetContext.tr('dapp.intentUnknown'),
          intent.unknownCommands.join(', '),
          valueColor: context.tone.warning,
        ),
      );
    }
    if (intent.raw.isEmpty) {
      rows.add(
        _intentRow(
          sheetContext,
          Icons.help_outline_rounded,
          sheetContext.tr('dapp.intentUnknown'),
          sheetContext.tr('dapp.intentUnknownHint'),
          valueColor: context.tone.warning,
        ),
      );
    }
    return GlassCard(
      radius: 14,
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.receipt_long_outlined,
                size: 16,
                color: sheetContext.colors.onSurfaceVariant,
              ),
              const SizedBox(width: 6),
              Text(
                sheetContext.tr('dapp.intentTitle'),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: sheetContext.colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ...rows,
        ],
      ),
    );
  }

  Widget _intentRow(
    BuildContext sheetContext,
    IconData icon,
    String label,
    String value, {
    Color? valueColor,
    bool monospace = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 14, color: sheetContext.colors.onSurfaceVariant),
        const SizedBox(width: 8),
        SizedBox(
          width: 74,
          child: Text(
            label,
            style: TextStyle(
              fontSize: 11,
              color: sheetContext.colors.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: valueColor ?? sheetContext.colors.onSurface,
              fontFamily: monospace ? 'monospace' : null,
            ),
          ),
        ),
      ],
    ),
  );

  /// 解析 bridge 传来的交易负载。
  ///
  /// JS 侧统一交给 { format, data }：format 为 'json'（TS SDK toJSON 的结果）
  /// 或 'base64'（BCS 字节）。这里再按内容特征兜底区分
  /// TransactionData（完整交易）与 TransactionKind（仅 PTB）。
  ParsedDappTx? _parseTxPayload(dynamic payload) {
    if (payload == null) return null;
    String data;
    var format = '';
    if (payload is Map) {
      final map = payload.cast<String, dynamic>();
      data = map['data']?.toString() ?? '';
      format = map['format']?.toString() ?? '';
    } else {
      data = payload.toString();
    }
    if (data.trim().isEmpty) return null;
    final trimmed = data.trim();
    // JSON 直接可解析；base64 需区分 data / kind 两种 BCS 布局。
    if (format == 'json' || trimmed.startsWith('{')) {
      return TxIntentParser.parseTransaction(trimmed);
    }
    return TxIntentParser.parseTransaction(trimmed);
  }

  Future<void> _handleTransaction(
    String id,
    Map<String, dynamic> params, {
    required bool execute,
    String? embeddedOrigin,
  }) async {
    final rejected = context.tr('dapp.rejected');
    final txExecFailed = context.tr('dapp.txExecFailed');
    if (widget.controller.watchOnly) {
      _reply(id, error: context.tr('wallet.watchNoSend'));
      return;
    }
    // 解析待签交易内容：解析不出来就不给签，避免盲签任意字节。
    final parsed = _parseTxPayload(params['transaction']);
    if (parsed == null) {
      _reply(id, error: context.tr('dapp.unparsableTx'));
      return;
    }
    final intent = parsed.intent;

    // 交易自带的 sender 必须与当前钱包一致：否则用本钱包密钥签出来的
    // 签名在链上必然失败，且会让用户误以为签的是自己的账户。
    final walletAddress = widget.controller.address ?? '';
    final txSender = parsed.sender;
    if (txSender != null &&
        txSender.isNotEmpty &&
        !_sameAddress(txSender, walletAddress)) {
      _reply(id, error: context.tr('dapp.senderMismatch'));
      return;
    }

    final ok = await _approval(
      title: context.tr('dapp.signTitle'),
      body: context.tr('dapp.signTxBody').replaceAll('{host}', currentHost),
      icon: Icons.draw_outlined,
      intent: intent,
      embeddedOrigin: embeddedOrigin,
    );
    if (!ok || !mounted) {
      _reply(id, error: rejected);
      return;
    }
    final password = await SignAuth.ask(
      context,
      widget.controller,
      title: context.tr('dapp.needPassword'),
      subtitle: currentHost,
    );
    if (password == null || !mounted) {
      _reply(id, error: rejected);
      return;
    }
    // 拿到密码的同时取出真实公钥注入给 DApp（不额外要求用户输入）。
    _publicKeyHex = await widget.controller.currentPublicKeyHex(password) ?? '';
    if (!mounted) return;
    // 签名与上链需要密钥派生 + 网络往返，全程显示遮罩防连点。
    _showSigningOverlay(context.tr('dapp.signing'));
    String? replyResult;
    String? replyError;
    try {
      // 2026-11-08：不再把助记词明文取到主 isolate 里派生。
      // 现在走签名器：解密与派生都在一次性 isolate 完成，私钥进原生。
      final signer = await widget.controller.signerForPassword(password);
      final address = signer.address;
      if (!mounted) return;

      // 组装完整交易：补 sender、补 gas 与对象版本，得到可上链的 TransactionData。
      final tx = parsed.transaction;
      if (parsed.sender == null || parsed.sender!.isEmpty) {
        tx.setSender(address);
      }
      final client = SuiGrpcClient(
        SuiGrpcClientOptions(
          baseUrl: switch (widget.controller.network) {
            'testnet' => 'fullnode.testnet.sui.io',
            'devnet' => 'fullnode.devnet.sui.io',
            _ => 'fullnode.mainnet.sui.io',
          },
          port: 443,
        ),
      );
      // build() 会补齐 gas（预算/价格/支付对象）与未解析的对象版本，
      // 产出最终上链的 TransactionData BCS。
      final bytes = await tx.build(BuildOptions(client: client.core));
      final signature = await signer.signTransaction(bytes);
      final bytesB64 = base64Encode(bytes);

      if (execute) {
        final result = await client.executeTransaction(bytes, [
          signature,
        ], include: const TransactionIncludeOptions(effects: true));
        if (!result.status.success) {
          // 链上执行失败（余额不足 / abort 等）必须如实报错，
          // 不能返回 digest 让 DApp 以为已成功。
          throw StateError(result.status.error?.toString() ?? txExecFailed);
        }
        // 官方契约：digest + signature + bytes(TransactionData bcs) + effects(bcs)。
        final effectsB64 = result.effects?.bcs != null
            ? base64Encode(result.effects!.bcs!)
            : '';
        replyResult = jsonEncode({
          'digest': result.digest,
          'signature': signature,
          'bytes': bytesB64,
          'effects': effectsB64,
        });
      } else {
        // 官方契约：bytes 必须是「已签名的完整交易数据」的 base64 bcs，
        // 而不是 DApp 传进来的原始字节。
        replyResult = jsonEncode({
          'bytes': bytesB64,
          'signature': signature,
        });
      }
    } catch (error) {
      replyError = error.toString().split('\n').first;
    } finally {
      _closeSigningOverlay();
      _reply(id, result: replyResult, error: replyError);
    }
  }

  /// 判断请求是否来自「与顶层地址栏不同源」的页面（通常是 iframe）。
  ///
  /// 同源 = 正常 dApp 自己发起的请求，不打扰用户；
  /// 不同源 = 页面里嵌了第三方内容，它也能调起签名弹窗 ——
  /// 必须把真实来源摆出来，否则用户只会看到那个可信的顶层域名。
  String? _embeddedOrigin(String? reported) {
    final origin = reported?.trim() ?? '';
    if (origin.isEmpty) return null;
    Uri? top;
    try {
      top = Uri.tryParse(_currentUrl);
    } catch (_) {
      top = null;
    }
    if (top == null || !top.hasScheme || top.host.isEmpty) return null;
    final topOrigin = '${top.scheme}://${top.host}${top.hasPort ? ':${top.port}' : ''}';
    return origin == topOrigin ? null : origin;
  }

  /// 地址比较：忽略大小写与 0x 前缀差异。
  bool _sameAddress(String a, String b) {
    if (a.isEmpty || b.isEmpty) return false;
    String norm(String v) {
      final lower = v.toLowerCase();
      return lower.startsWith('0x') ? lower.substring(2) : lower;
    }

    return norm(a) == norm(b);
  }

  Future<void> _handleMessage(String id, Map<String, dynamic> params,
      {String? embeddedOrigin}) async {
    final rejected = context.tr('dapp.rejected');
    final ok = await _approval(
      title: context.tr('dapp.signTitle'),
      body: context.tr('dapp.signMsgBody').replaceAll('{host}', currentHost),
      icon: Icons.message_outlined,
      embeddedOrigin: embeddedOrigin,
    );
    if (!ok || !mounted) {
      _reply(id, error: rejected);
      return;
    }
    final password = await SignAuth.ask(
      context,
      widget.controller,
      title: context.tr('dapp.needPassword'),
      subtitle: currentHost,
    );
    if (password == null || !mounted) {
      _reply(id, error: rejected);
      return;
    }
    _showSigningOverlay(context.tr('dapp.signing'));
    String? replyResult;
    String? replyError;
    try {
      final messageB64 = params['message'] as String? ?? '';
      final bytes = base64Decode(messageB64);
      final signer = await widget.controller.signerForPassword(password);
      final signature = await signer.signPersonalMessage(bytes);
      // 官方契约：bytes = 被签名的消息字节（base64），signature = base64 签名。
      replyResult = jsonEncode({
        'bytes': messageB64,
        'signature': signature,
      });
    } catch (error) {
      replyError = error.toString().split('\n').first;
    } finally {
      _closeSigningOverlay();
      _reply(id, result: replyResult, error: replyError);
    }
  }

  /// 签名遮罩：显示转圈提示。
  void _showSigningOverlay(String label) {
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => PopScope(
        canPop: false,
        child: Dialog(
          backgroundColor: Colors.transparent,
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: AppColors.card,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 18),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _closeSigningOverlay() {
    if (mounted) Navigator.of(context, rootNavigator: true).pop();
  }

  /// 把错误码翻译成人话：用户看到的是「为什么打不开」，而不是 ERR_xxx。
  String _humanizeError(String raw) {
    final code = raw.split('\n').first.trim();
    final lower = code.toLowerCase();
    final String reason;
    if (lower.contains('cleartext')) {
      reason = context.tr('dapp.errCleartext');
    } else if (lower.contains('name_not_resolved') ||
        lower.contains('name_resolution')) {
      reason = context.tr('dapp.errHostNotFound');
    } else if (lower.contains('timed_out') || lower.contains('timeout')) {
      reason = context.tr('dapp.errTimeout');
    } else if (lower.contains('internet_disconnected') ||
        lower.contains('network_changed')) {
      reason = context.tr('dapp.errNoNetwork');
    } else if (lower.contains('connection_refused') ||
        lower.contains('connection_closed') ||
        lower.contains('connection_reset')) {
      reason = context.tr('dapp.errRefused');
    } else if (lower.contains('ssl') || lower.contains('cert')) {
      reason = context.tr('dapp.errCert');
    } else if (code.startsWith('HTTP 4')) {
      reason = context.tr('dapp.errNotFound');
    } else if (code.startsWith('HTTP 5')) {
      reason = context.tr('dapp.errServer');
    } else {
      reason = context.tr('dapp.errLoadFailed');
    }
    return code.isEmpty
        ? reason
        : '$reason\n\n${context.trArgs('dapp.errWithCode', {'code': code})}';
  }

  Widget _addressBar(Tone tone) {
    final hasUrl = !_showHome && _urlController.text.isNotEmpty;
    final insecure =
        hasUrl && Uri.tryParse(_urlController.text)?.scheme == 'http';
    return Container(
      height: 46,
      // §五.2 左侧 🔒/🔍 图标内边距 12 → 18，不再贴边。
      padding: const EdgeInsets.only(left: 18, right: 4),
      // Material 作为水波纹载体，输入框的清除按钮才有按压反馈。
      child: Material(
        color: tone.surfaceAlt,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.pill),
          side: BorderSide(
            color: _urlFocus.hasFocus
                ? tone.accent.withValues(alpha: 0.55)
                : tone.line,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            Icon(
              hasUrl
                  ? (insecure ? Icons.lock_open_rounded : Icons.lock_rounded)
                  : Icons.search_rounded,
              size: 15,
              color: hasUrl
                  ? (insecure ? tone.warning : tone.success)
                  : tone.textFaint,
            ),
            const SizedBox(width: 7),
            Expanded(
              child: TextField(
                controller: _urlController,
                focusNode: _urlFocus,
                autocorrect: false,
                enableSuggestions: false,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                style: TextStyle(fontSize: 13.5, color: tone.text),
                onSubmitted: _onSubmitAddress,
                // §五.1 输完地址点输入框外任意 Flutter 区域立即收起键盘。
                // WebView 是原生视图会吞掉点击，那一层由 Stack 外的
                // Listener 兜底（见 build 里的 _dismissKeyboardOnPointerDown）。
                onTapOutside: (_) => _dismissKeyboard(),
                onChanged: (_) {
                  if (_inputError != null) setState(() => _inputError = null);
                },
                decoration: InputDecoration(
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                  hintText: context.tr('dapp.addressHint'),
                  hintStyle: TextStyle(
                    fontSize: 13.5,
                    color: tone.textFaint,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
            if (_urlFocus.hasFocus && _urlController.text.isNotEmpty)
              SizedBox(
                width: 44,
                height: 44,
                child: InkResponse(
                  onTap: () {
                    _urlController.clear();
                    setState(() {});
                  },
                  radius: 20,
                  child: Icon(
                    Icons.cancel_rounded,
                    size: 16,
                    color: tone.textFaint,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _topBar(Tone tone) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
      child: Row(
        children: [
          Expanded(child: _addressBar(tone)),
          const SizedBox(width: 6),
          SizedBox(
            width: 44,
            height: 44,
            child: IconButton(
              tooltip: _showHome
                  ? context.tr('common.refresh')
                  : (loading
                      ? context.tr('dapp.stopLoading')
                      : context.tr('common.refresh')),
              onPressed: _showHome ? null : (loading ? _stopLoading : _refresh),
              icon: Icon(
                loading ? Icons.close_rounded : Icons.refresh_rounded,
                size: 21,
                color: _showHome
                    ? tone.textFaint.withValues(alpha: 0.4)
                    : tone.textSoft,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _progressLine(Tone tone) {
    return SizedBox(
      height: 2,
      child: loading
          ? LinearProgressIndicator(
              value: progress <= 0 ? null : progress,
              minHeight: 2,
              backgroundColor: tone.line,
              color: tone.accent,
            )
          : const SizedBox.shrink(),
    );
  }

  Widget _inputErrorBar(Tone tone) {
    return Container(
      width: double.infinity,
      color: tone.danger.withValues(alpha: 0.08),
      padding: const EdgeInsets.fromLTRB(14, 3, 6, 3),
      child: Row(
        children: [
          Icon(Icons.error_outline_rounded, size: 14, color: tone.danger),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              _inputError!,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.4,
                color: tone.danger,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          SizedBox(
            width: 44,
            height: 44,
            child: InkResponse(
              onTap: () => setState(() => _inputError = null),
              radius: 22,
              child: Icon(Icons.close_rounded, size: 15, color: tone.danger),
            ),
          ),
        ],
      ),
    );
  }

  /// 非 https 提示：醒目但不刺眼（低透明度底 + 11px 文案）。
  Widget _insecureBar(Tone tone) {
    return Container(
      width: double.infinity,
      color: tone.warning.withValues(alpha: 0.10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
      child: Row(
        children: [
          Icon(Icons.lock_open_rounded, size: 13, color: tone.warning),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              context.tr('dapp.insecureWarning'),
              maxLines: 2,
              style: TextStyle(
                fontSize: 11,
                height: 1.35,
                color: tone.warning,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 明文连接被拦下时的提示（带节流：一个页面可能连续发起多次 http 请求）。
  DateTime? _lastInsecureNotice;

  void _notifyInsecure(String url) {
    final now = DateTime.now();
    final last = _lastInsecureNotice;
    if (last != null && now.difference(last) < const Duration(seconds: 3)) return;
    _lastInsecureNotice = now;
    if (!mounted) return;
    final host = Uri.tryParse(url)?.host ?? url;
    _toast(context.trArgs('dapp.insecureBlocked', {'host': host}));
  }

  Widget _buildError(Tone tone) {
    // 2026-11-08：这里原来有一个「用 http 重试」按钮（canDowngrade）。
    // 它是整个应用里唯一能让连接主动降级成明文的入口 —— 一次点击就把
    // 页面暴露给同一网络里的任何人，而钱包页面接下来要请求签名。
    // 已删除：https 打不开就如实报错，不给降级选项。
    return ColoredBox(
      color: tone.bg,
      child: Column(
        children: [
          Expanded(
            child: MessageView(
              icon: Icons.cloud_off_rounded,
              title: context.tr('dapp.pageUnavailable'),
              message: _humanizeError(loadError ?? ''),
              actionLabel: context.tr('common.retry'),
              onAction: _reload,
            ),
          ),
        ],
      ),
    );
  }

  /// 起始页：空白起始页 + dApp 目录，点一下直接把焦点交给顶部地址栏。
  Widget _buildHome(Tone tone) {
    final items = DappCatalog.items;
    return ColoredBox(
      color: tone.bg,
      child: ListView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(
          AppSpace.page,
          22,
          AppSpace.page,
          28,
        ),
        children: [
          Center(child: MizuLogo(size: 54)),
          const SizedBox(height: 14),
          Text(
            context.tr('dapp.homeTitle'),
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 19,
              fontWeight: FontWeight.w900,
              color: tone.text,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            context.tr('dapp.homeSubtitle'),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: tone.textFaint, height: 1.5),
          ),
          const SizedBox(height: 18),
          Material(
            color: tone.surfaceAlt,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            child: InkWell(
              borderRadius: BorderRadius.circular(AppRadius.pill),
              onTap: () {
                _urlController.clear();
                _urlFocus.requestFocus();
              },
              child: Container(
                height: 46,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                child: Row(
                  children: [
                    Icon(Icons.search_rounded, size: 17, color: tone.textFaint),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        context.tr('dapp.addressHint'),
                        style: TextStyle(fontSize: 13.5, color: tone.textFaint),
                      ),
                    ),
                    Icon(
                      Icons.arrow_forward_rounded,
                      size: 16,
                      color: tone.textFaint,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 22),
          Row(
            children: [
              Expanded(
                child: Text(
                  context.tr('dapp.popularDapps'),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: tone.textSoft,
                  ),
                ),
              ),
              Text(
                context.trArgs('dapp.verifiedCount', {'count': '${items.length}'}),
                style: TextStyle(fontSize: 10.5, color: tone.textFaint),
              ),
            ],
          ),
          const SizedBox(height: 10),
          GridView.builder(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              mainAxisExtent: 76,
            ),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final dapp = items[index];
              return GlassCard(
                radius: AppRadius.md,
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                onTap: () => _load(dapp.url),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(dapp.icon, style: const TextStyle(fontSize: 15)),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            dapp.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: tone.text,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      dapp.category,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, color: tone.textFaint),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 18),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.verified_outlined, size: 13, color: tone.accent),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  context.tr('dapp.verifiedOnlyNote'),
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.45,
                    color: tone.textFaint,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _toolButton({
    required Tone tone,
    required IconData icon,
    required String label,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    final color = enabled
        ? tone.textSoft
        : tone.textFaint.withValues(alpha: 0.35);
    return Expanded(
      child: InkResponse(
        onTap: enabled
            ? () {
                HapticFeedback.selectionClick();
                onTap();
              }
            : null,
        radius: 32,
        child: SizedBox(
          height: 58,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 22, color: color),
              const SizedBox(height: 2),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.2,
                  fontWeight: FontWeight.w600,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _toolbar(Tone tone) {
    return Material(
      color: tone.surface,
      child: Container(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: tone.line)),
        ),
        child: Row(
          children: [
            _toolButton(
              tone: tone,
              icon: Icons.arrow_back_rounded,
              label: context.tr('common.back'),
              enabled: !_showHome && _started && _canBack,
              onTap: () async {
                await webView.goBack();
                await _refreshNav();
              },
            ),
            _toolButton(
              tone: tone,
              icon: Icons.arrow_forward_rounded,
              label: context.tr('common.forward'),
              enabled: !_showHome && _started && _canForward,
              onTap: () async {
                await webView.goForward();
                await _refreshNav();
              },
            ),
            _toolButton(
              tone: tone,
              icon: Icons.home_outlined,
              label: context.tr('common.home'),
              enabled: !_showHome,
              onTap: _goHome,
            ),
            _toolButton(
              tone: tone,
              icon: _showHome
                  ? Icons.refresh_rounded
                  : (loading ? Icons.close_rounded : Icons.refresh_rounded),
              label: loading
                  ? context.tr('common.stop')
                  : context.tr('common.refresh'),
              enabled: !_showHome,
              onTap: loading ? _stopLoading : _refresh,
            ),
            _toolButton(
              tone: tone,
              icon: Icons.more_horiz_rounded,
              label: context.tr('common.more'),
              enabled: true,
              onTap: _showActions,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    // 键盘弹出时收起底部工具栏，把高度让给页面和地址栏。
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return PopScope(
      // 系统返回手势优先交给 WebView 历史；没有历史时才退出页面。
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        await _handleSystemBack();
      },
      child: Scaffold(
        backgroundColor: tone.bg,
        body: SafeArea(
          // 底部安全区由 bottomNavigationBar 自己处理，这里不再重复留白。
          bottom: false,
          child: Column(
            children: [
              _topBar(tone),
              _progressLine(tone),
              if (_inputError != null) _inputErrorBar(tone),
              if (_isInsecure && loadError == null) _insecureBar(tone),
              Expanded(
                // §五.1 WebView 是原生 PlatformView，会吞掉点击，导致
                // TextField.onTapOutside 收不到「点网页」这一下。用 Listener
                // 在命中测试阶段先收键盘；地址栏所在的 Flutter 区域则由
                // onTapOutside 处理，两层互不打架。
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (_) => _dismissKeyboard(),
                  child: Stack(
                    children: [
                      // 起始页时只隐藏不销毁：controller 与登录态都要保留。
                      Positioned.fill(
                        child: Offstage(
                          offstage: _showHome,
                          child: WebViewWidget(controller: webView),
                        ),
                      ),
                      if (_showHome) Positioned.fill(child: _buildHome(tone)),
                      if (!_showHome && loadError != null)
                        Positioned.fill(child: _buildError(tone)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        bottomNavigationBar: keyboardOpen
            ? null
            : SafeArea(top: false, child: _toolbar(tone)),
      ),
    );
  }
}

/// 「认证应用」目录区：搜索框 + 计数 + 懒加载列表。
///
/// 拆成独立 StatefulWidget 的原因见 [DappScreen.build] 里的注释：
/// 搜索框每按一个键都要 setState，如果这个 state 在页面级，整页重建。
class _DappCatalog extends StatefulWidget {
  const _DappCatalog({required this.search, required this.onOpen});

  final TextEditingController search;
  final ValueChanged<String> onOpen;

  @override
  State<_DappCatalog> createState() => _DappCatalogState();
}

class _DappCatalogState extends State<_DappCatalog> {
  String keyword = '';

  List<DappInfo> get _filtered {
    if (keyword.isEmpty) return DappCatalog.items;
    final k = keyword.toLowerCase();
    return DappCatalog.items
        .where(
          (d) =>
              d.name.toLowerCase().contains(k) ||
              d.category.contains(keyword) ||
              d.description.contains(keyword),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final filtered = _filtered;
    return SliverMainAxisGroup(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(AppSpace.page, 0, AppSpace.page, 0),
          sliver: SliverList.list(
            children: [
              // 搜索区整体晚一点出现（跟在上面的引导卡之后），但只播一次：
              // 打字时 Element 不变，不会每次按键都重新浮一遍。
              stagger(
                3,
                Column(
                  children: [
              TextField(
                controller: widget.search,
                autocorrect: false,
                keyboardType: TextInputType.url,
                onSubmitted: widget.onOpen,
                // §五.1 点搜索框外任意处立即收起键盘（首页目录区）。
                onTapOutside: (_) =>
                    FocusManager.instance.primaryFocus?.unfocus(),
                onChanged: (value) {
                  // 输入的是网址就不当关键词过滤；搜词时才过滤下面的目录。
                  final next = _isUrlLike(value) ? '' : value.trim();
                  if (next == keyword) return;
                  setState(() => keyword = next);
                },
                decoration: InputDecoration(
                  hintText: context.tr('dapp.searchHint'),
                  prefixIcon: const Icon(Icons.search_rounded, size: 19),
                  suffixIcon: IconButton(
                    onPressed: () => widget.onOpen(widget.search.text),
                    icon: const Icon(Icons.arrow_forward_rounded, size: 19),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Icon(Icons.verified_outlined, size: 13, color: tone.accent),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      context.tr('dapp.verifiedOnlyHint'),
                      style: TextStyle(fontSize: 11, color: tone.textFaint),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              SectionTitle('${context.tr('dapp.verified')} · ${filtered.length}'),
              const SizedBox(height: 10),
                  ],
                ),
              ),
            ],
          ),
        ),
        // 懒加载：只建视口内的卡片。旧的 `ListView(children: [for ...])`
        // 会把整目录一次性建出来（17 张卡 = 上千个 Element），首帧接近半秒。
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.page),
          sliver: SliverList.builder(
            itemCount: filtered.length,
            addAutomaticKeepAlives: false,
            itemBuilder: (context, index) {
              final dapp = filtered[index];
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Entrance(
                  // 只给首屏的几张做工，后面的直接出现：滚动时不重复播。
                  enabled: index < 7,
                  delay: staggerDelay(index),
                  offset: 10,
                  child: GlassCard(
                    radius: AppRadius.md,
                    padding: const EdgeInsets.fromLTRB(13, 12, 10, 12),
                    onTap: () => widget.onOpen(dapp.url),
                    child: Row(
                      children: [
                        Container(
                          width: 42,
                          height: 42,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: tone.surfaceAlt,
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                            border: Border.all(color: tone.line),
                          ),
                          child: Text(
                            dapp.icon,
                            style: const TextStyle(fontSize: 20),
                          ),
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
                                      dapp.name,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  Tag(dapp.category, color: tone.textSoft),
                                ],
                              ),
                              const SizedBox(height: 3),
                              Text(
                                dapp.description,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: tone.textFaint,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(
                          Icons.open_in_new_rounded,
                          size: 15,
                          color: tone.textFaint,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        if (filtered.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpace.page,
                vertical: 40,
              ),
              child: StateView(
                icon: Icons.search_off_rounded,
                message: context.tr('dapp.searchEmpty'),
              ),
            ),
          ),
      ],
    );
  }
}
