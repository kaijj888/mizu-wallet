import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/currency.dart';
import '../core/models.dart';
import '../core/token_meta_service.dart';
import '../l10n/app_localizations.dart';
import '../screens/address_screen.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import 'sheets.dart';

/// 复制到剪贴板并给统一反馈。所有页面的「复制」都走这里，文案与提示一致。
///
/// [sensitive] 用于助记词、私钥这类内容：复制后 60 秒自动清空，
/// 且只在剪贴板内容仍是这条时才清（不覆盖用户后来复制的东西）。
Future<void> copyToClipboard(BuildContext context, String value, {String? message, bool sensitive = false}) async {
  await Clipboard.setData(ClipboardData(text: value));
  if (sensitive) _scheduleClipboardWipe(value);
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger?.hideCurrentSnackBar();
  messenger?.showSnackBar(
    SnackBar(
      content: Text(
        sensitive
            ? context.tr('common.autoClear').replaceAll('{message}', message ?? context.tr('common.copied'))
            : (message ?? context.tr('common.copiedToClipboard')),
      ),
      duration: Duration(milliseconds: sensitive ? 2600 : 1200),
    ),
  );
}

void _scheduleClipboardWipe(String value) {
  Timer(const Duration(seconds: 60), () async {
    try {
      final current = await Clipboard.getData(Clipboard.kTextPlain);
      if (current?.text == value) {
        await Clipboard.setData(ClipboardData(text: ''));
      }
    } catch (_) {
      // 某些系统不允许读取剪贴板：忽略，不清空也可能覆盖别人的内容。
    }
  });
}

/// 品牌标识：应用图标、开屏、首页头部、解锁页全部使用同一张图，
/// 保证「桌面图标」与「应用内左上角标识」完全一致。
class MizuLogo extends StatelessWidget {
  const MizuLogo({super.key, this.size = 40, this.radius});
  final double size;
  final double? radius;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(radius ?? size * 0.28),
    child: Image.asset(
      'assets/brand/logo.png',
      width: size,
      height: size,
      filterQuality: FilterQuality.high,
      errorBuilder: (_, _, _) => Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(gradient: LinearGradient(colors: [AppColors.suiBlue, AppColors.suiBlueDeep])),
        child: Icon(Icons.water_drop_rounded, color: Colors.white, size: size * 0.5),
      ),
    ),
  );
}

/// 页面背景：深色为墨黑 + 极淡顶部光晕，浅色为近白灰。
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return LayoutBuilder(
      builder: (context, constraints) {
        // 高度无界（典型：被塞进 `SliverToBoxAdapter` / 无 shrinkWrap 的 ListView）
        // 时，下面那两个 `Positioned.fill` 会把这个 Stack 撑成无限高：
        //   · debug 直接 assert；
        //   · release 不 assert，但 `Positioned.fill > Center` 会把内容摆到
        //     「无限高的中心」，表现是文字跑到别的控件上方、被盖住 —— 极难排查。
        // 与其让它在 release 里静默错位，不如在这里明确退回「只画内容」，
        // 并在 debug 里把调用方点出来。
        if (!constraints.hasBoundedHeight) {
          assert(
            false,
            'AppBackground 需要有限高度，但它被放进了无界容器（SliverToBoxAdapter / '
            'Column / ListView）。内嵌页面请去掉这层背景，由外层页面提供。',
          );
          return Material(type: MaterialType.transparency, child: child);
        }
        return _full(context, tone);
      },
    );
  }

  Widget _full(BuildContext context, Tone tone) {
    // ⚠️ 必须提供 Material：这个组件是几乎所有页面的根容器，而像
    // 区块浏览器、交易记录这类页面是**独立路由被 push 出去**的，本身没有
    // Scaffold。Scaffold 内部自带 Material，缺失时 Flutter 会让
    // DefaultTextStyle 退化成「黄色双下划线」的告警样式 —— 用户看到的
    // 就是每个副标题、每个小字下面都有一条刺眼的黄线（浅色/深色主题都有）。
    // 在根容器统一兜底，IndexedStack 里的页面（有 Scaffold）也不会受影响。
    // transparency 只提供文本/Ink 层，不绘制底色，下面的渐变背景照常显示。
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          // 背景层单独包一层 RepaintBoundary。
          //
          // 渐变 + 光晕是静态的，但和内容在同一个合成层里时，列表每滚一帧
          // 都要把整屏渐变重新画一遍（1080p 上约 0.6ms，加上光晕的径向
          // 渐变更贵）。隔离之后滚动只重绘内容，背景直接复用上一帧的纹理。
          Positioned.fill(
            child: RepaintBoundary(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: tone.isDark
                              ? const [AppColors.inkTop, AppColors.ink, AppColors.ink]
                              : const [AppColors.lightBgTop, AppColors.lightBg, AppColors.lightBg],
                        ),
                      ),
                    ),
                  ),
                  if (tone.isDark)
                    Positioned(
                      top: -160,
                      right: -120,
                      child: IgnorePointer(
                        child: Container(
                          width: 380,
                          height: 380,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: RadialGradient(
                              colors: [AppColors.suiBlue.withValues(alpha: 0.08), Colors.transparent],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Positioned.fill(
            child: Center(
              // 宽屏（平板 / 折叠展开 / 横屏）上不让内容一路铺到 800dp+。
              // 铺满时卡片被拉成横条、一行文字长到眼睛要来回扫、进度条变成
              // 一根贯穿全屏的线 —— 那不是「适配大屏」，是把手机版拉长。
              // 这里限宽后居中，两侧只留背景渐变，视觉上仍是一栏，但不松散。
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: AppLayout.maxContentWidth,
                ),
                child: child,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 全局版式常量。
abstract final class AppLayout {
  /// 内容栏最大宽度。手机（≤412）不受影响，只有宽屏才会居中收窄。
  ///
  /// 720 是权衡：再窄会让 K 线的横轴过短（时间标签挤成一片），
  /// 再宽则单行文字超过舒适阅读宽度（约 40–60 汉字）。
  static const double maxContentWidth = 720;

  /// 是否处于「宽屏」——需要改变信息密度而不是单纯拉宽。
  static bool isWide(BuildContext context) =>
      MediaQuery.sizeOf(context).width > maxContentWidth;
}

/// 统一卡片：细边框 + 可选的内高光/柔和投影。
///
/// 层级规则（全 App 通用）：
/// - 页面背景 `tone.bg`
/// - 一级卡片 `tone.surface`（本组件默认）
/// - 卡片内的分组块 `tone.surfaceAlt` / `tone.surfaceHigh`
///
/// `elevated` 用于第一层内容（Hero 下方的重点卡、图表卡）：
/// 顶部带一丝从白到透明的渐变，加一层大半径低透明阴影，
/// 视觉上「浮起来」，而不是一块贴死的色块。
class GlassCard extends StatelessWidget {
  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppSpace.inset),
    this.radius = AppRadius.md,
    this.onTap,
    this.onLongPress,
    this.color,
    this.border = true,
    this.elevated = false,
  });
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final VoidCallback? onTap;

  /// 长按回调（可选），见 [Pressable.onLongPress]。
  final VoidCallback? onLongPress;
  final Color? color;
  final bool border;
  final bool elevated;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final base = color ?? tone.surface;
    final content = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: elevated ? null : base,
        gradient: elevated
            ? LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color.alphaBlend(Colors.white.withValues(alpha: tone.isDark ? 0.05 : 0.9), base),
                  base,
                ],
              )
            : null,
        borderRadius: BorderRadius.circular(radius),
        // 描边只负责「分层」，不再叠加第二层色差：
        // 深色主题用极淡的一层白，浅色主题用线色，两套主题的视觉重量一致。
        border: border ? Border.all(color: tone.border, width: 1) : null,
        boxShadow: elevated
            ? [
                BoxShadow(
                  color: Colors.black.withValues(alpha: tone.isDark ? 0.24 : 0.05),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ]
            : null,
      ),
      // 卡片内可能有 ListTile / InkWell：给它们一个透明的 Material 祖先，
      // 否则水波纹会画在被装饰盒遮住的层级上（Flutter 会直接抛断言）。
      child: Material(type: MaterialType.transparency, child: child),
    );
    return onTap == null && onLongPress == null
        ? content
        : Pressable(
            onTap: onTap,
            onLongPress: onLongPress,
            borderRadius: BorderRadius.circular(radius),
            child: content,
          );
  }
}

/// 金额滚动：数值变化时平滑过渡，而不是「刷一下换个数字」。
/// 只用在大号展示金额上，列表里的金额仍然直接渲染（避免刷新时整屏在跳）。
class AnimatedMoney extends StatelessWidget {
  const AnimatedMoney(this.usd, {super.key, this.size = 38, this.color, this.weight = FontWeight.w800});
  final double usd;
  final double size;
  final Color? color;
  final FontWeight weight;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
    tween: Tween(begin: usd, end: usd),
    duration: AppMotion.slow,
    curve: AppMotion.emphasized,
    builder: (context, value, _) => Text(
      Money.format(value),
      style: context.money(size, color: color, weight: weight),
      maxLines: 1,
      overflow: TextOverflow.fade,
      softWrap: false,
    ),
  );
}

class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.borderRadius,
    this.pressedScale = 0.96,
  });

  final Widget child;
  final VoidCallback? onTap;

  /// 长按回调（可选）。
  ///
  /// 长按比点击更适合「破坏性 / 不常用」的操作（隐藏代币），
  /// 因为它不会和「点一下进详情」抢手势。
  final VoidCallback? onLongPress;
  final BorderRadius? borderRadius;

  /// 按下时缩到多少。0.985 基本看不出来，0.96 才有「按下去」的实感。
  final double pressedScale;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool pressed = false;

  void _setPressed(bool value) {
    if (!mounted) return;
    setState(() => pressed = value);
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTapDown: (_) => _setPressed(true),
    onTapCancel: () => _setPressed(false),
    onTapUp: (_) => _setPressed(false),
    onTap: widget.onTap == null
        ? null
        : () {
            HapticFeedback.selectionClick();
            widget.onTap!();
          },
    // ⚠️ 长按会赢下手势竞技场，onTapCancel / onTapUp 都不会触发，
    //    所以 pressed 必须在这里手动复位，否则卡片会一直保持缩小态。
    onLongPress: widget.onLongPress == null
        ? null
        : () {
            HapticFeedback.mediumImpact();
            _setPressed(false);
            widget.onLongPress!();
          },
    // 按下 90ms 走完（手指还没抬就到位），松手用 340ms 的过冲曲线回弹。
    // 两个方向用不同时长和曲线，是「Q 弹」和「呆板」的分界线：
    // 对称的 240ms easeOut 读起来像机械开关。
    child: AnimatedScale(
      scale: pressed ? widget.pressedScale : 1,
      duration: pressed ? AppMotion.press : AppMotion.springing,
      curve: pressed ? Curves.easeOut : AppMotion.bouncy,
      child: widget.child,
    ),
  );
}

/// 区块标题：左标题（可带副标题）+ 右侧动作。
///
/// `action` 是「文字 + 箭头」的链接式动作；
/// `trailing` 是任意 widget（图标按钮、分段控件等），与 `action` 互斥。
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key, this.action, this.onAction, this.subtitle, this.trailing});
  final String title;
  final String? subtitle;
  final String? action;
  final VoidCallback? onAction;

  /// 右侧的任意控件（与 [action] 互斥）。
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    // SectionTitle 偶尔会被放进横向无界约束（Row / 横向滚动）里，
    // 那种场景既不能 Expanded 也不能 mainAxisSize.max，否则会抛 unbounded flex。
    // 有界时按 Expanded 撑满（动作靠右），无界时收缩到内容宽度。
    return LayoutBuilder(
      builder: (context, constraints) {
        final bounded = constraints.hasBoundedWidth;
        final label = _label(context);
        return Row(
          mainAxisSize: bounded ? MainAxisSize.max : MainAxisSize.min,
          children: [
            if (bounded) Expanded(child: label) else Flexible(fit: FlexFit.loose, child: label),
            if (trailing != null) ...[
              const SizedBox(width: AppSpace.tight),
              trailing!,
            ] else if (action != null)
              _action(context),
          ],
        );
      },
    );
  }

  Widget _label(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: AppType.sectionTitle.copyWith(color: context.tone.text)),
      if (subtitle != null) ...[
        const SizedBox(height: AppSpace.hair),
        Text(subtitle!, style: AppType.caption.copyWith(color: context.tone.textFaint)),
      ],
    ],
  );

  Widget _action(BuildContext context) => Pressable(
    onTap: onAction ?? () {},
    borderRadius: BorderRadius.circular(AppRadius.xs),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.hair, vertical: AppSpace.hair),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(action!, style: AppType.badge.copyWith(color: context.tone.accent)),
          Icon(Icons.chevron_right_rounded, size: AppControl.iconSm, color: context.tone.accent),
        ],
      ),
    ),
  );
}

class PageIntro extends StatelessWidget {
  const PageIntro({super.key, required this.title, this.subtitle, this.trailing});
  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.center,
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: AppType.display.copyWith(color: context.tone.text)),
            if (subtitle != null) ...[
              const SizedBox(height: 5),
              Text(subtitle!, style: AppType.body.copyWith(color: context.tone.textSoft)),
            ],
          ],
        ),
      ),
      ?trailing,
    ],
  );
}

class TokenAvatar extends StatelessWidget {
  const TokenAvatar({
    super.key,
    required this.symbol,
    this.iconUrl,
    this.coinType,
    this.size = 40,
    this.chainBadge = false,
  });
  final String symbol;
  final String? iconUrl;

  /// 代币类型。给了才能用链上 iconUrl + 开源图标库做多源回退。
  final String? coinType;
  final double size;
  final bool chainBadge;

  /// 品牌色表：覆盖注册表里全部已核验资产。
  ///
  /// 没有图标时统一用这里的颜色生成渐变 —— 旧版只认 7 个币，
  /// 其余全是同一个紫块，列表里根本分不清谁是谁（用户："很多获取不了"）。
  static const Map<String, Color> _palette = {
    'SUI': Color(0xFF4DA2FF),
    'USDC': Color(0xFF2775CA),
    'USDT': Color(0xFF26A17B),
    'WAL': Color(0xFF7FD7D7),
    'DEEP': Color(0xFF2D50E6),
    'CETUS': Color(0xFF6C5CE7),
    'NAVX': Color(0xFF3ECF8E),
    'AUSD': Color(0xFF00A67E),
    'USDSUI': Color(0xFF3B82F6),
    'SUIUSDE': Color(0xFF111827),
    'NS': Color(0xFF0EA5E9),
    'SEND': Color(0xFFFF7A45),
    'IKA': Color(0xFFEE2B5B),
    'TYPUS': Color(0xFF1F2937),
    'ALKIMI': Color(0xFFFFB020),
    'GY': Color(0xFFD4AF37),
    'ETH': Color(0xFF627EEA),
    'XBTC': Color(0xFFF7931A),
    'WBTC': Color(0xFFF7931A),
    'HBTC': Color(0xFFF7931A),
  };

  /// **真实 symbol**。
  ///
  /// 调用方经常只能从 coinType 推：`coinSymbol('0x…::coin::COIN')` 得到
  /// `COIN`，而它其实是 USDC.e / USDT.e。用这个占位符号去查内置图标必然落空，
  /// 只能去网上碰运气 —— 这是「logo 依旧获取不到」的一条真实原因。
  /// 只要注册表里登记过，就以注册表的展示名为准。
  String get _symbol {
    final type = coinType;
    if (type != null && type.isNotEmpty) {
      final registered = TokenRegistry.metaOf(type)?.symbol;
      if (registered != null && registered.isNotEmpty) return registered;
    }
    return symbol;
  }

  /// 未登记币的确定性配色：同一个 symbol 永远同一个颜色，不是随机紫。
  Color _colorFor(String symbol) {
    final upper = symbol.toUpperCase();
    // `USDC.e` 这类展示名复用主体币的品牌色。
    final key = _palette.containsKey(upper) ? upper : upper.split('.').first;
    final known = _palette[key];
    if (known != null) return known;
    final meta = coinType == null ? null : TokenRegistry.metaOf(coinType!);
    if (meta?.color != null) return Color(meta!.color!);
    var h = 0;
    for (final unit in upper.codeUnits) {
      h = (h * 31 + unit) & 0x7fffffff;
    }
    return HSLColor.fromAHSL(1, (h % 360).toDouble(), 0.62, 0.52).toColor();
  }

  @override
  Widget build(BuildContext context) {
    final avatar = _content();
    if (!chainBadge) return avatar;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          avatar,
          Positioned(
            right: -1,
            bottom: -1,
            child: Container(
              width: size * 0.36,
              height: size * 0.36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppColors.suiBlue,
                shape: BoxShape.circle,
                border: Border.all(color: context.tone.surface, width: 1.5),
              ),
              child: Text(
                'S',
                style: TextStyle(fontSize: size * 0.18, height: 1, color: Colors.white, fontWeight: FontWeight.w900),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 图标来源优先级：
  ///
  /// 1. **本地内置**（打包在 APK 里，永远可用、零网络）；
  /// 2. **链上 iconUrl**（注册表登记的 + 链上 metadata 的）；
  /// 3. **开源图标库**（jsdelivr 上的 cryptocurrency-icons，483 个币种）；
  /// 4. **symbol 字母兜底**（彩色圆 + 首字母，绝不留空白）。
  ///
  /// ⚠️ 之前只走「本地内置 → 注册表 iconUrl → 字母兜底」两级，
  /// 而注册表里的 `iconUrl` **全部指向 `assets.coingecko.com`**——
  /// 实测该域名在国内**不可达**，于是所有代币的 logo 全挂，
  /// 用户反馈「很多代币获取不了 logo」。加上第 3 级就解决了。
  List<String> _candidates() {
    final urls = <String>[];
    final type = coinType;
    if (type != null && type.isNotEmpty) {
      for (final url in TokenIconService.iconCandidates(type, _symbol)) {
        if (!urls.contains(url)) urls.add(url);
      }
    }
    final direct = iconUrl;
    if (direct != null && direct.startsWith('https://')) {
      // 外部直接传进来的 iconUrl 同样先试镜像：绝大多数是 GitHub raw，
      // 国内直连会超时（用户看到的"转圈半天最后空白"就是它）。
      final mirror = TokenIconService.mirrorUrl(direct);
      if (mirror != null && !urls.contains(mirror)) urls.add(mirror);
      if (!urls.contains(direct)) urls.add(direct);
    }
    return urls;
  }

  Widget _content() {
    final builtin = TokenIconService.builtinIcon(_symbol);
    if (builtin != null) {
      return ClipOval(
        child: Image.asset(
          builtin,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _networkOrFallback(),
        ),
      );
    }
    // 链上 metadata 里有相当一部分图标是内联 data URI（例如 IKA、TYPUS）。
    // 旧实现只认 http(s)，这些**本来能零网络显示**的图标被当成无效值丢掉了。
    final inline = _inlineIcon();
    if (inline != null) {
      return ClipOval(child: _inlineImage(inline));
    }
    return _networkOrFallback();
  }

  /// 挑选可内联渲染的 data URI（本地注册表不限域名，链上值限 image/*）。
  String? _inlineIcon() {
    final direct = iconUrl;
    if (direct != null && direct.startsWith('data:image/')) return direct;
    final type = coinType;
    if (type == null) return null;
    final meta = TokenRegistry.metaOf(type)?.iconUrl;
    if (meta != null && meta.startsWith('data:image/')) return meta;
    // 未登记的野币：链上 metadata 也可能直接返回内联图标。
    final chain = TokenIconService.cachedMeta(type)?.iconUrl;
    if (chain != null && chain.startsWith('data:image/')) return chain;
    return null;
  }

  Widget _inlineImage(String uri) {
    try {
      final comma = uri.indexOf(',');
      if (comma < 0) return _fallback();
      final header = uri.substring(0, comma);
      final payload = uri.substring(comma + 1);
      // base64 直接解码；非 base64 的 percent-encoding 在这里不常见，走兜底。
      if (!header.contains('base64')) return _fallback();
      final bytes = base64Decode(payload);
      return Image.memory(bytes, width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, _, _) => _fallback());
    } catch (_) {
      return _fallback();
    }
  }

  Widget _networkOrFallback() {
    final urls = _candidates();
    if (urls.isEmpty) return _fallback();
    return _MultiSourceImage(urls: urls, size: size, fallback: _fallback());
  }

  Widget _fallback() {
    final base = _colorFor(_symbol);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [base, Color.lerp(base, Colors.black, 0.3)!],
        ),
      ),
      child: Text(
        _symbol.isEmpty ? '?' : _symbol.characters.first,
        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: size * 0.4),
      ),
    );
  }
}

/// 多源图片：按顺序尝试多个 URL，第一个加载成功的胜出，全失败则显示兜底。
///
/// 用户反馈「很多代币获取不了 logo」—— 根因是图标源单一
/// （全部指向国内不可达的 CoinGecko CDN）。
/// 这里让每个图片位都能按候选列表依次降级，
/// 任何一个源可用就能出图。
class _MultiSourceImage extends StatefulWidget {
  const _MultiSourceImage({required this.urls, required this.size, required this.fallback});

  final List<String> urls;
  final double size;
  final Widget fallback;

  @override
  State<_MultiSourceImage> createState() => _MultiSourceImageState();
}

class _MultiSourceImageState extends State<_MultiSourceImage> {
  int _index = 0;

  /// 超时看门狗：`Image.network` 本身**没有超时**，遇到国内不可达的域名
  /// （DNS 黑洞 / TCP 挂起）会一直停在 loading 状态 —— 界面上就是一个
  /// 永远不出现的图标。5 秒没拿到就当作失败，换下一个源。
  Timer? _watchdog;
  int _armedIndex = -1;

  @override
  void initState() {
    super.initState();
    _armWatchdog();
  }

  @override
  void dispose() {
    _watchdog?.cancel();
    super.dispose();
  }

  void _armWatchdog() {
    _watchdog?.cancel();
    if (_index >= widget.urls.length) return;
    _armedIndex = _index;
    _watchdog = Timer(const Duration(seconds: 5), () {
      if (!mounted || _armedIndex != _index) return;
      _advance();
    });
  }

  /// 当前源判定失败：记入黑名单 + 换下一个。
  void _advance() {
    if (!mounted || _index >= widget.urls.length) return;
    TokenIconService.markIconFailed(widget.urls[_index]);
    if (_index + 1 >= widget.urls.length) return;
    setState(() => _index += 1);
    _armWatchdog();
  }

  @override
  void didUpdateWidget(covariant _MultiSourceImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 候选列表变了就从头再来（symbol 换了、链上 icon 到了）。
    if (!listEquals(oldWidget.urls, widget.urls)) {
      setState(() => _index = 0);
      _armWatchdog();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_index >= widget.urls.length) return widget.fallback;
    final url = widget.urls[_index];
    return ClipOval(
      child: Image.network(
        url,
        width: widget.size,
        height: widget.size,
        fit: BoxFit.cover,
        // 解码尺寸按显示尺寸 × DPR 收窄：列表里几十个图标全按原图解码
        // 会白白吃掉几十 MB 内存，滚动明显掉帧。
        cacheWidth: (widget.size * MediaQuery.devicePixelRatioOf(context)).round(),
        // 加载中先显示兜底，避免闪一个空框；加载完成立刻拆掉看门狗，
        // 否则 5 秒后会把已经成功的图切走。
        loadingBuilder: (context, child, progress) {
          if (progress == null) {
            _watchdog?.cancel();
            return child;
          }
          return widget.fallback;
        },
        errorBuilder: (_, _, _) {
          // 当前源失败 → 记黑名单（本次会话不再重试），并换下一个。
          WidgetsBinding.instance.addPostFrameCallback((_) => _advance());
          return widget.fallback;
        },
      ),
    );
  }
}

class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.label, this.success = true});
  final String label;
  final bool success;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    // 成功 / 失败走语义色（danger / success），不写死常量：
    // 浅色主题下这两个色要压暗一档才在白底上够清楚。
    final color = success ? tone.success : tone.danger;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.micro, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.chip),
      ),
      child: Text(label, style: AppType.badge.copyWith(color: color)),
    );
  }
}

/// 弹出代币安全评级详情。
///
/// 用户诉求：「个个代币的安全性，应该有很多 api 对代币的安全性的那些评估是吧」
///
/// 真实情况是 Sui 链上没有现成的第三方评级 API，所以评级是钱包本地推导的。
/// 这个弹窗**如实告诉用户这一点**（不能假装有外部评级服务），
/// 同时把推导依据摊开，让用户自己判断。
Future<void> showTokenRiskSheet(BuildContext context, String coinType) async {
  final tone = context.tone;
  final risk = TokenSecurity.of(coinType);
  final color = switch (risk.level) {
    TokenRiskLevel.low => tone.success,
    TokenRiskLevel.medium => tone.warning,
    TokenRiskLevel.high => tone.danger,
  };
  final icon = switch (risk.level) {
    TokenRiskLevel.low => Icons.verified_rounded,
    TokenRiskLevel.medium => Icons.error_outline_rounded,
    TokenRiskLevel.high => Icons.gpp_bad_outlined,
  };
  final meta = TokenRegistry.metaOf(coinType);

  await showLiquidSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 22, color: color),
                const SizedBox(width: 8),
                Text(
                  risk.label,
                  style: context.figure(17, weight: FontWeight.w800, color: color),
                ),
                const Spacer(),
                Text(risk.symbol, style: AppType.micro.copyWith(color: tone.textFaint)),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              risk.reason,
              style: context.figure(13, weight: FontWeight.w600, color: tone.text),
            ),
            const SizedBox(height: 12),
            Text(context.tr('token.risk.explain'), style: AppType.micro.copyWith(color: tone.textFaint, height: 1.5)),
            if (meta?.decimals != null) ...[
              const SizedBox(height: 10),
              DetailRow(label: context.tr('common.precision'), value: '${meta!.decimals}'),
            ],
            const SizedBox(height: 6),
            CopyableText(value: coinType, label: 'Coin Type'),
          ],
        ),
      ),
    ),
  );
}

/// 代币安全评级徽标。
///
/// 用户诉求：「个个代币的安全性，应该有很多 api 对代币的安全性的那些评估是吧」
///
/// 现实是：**Sui 链上没有现成的第三方评级 API**
/// （GoPlus 的 Sui 端点 404、Honeypot.is 认不了 Sui 的 chainID、GoPlus EVM 端点只吃 EVM 地址），
/// 所以评级由 `TokenSecurity` 在本地推导（官方认证 / 符号冒名 / 手动添加 / 元数据完整度）。
///
/// 这个徽标把评级结果可视化：
/// - 低风险 → 绿色对勾；
/// - 中风险 → 黄色感叹号；
/// - 高风险 → 红色警告。
///
/// [compact] 时只画图标（列表里用），否则画「图标 + 文字」。
class TokenRiskBadge extends StatelessWidget {
  const TokenRiskBadge({super.key, required this.coinType, this.compact = true, this.onTap});

  final String coinType;

  /// 只显示图标（列表行里用），false 时显示「图标 + 等级文字」。
  final bool compact;

  /// 点击时弹出评级详情。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final risk = TokenSecurity.of(coinType);
    final color = switch (risk.level) {
      TokenRiskLevel.low => tone.success,
      TokenRiskLevel.medium => tone.warning,
      TokenRiskLevel.high => tone.danger,
    };
    final icon = switch (risk.level) {
      TokenRiskLevel.low => Icons.verified_rounded,
      TokenRiskLevel.medium => Icons.error_outline_rounded,
      TokenRiskLevel.high => Icons.gpp_bad_outlined,
    };

    final badge = Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 0 : AppSpace.micro, vertical: compact ? 0 : 3),
      decoration: compact
          ? null
          : BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(AppRadius.chip)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: AppControl.iconSm, color: color),
          if (!compact) ...[const SizedBox(width: 3), Text(risk.label, style: AppType.badge.copyWith(color: color))],
        ],
      ),
    );

    if (onTap == null) return badge;
    return Pressable(onTap: onTap!, borderRadius: BorderRadius.circular(AppRadius.chip), child: badge);
  }
}

/// 小标签（分类、网络、来源）。
class Tag extends StatelessWidget {
  const Tag(this.label, {super.key, this.color, this.icon});
  final String label;
  final Color? color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final c = color ?? tone.textSoft;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.micro, vertical: 3),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(AppRadius.chip)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[Icon(icon, size: AppControl.iconXs, color: c), const SizedBox(width: 3)],
          Text(label, style: AppType.badge.copyWith(color: c)),
        ],
      ),
    );
  }
}

/// 三种状态（加载 / 空 / 错误）共用的视觉语言：
/// 一个圆形图标容器 + 一行说明文字 + 可选操作按钮。
///
/// 之前加载态是一个裸转圈、空态是一段灰字、错误态是一个云朵图标，
/// 三者放在一起完全不像是同一套设计。现在统一成同一套骨架：
/// 圆形容器（accent / danger / 中性）+ 文案 + 按钮。
class StateView extends StatelessWidget {
  const StateView({
    super.key,
    required this.icon,
    this.title,
    this.message,
    this.actionLabel,
    this.onAction,
    this.tone,
    this.busy = false,
  });

  /// 状态图标。
  final IconData icon;

  /// 状态标题（如「同步失败」）。
  final String? title;

  /// 补充说明。
  final String? message;

  /// 可选操作按钮文案。
  final String? actionLabel;

  /// 可选操作按钮回调。
  final VoidCallback? onAction;

  /// 图标与按钮的语义色：默认中性、失败用 danger、进行中用 accent。
  final Color? tone;

  /// 进行中：图标位置换成转圈。
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final t = context.tone;
    final color = tone ?? t.textFaint;
    final hasTitle = title != null;
    return Center(
      child: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 40),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.10), shape: BoxShape.circle),
                child: busy
                    ? SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.2, color: color))
                    : Icon(icon, color: color, size: 28),
              ),
              const SizedBox(height: AppSpace.gap),
              if (hasTitle) ...[
                Text(title!, style: AppType.cardTitle.copyWith(color: t.text)),
                const SizedBox(height: AppSpace.tight),
              ],
              if (message != null)
                Text(
                  message!,
                  textAlign: TextAlign.center,
                  style: AppType.body.copyWith(color: t.textSoft),
                ),
              if (actionLabel != null) ...[
                const SizedBox(height: AppSpace.section),
                FilledButton(
                  onPressed: onAction,
                  style: FilledButton.styleFrom(minimumSize: const Size(0, AppControl.button)),
                  child: Text(actionLabel!),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 骨架屏：加载中用**跳动的数据行**占位，而不是干巴巴一个转圈。
///
/// 用户反馈「转圈的下面可以弄成在跳动的数据吗？也就是你在获取拉取的数据？
/// 就一行，这让用户觉得不是卡了」。
///
/// 实现要点：
/// 1. **形状贴近真实内容**（标题条 + 多行数据行），
///    用户看到的是「正在被填满的详情页」，而不是一个孤零零的图标；
/// 2. **扫光动画**（shimmer）表达「正在取数」；
/// 3. 自带「正在获取数据中…」文字，明确告知在等什么。
class SkeletonList extends StatefulWidget {
  const SkeletonList({super.key, this.lines = 6, this.label, this.showHeader = true});

  /// 骨架数据行数量。
  final int lines;

  /// 底部提示文字。
  final String? label;

  /// 顶部是否画一条粗的「标题」占位。
  final bool showHeader;

  @override
  State<SkeletonList> createState() => _SkeletonListState();
}

class _SkeletonListState extends State<SkeletonList> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1250),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final base = tone.text.withValues(alpha: 0.09);
    final highlight = tone.text.withValues(alpha: 0.20);

    return ListView(
      padding: const EdgeInsets.fromLTRB(AppSpace.page, 8, AppSpace.page, 40),
      physics: const NeverScrollableScrollPhysics(),
      children: [
        if (widget.showHeader)
          // ListView 的子项拿到的是「视口宽 - 列表内边距」，是有界的，
          // 用 LayoutBuilder 把这个宽度取出来再按比例画条。
          LayoutBuilder(
            builder: (context, constraints) => _SkeletonBar(
              width: constraints.maxWidth * 0.52,
              height: 18,
              base: base,
              highlight: highlight,
              animation: _controller,
            ),
          ),
        const SizedBox(height: 22),
        // 一张「卡片」：标题 + 若干数据行。
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: tone.surface,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(color: tone.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < widget.lines; i++) ...[
                if (i > 0) const SizedBox(height: 14),
                // ⚠️ 这里必须先 LayoutBuilder 取宽，再进 Row。
                //
                // Row 会给**非 flex 子项**无限宽约束，
                // 直接在 Row 里放 LayoutBuilder 拿到的 maxWidth 是 Infinity，
                // 乘出 Infinity 宽度 → 「BoxConstraints forces an infinite width」
                // → 整个加载态布局崩掉（交易详情页首屏就是它）。
                LayoutBuilder(
                  builder: (context, constraints) {
                    final width = constraints.maxWidth;
                    return Row(
                      children: [
                        _SkeletonBar(
                          width: width * 0.28,
                          height: 12,
                          base: base,
                          highlight: highlight,
                          animation: _controller,
                        ),
                        const Spacer(),
                        _SkeletonBar(
                          width: width * (0.34 + ((i % 3) * 0.08)),
                          height: 12,
                          base: base,
                          highlight: highlight,
                          animation: _controller,
                        ),
                      ],
                    );
                  },
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) => _SkeletonBar(
            width: constraints.maxWidth * 0.78,
            height: 12,
            base: base,
            highlight: highlight,
            animation: _controller,
          ),
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) => _SkeletonBar(
            width: constraints.maxWidth * 0.62,
            height: 12,
            base: base,
            highlight: highlight,
            animation: _controller,
          ),
        ),
        const SizedBox(height: 26),
        Center(
          child: Text(widget.label ?? '正在获取数据中…', style: AppType.micro.copyWith(color: tone.textFaint)),
        ),
      ],
    );
  }
}

/// 单条骨架条：底色 + 扫光高亮。
class _SkeletonBar extends StatelessWidget {
  const _SkeletonBar({
    required this.width,
    required this.height,
    required this.base,
    required this.highlight,
    required this.animation,
  });

  /// 骨架条的**绝对宽度**（像素）。
  ///
  /// ⚠️ 这里必须是算好的具体数值，不能在 build 里乘 `constraints.maxWidth`：
  /// 一旦被放进 `Row`，Row 给非 flex 子项的 maxWidth 是 Infinity，
  /// 乘出来的宽度也是 Infinity，布局直接崩。
  final double width;
  final double height;
  final Color base;
  final Color highlight;
  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(height / 2),
        gradient: LinearGradient(colors: [base, highlight, base], stops: const [0.0, 0.5, 1.0]),
      ),
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(height / 2),
        gradient: LinearGradient(
          begin: Alignment(-1.6 + animation.value * 3.2, 0),
          end: Alignment(-0.6 + animation.value * 3.2, 0),
          colors: [
            Colors.white.withValues(alpha: 0.0),
            Colors.white.withValues(alpha: 0.16),
            Colors.white.withValues(alpha: 0.0),
          ],
        ),
      ),
    );
  }
}

class LoadingView extends StatelessWidget {
  const LoadingView({super.key, this.label});
  final String? label;

  @override
  Widget build(BuildContext context) => StateView(
    icon: Icons.hourglass_empty_rounded,
    message: label ?? context.tr('common.loadingEllipsis'),
    tone: context.tone.accent,
    busy: true,
  );
}

class MessageView extends StatelessWidget {
  const MessageView({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
    this.tone,
  });
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  /// 语义色：默认 accent（中性提示），失败态传 `context.tone.danger`。
  final Color? tone;

  @override
  Widget build(BuildContext context) =>
      StateView(icon: icon, title: title, message: message, actionLabel: actionLabel, onAction: onAction, tone: tone);
}

/// 键值行：左侧定宽标签 + 右侧自适应值，左右基线严格对齐。
class DetailRow extends StatelessWidget {
  const DetailRow({
    super.key,
    required this.label,
    required this.value,
    this.monospace = false,
    this.onTap,
    this.trailing,
    this.valueColor,
  });
  final String label;
  final String value;
  final bool monospace;
  final VoidCallback? onTap;
  final Widget? trailing;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final content = Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 92,
            child: Text(label, style: AppType.caption.copyWith(color: tone.textFaint)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SelectableText(
              value,
              textAlign: TextAlign.right,
              // 值统一用等宽数字：金额 / epoch / 数量在刷新时不左右跳。
              style: monospace
                  ? context.mono(12.5, weight: FontWeight.w600, color: valueColor ?? tone.text)
                  : context.figure(12.5, weight: FontWeight.w600, color: valueColor ?? tone.text),
            ),
          ),
          if (trailing != null) ...[const SizedBox(width: 6), trailing!],
        ],
      ),
    );
    return onTap == null ? content : InkWell(onTap: onTap, child: content);
  }
}

/// 可复制的等宽文本（地址 / 哈希）：右侧固定复制按钮。
class CopyableText extends StatelessWidget {
  const CopyableText({super.key, required this.value, this.label, this.display, this.mono = true, this.maxLines = 1});
  final String value;
  final String? label;
  final String? display;
  final bool mono;
  final int maxLines;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    // 用户截图里持有者地址整串溢出，有两个独立根因，这里一起防御：
    //
    // ① **无界**横向约束：组件被直接塞进 Row、调用方没给 Flexible/Expanded 时，
    //    Flutter 给无限宽度，内部 Expanded 按内容固有宽度撑开，ellipsis 失效。
    // ② **有界但过窄**：持有者行里前面有标签、后面有 Dev/合约徽标与占比，
    //    本组件只剩 ~97px，而固定的 label(92) + gap(10) + 复制按钮(32) = 134px，
    //    Expanded 分到 0 也照样溢出 45px。旧版只处理了 ①，② 依然中招。
    return LayoutBuilder(
      builder: (context, constraints) {
        final bounded = constraints.maxWidth.isFinite;
        final available = bounded ? constraints.maxWidth : 240.0;
        // label 宽度按可用宽度收缩，最窄时完全让位给地址文本。
        // 宽容器（>=271px）仍是原来的 92px，正常页面视觉零变化。
        final labelWidth = label == null ? 0.0 : (available * 0.34).clamp(0.0, 92.0);
        final row = Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (label != null && labelWidth >= 24) ...[
              SizedBox(
                width: labelWidth,
                child: Text(
                  label!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.caption.copyWith(color: tone.textFaint),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text(
                display ?? value,
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis,
                style: mono
                    ? context.mono(12.5, weight: FontWeight.w600, color: tone.text)
                    : context.figure(12.5, weight: FontWeight.w600, color: tone.text),
              ),
            ),
            CopyButton(value: value),
          ],
        );
        if (bounded) return row;
        return ConstrainedBox(constraints: const BoxConstraints(maxWidth: 240), child: row);
      },
    );
  }
}

class CopyButton extends StatelessWidget {
  const CopyButton({super.key, required this.value, this.tooltip});
  final String value;
  final String? tooltip;

  @override
  Widget build(BuildContext context) => IconButton(
    visualDensity: VisualDensity.compact,
    padding: EdgeInsets.zero,
    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
    tooltip: tooltip ?? context.tr('common.copy'),
    onPressed: () => copyToClipboard(context, value),
    icon: Icon(Icons.copy_rounded, size: AppControl.iconSm, color: context.tone.textFaint),
  );
}

/// 可点击地址：跳转地址详情页（资产 / NFT / 交易）。钱包内所有地址都应该是它。
class AddressLink extends StatelessWidget {
  const AddressLink({
    super.key,
    required this.address,
    required this.controller,
    this.head = 6,
    this.tail = 4,
    this.style,
    this.showIcon = false,
  });
  final String address;
  final WalletController controller;
  final int head;
  final int tail;
  final TextStyle? style;
  final bool showIcon;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final label = Text(
      shortAddress(address, head: head, tail: tail),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style ?? context.mono(12, weight: FontWeight.w600, color: tone.accent),
    );
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.micro),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => AddressScreen(controller: controller, address: address),
        ),
      ),
      child: showIcon
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // ⚠️ 窄屏（360dp）下地址 + 箭头会超出可用宽度，
                // 必须让地址本身可省略，否则整行溢出。
                Flexible(child: label),
                Icon(Icons.arrow_outward_rounded, size: AppControl.iconXs, color: tone.accent),
              ],
            )
          : label,
    );
  }
}

class StatTile extends StatelessWidget {
  const StatTile({super.key, required this.label, required this.value, this.icon, this.accent, this.hint, this.onTap});
  final String label;
  final String value;
  final IconData? icon;
  final Color? accent;
  final String? hint;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final color = accent ?? tone.accent;
    return GlassCard(
      radius: AppRadius.md,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 13),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            children: [
              if (icon != null) ...[Icon(icon, size: AppControl.iconXs, color: color), const SizedBox(width: 5)],
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.micro.copyWith(color: tone.textFaint),
                ),
              ),
            ],
          ),
          const SizedBox(height: 7),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: context.figure(17, weight: FontWeight.w800, color: tone.text),
            ),
          ),
          if (hint != null) ...[
            const SizedBox(height: 2),
            Text(
              hint!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppType.micro.copyWith(color: tone.textFaint),
            ),
          ],
        ],
      ),
    );
  }
}

/// 涨跌胶囊：涨红跌绿（国内习惯）。
class ChangePill extends StatelessWidget {
  const ChangePill({super.key, required this.change, this.compact = false});
  final double change;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final up = change >= 0;
    // 走 tone.up / tone.down 而不是常量：浅色主题下涨跌色要压暗一档，
    // 否则 #F04A5C 直接压在白底上会发虚。
    final color = up ? tone.up : tone.down;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: compact ? 6 : AppSpace.micro, vertical: compact ? 2 : 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppRadius.chip),
      ),
      child: Text(
        '${up ? '+' : ''}${change.toStringAsFixed(2)}%',
        style: context.figure(compact ? 10 : 11, weight: FontWeight.w800, color: color),
      ),
    );
  }
}

String objectTypeName(ChainObject object) {
  final type = object.type ?? 'Move Object';
  final parts = type.split('::');
  return parts.length > 1 ? '${parts[parts.length - 2]} · ${parts.last}' : type;
}
