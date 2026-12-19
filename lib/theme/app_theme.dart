import 'package:flutter/material.dart';

import 'page_transitions.dart';

/// Mizu design tokens — single source of truth.
///
/// 以前每个页面各自写死颜色，深色主题下突然冒出一块浅灰卡片、
/// 浅色主题下又出现深蓝渐变，观感自然「不匹配」。现在所有颜色都从这里取，
/// 并且分成「深色/浅色两套语义色」，组件不再直接写 Color(0xFF...)。
abstract final class AppColors {
  // Brand（品牌色在所有主题下保持一致，用于主行动点）
  static const suiBlue = Color(0xFF4DA2FF);
  static const suiBlueDeep = Color(0xFF1F6FEB);

  /// 辅助品牌色：水波青（仅用于图表/装饰，不用于文字）。
  static const aqua = Color(0xFF4FE3C1);

  // Surfaces — dark
  static const ink = Color(0xFF07090D);
  static const card = Color(0xFF12151B);
  static const cardLight = Color(0xFF191D25);
  static const line = Color(0xFF242A34);

  /// 深色主题下的「页面顶部渐变起始色」。
  ///
  /// 之前 AppBackground 用的是 `0xFF0A1018`，合约编辑器用 `0xFF0A0E15`，
  /// 解锁页用 `0xFF0B0D12` —— 三个页面各用各的深色，页面之间滑动时
  /// 背景色会「跳一下」。现在统一到 token，页面之间无缝衔接。
  static const inkTop = Color(0xFF0A1018);

  /// 深色主题下的代码 / 编辑器底色（比页面底色更深，突出代码块）。
  static const codeBg = Color(0xFF0A0E15);
  static const codePanel = Color(0xFF121922);

  /// 代码高亮用的三种语义色。
  static const codeKeyword = Color(0xFF62B4FF);
  static const codeComment = Color(0xFF7F93AB);
  static const codePlain = Color(0xFFB7C6DA);

  // Surfaces — light
  static const lightBg = Color(0xFFF7F8FA);
  static const lightCard = Color(0xFFFFFFFF);
  static const lightLine = Color(0xFFE8EBF0);

  /// 浅色主题下的页面顶部渐变起始色。
  static const lightBgTop = Color(0xFFFBFCFE);

  // Semantic（涨红跌绿：遵循国内行情习惯）
  static const up = Color(0xFFF04A5C);
  static const down = Color(0xFF16B981);
  static const danger = Color(0xFFF04A5C);
  static const warning = Color(0xFFF5A524);
  static const success = Color(0xFF16B981);
  static const violet = Color(0xFF8B7CFF);

  // 兼容旧引用
  static const mint = suiBlue;
  static const blue = suiBlue;
}

/// 语义色：跟随主题，组件里统一用 `context.tone`。
@immutable
/// 行情配色偏好（红涨绿跌 / 绿涨红跌）。
///
/// 用 [ThemeExtension] 承载，是因为它必须跟着 [ThemeData] 一起走：
/// `context.tone` 从 Theme 里取，切换后 MaterialApp 重建即全局生效，
/// 不需要每个页面单独监听。
@immutable
class MarketPalette extends ThemeExtension<MarketPalette> {
  const MarketPalette({this.redUp = true});

  /// true = 红涨绿跌（中国大陆习惯）；false = 绿涨红跌（欧美习惯）。
  final bool redUp;

  @override
  MarketPalette copyWith({bool? redUp}) => MarketPalette(redUp: redUp ?? this.redUp);

  @override
  MarketPalette lerp(covariant MarketPalette? other, double t) {
    if (other == null) return this;
    return t < 0.5 ? this : other;
  }
}

class Tone {
  const Tone({
    required this.bg,
    required this.surface,
    required this.surfaceAlt,
    required this.surfaceHigh,
    required this.line,
    required this.text,
    required this.textSoft,
    required this.textFaint,
    required this.accent,
    required this.onAccent,
    required this.isDark,
    this.redUp = true,
  });

  final Color bg;
  final Color surface;
  final Color surfaceAlt;

  /// 第三层表面：用于「卡片里的卡片」、输入框、分组底色。
  final Color surfaceHigh;
  final Color line;
  final Color text;
  final Color textSoft;
  final Color textFaint;
  final Color accent;
  final Color onAccent;

  /// 涨红跌绿（true）还是涨绿跌红（false）。
  ///
  /// 中国大陆用户习惯红涨绿跌，欧美用户习惯绿涨红跌 ——
  /// 做成可切换，避免同一份行情在两种人群眼里含义相反。
  final bool redUp;

  /// 按新的涨跌配色复制一份 Tone（其余视觉层级不变）。
  Tone withRedUp(bool value) => Tone(
    bg: bg,
    surface: surface,
    surfaceAlt: surfaceAlt,
    surfaceHigh: surfaceHigh,
    line: line,
    text: text,
    textSoft: textSoft,
    textFaint: textFaint,
    accent: accent,
    onAccent: onAccent,
    isDark: isDark,
    redUp: value,
  );
  final bool isDark;

  static const dark = Tone(
    bg: AppColors.ink,
    surface: AppColors.card,
    surfaceAlt: AppColors.cardLight,
    surfaceHigh: Color(0xFF20262F),
    line: AppColors.line,
    text: Color(0xFFF4F7FB),
    textSoft: Color(0xFF9BA6B8),
    textFaint: Color(0xFF6A7688),
    accent: AppColors.suiBlue,
    onAccent: Color(0xFF04121F),
    isDark: true,
  );

  static const light = Tone(
    bg: AppColors.lightBg,
    surface: AppColors.lightCard,
    surfaceAlt: Color(0xFFF1F3F7),
    surfaceHigh: Color(0xFFE9EDF3),
    line: AppColors.lightLine,
    text: Color(0xFF0B1220),
    textSoft: Color(0xFF5C6675),
    textFaint: Color(0xFF8A94A4),
    accent: AppColors.suiBlueDeep,
    onAccent: Colors.white,
    isDark: false,
  );

  /// 强调块（hero / 头部）专用：两套主题都使用深色玻璃，保证品牌一致。
  LinearGradient get heroGradient => isDark
      ? const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF12233B), Color(0xFF0B1524), Color(0xFF0F1B2E)],
        )
      : const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF1B3559), Color(0xFF122741), Color(0xFF17395E)],
        );

  /// 语义色：浅色主题下同一个红/黄在白底上会发虚，这里压暗一档保证对比度。
  ///
  /// danger / success 是**状态**色（错误 / 成功），**不跟随涨跌配色** ——
  /// 否则用户切成「绿涨红跌」后，错误提示会变成绿色、勾选会变成红色。
  Color get danger => isDark ? AppColors.danger : const Color(0xFFD92D3F);
  Color get warning => isDark ? AppColors.warning : const Color(0xFFB26A00);
  Color get success => isDark ? AppColors.down : const Color(0xFF0E8A63);

  /// 涨（红）/ 跌（绿）。
  ///
  /// 之前「涨」在不同页面分别用 `AppColors.up`、`tone.danger`，
  /// 「跌」分别用 `AppColors.down`、`tone.success` —— 浅色主题下同一个「涨」
  /// 会渲染成两种红（#F04A5C / #D92D3F）。现在统一成这两个 getter：
  /// 行情方向只有一套颜色，页面之间不再跳色。
  Color get up =>
      redUp ? (isDark ? AppColors.up : const Color(0xFFD92D3F)) : (isDark ? AppColors.down : const Color(0xFF0E8A63));
  Color get down =>
      redUp ? (isDark ? AppColors.down : const Color(0xFF0E8A63)) : (isDark ? AppColors.up : const Color(0xFFD92D3F));

  /// 1px 描边色。
  ///
  /// 深色主题下用极淡的一层白（而不是纯 line 色），浅色主题下用线色。
  /// 之前每个页面各写各的（`Colors.white.withValues(alpha: 0.065)` / `tone.line`），
  /// 同一个「描边」在深浅两套主题里粗细观感不一致。
  Color get border => isDark ? const Color(0x14FFFFFF) : line;

  /// 深色面板（Hero / 深色玻璃）上的文字层级。
  ///
  /// Hero 在浅色主题下也是深蓝玻璃，所以这些色值不随主题变化，
  /// 保证同一个 Hero 在深浅两套主题里读起来完全一致。
  Color get heroText => Colors.white;
  Color get heroTextSoft => Colors.white.withValues(alpha: 0.66);
  Color get heroTextFaint => Colors.white.withValues(alpha: 0.44);

  /// 深色面板上的涨跌色。
  ///
  /// [up] / [down] 在浅色主题下会被压暗以适配白底，但 Hero 永远是深蓝玻璃，
  /// 压暗后的红/绿在深底上会看不清 —— 所以 Hero 内的行情色用这两个常量版本。
  Color get heroUp => redUp ? AppColors.up : AppColors.down;
  Color get heroDown => redUp ? AppColors.down : AppColors.up;

  /// 深色面板上的状态色（成功 / 警告 / 失败）。
  ///
  /// 同理：[success] / [warning] / [danger] 会跟着主题压暗，
  /// 但 Hero 是深蓝玻璃，压暗后对比度不够，所以 Hero 内一律用常量版本。
  Color get heroSuccess => AppColors.success;
  Color get heroWarning => AppColors.warning;
  Color get heroDanger => AppColors.danger;

  /// 代码 / 日志正文色（编辑器、编译器输出）。
  Color get codeText => isDark ? AppColors.codePlain : const Color(0xFF1B2637);

  /// 代码 / 日志次要文字（注释、文件路径）。
  Color get codeMuted => isDark ? AppColors.codeComment : const Color(0xFF6B7A90);

  /// 浮层（SnackBar / 悬浮导航）的底色。
  ///
  /// 两套主题都用深色底：SnackBar 浮在页面之上，深底 + 白字在任何背景上都清晰，
  /// 浅色主题下用白底会「糊」在浅色页面里。
  Color get snackSurface => isDark ? const Color(0xFF1E2530) : const Color(0xFF10161F);

  /// 页面顶部渐变色（深浅主题各一套，页面之间滑动不再「跳色」）。
  Color get bgTop => isDark ? AppColors.inkTop : AppColors.lightBgTop;

  /// 代码 / 编辑器面板底色。
  Color get codeSurface => isDark ? AppColors.codeBg : const Color(0xFFF3F5F9);

  /// 主行动按钮上的文字色。
  ///
  /// 深色主题的强调色是亮蓝（#4DA2FF），上面必须压深墨色才够对比；
  /// 浅色主题的强调色是深蓝，白字就够。
  Color get onPrimary => isDark ? const Color(0xFF06121E) : Colors.white;

  /// 品牌色的「深底压暗版」，用于深色背景上的次级品牌元素。
  Color get accentDim => isDark ? AppColors.suiBlueDeep : const Color(0xFF3A86E8);

  /// 品牌色在浅色背景上的可读版本。
  Color get accentOnLight => isDark ? AppColors.suiBlue : AppColors.suiBlueDeep;
}

extension ThemeContext on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  TextTheme get text => Theme.of(this).textTheme;
  bool get isDark => Theme.of(this).brightness == Brightness.dark;

  /// 涨跌配色从 [MarketPalette] 扩展里读，切换设置时整棵树会跟着重建。
  Tone get tone {
    final palette = Theme.of(this).extension<MarketPalette>();
    final redUp = palette?.redUp ?? true;
    final base = isDark ? Tone.dark : Tone.light;
    return redUp == base.redUp ? base : base.withRedUp(redUp);
  }

  /// 统一的金额样式：大号、紧字距、等宽数字（避免 0/1 宽度不同导致跳动）。
  TextStyle money(double size, {FontWeight weight = FontWeight.w800, Color? color}) => TextStyle(
    fontSize: size,
    fontWeight: weight,
    letterSpacing: -0.8,
    height: 1.1,
    color: color,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  /// 非金额数字的统一样式：延迟、epoch、计数、百分比都用它。
  ///
  /// 同样使用等宽数字，否则「999 ms」变成「1000 ms」时整行会左右跳。
  TextStyle figure(double size, {FontWeight weight = FontWeight.w700, Color? color, double? height}) => TextStyle(
    fontSize: size,
    fontWeight: weight,
    letterSpacing: 0,
    height: height ?? 1.35,
    color: color,
    fontFeatures: const [FontFeature.tabularFigures()],
  );

  /// 哈希 / 地址 / 路径等「机器标识」的统一样式：等宽 + 等宽数字。
  TextStyle mono(double size, {FontWeight weight = FontWeight.w600, Color? color, double? height}) => TextStyle(
    fontSize: size,
    fontWeight: weight,
    height: height ?? 1.45,
    color: color,
    fontFamily: 'monospace',
    fontFeatures: const [FontFeature.tabularFigures()],
  );
}

abstract final class AppRadius {
  static const xs = 8.0;
  static const sm = 12.0;
  static const md = 16.0;
  static const lg = 20.0;
  static const xl = 26.0;
  static const pill = 999.0;

  /// 小标签 / 胶囊（Tag、StatusPill、涨跌胶囊）的圆角。
  ///
  /// 之前这些控件的圆角散落成 4 / 5 / 6 / 7 四种，同一类元素并排时
  /// 能看出「一个胖一个瘦」。现在统一成一个刻度。
  static const chip = 6.0;

  /// 极小圆角：进度条、图表色块、分隔条。
  static const micro = 4.0;
}

/// 控件尺寸刻度。
///
/// 之前输入框、按钮的高度在各个页面各写各的（42 / 44 / 46 / 48 / 50 / 52 / 54 / 56），
/// 同一个 App 里点下去的手感不一样。这里给出唯一的取尺寸入口。
abstract final class AppControl {
  /// 主按钮 / 整宽行动按钮高度。
  static const button = 52.0;

  /// 次级按钮（并排小按钮）高度。
  static const buttonSm = 44.0;

  /// 输入框高度（与主按钮对齐，表单看起来是一条线）。
  static const input = 52.0;

  /// 紧凑输入框（滑点、优先费这类小数字框）高度。
  static const inputSm = 44.0;

  /// 最小可点区域，保证设置项能被拇指稳稳点到。
  static const tapTarget = 44.0;

  // 图标尺寸档位：只用这几档，避免 13 / 15 / 16 / 17 / 18 / 19 / 20 混用。
  static const iconXs = 14.0;
  static const iconSm = 16.0;
  static const iconMd = 18.0;
  static const iconLg = 20.0;
  static const iconXl = 22.0;
  static const iconXxl = 24.0;
}

/// 字号 / 字重刻度。
///
/// 标题层级之前完全靠每个页面手写 `TextStyle(fontSize: 16, fontWeight: w800)`，
/// 同是「区块标题」在首页是 16、节点页是 15、合约页是 16.5。
/// 现在把层级固定在这里，配色由 `context.tone.*` 补。
abstract final class AppType {
  /// 页面主标题（PageIntro）。
  static const display = TextStyle(fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: -0.8, height: 1.2);

  /// 区块标题（SectionTitle）。
  static const sectionTitle = TextStyle(fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: -0.2);

  /// 区块副标题 / 卡片说明文字。
  static const caption = TextStyle(fontSize: 12, height: 1.45, fontWeight: FontWeight.w500);

  /// 卡片标题。
  static const cardTitle = TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, letterSpacing: -0.2);

  /// 卡片正文。
  static const body = TextStyle(fontSize: 12.5, height: 1.5, fontWeight: FontWeight.w500);

  /// 极小文字（标签、脚注）。
  static const micro = TextStyle(fontSize: 11, height: 1.4, fontWeight: FontWeight.w600);

  /// 极小标签文字（Tag / StatusPill / 徽章）。
  static const badge = TextStyle(fontSize: 10.5, height: 1.2, fontWeight: FontWeight.w800);
}

abstract final class AppMotion {
  /// 按下反馈。必须比 [normal] 短很多，否则「手指已经抬起、方块还在缩」。
  static const press = Duration(milliseconds: 90);

  /// 微交互（切换、颜色渐变）
  static const fast = Duration(milliseconds: 140);

  /// 标准过渡（展开、淡入）
  static const normal = Duration(milliseconds: 240);

  /// 回弹过渡（松手、滑块、图标弹一下）。
  ///
  /// 弹簧曲线的 overshoot 必须配足够长的时长才看得见：240ms 内冲过头再回来，
  /// 大脑只会读成「抖动」；340ms 以上才会读成「弹」。
  static const springing = Duration(milliseconds: 340);

  /// 页面级 / 大块内容入场
  static const slow = Duration(milliseconds: 420);

  static const standard = Curves.easeOutCubic;
  static const emphasized = Cubic(0.2, 0, 0, 1);

  /// 有回弹的曲线（overshoot 约 4%）。
  static const spring = Cubic(0.22, 1.28, 0.36, 1);

  /// 强回弹（overshoot 约 10%），用于短距离、小面积的动作。
  static const bouncy = Cubic(0.16, 1.6, 0.3, 1);

  /// 收束：只冲 1.5%，列表多行一起动时用这个，避免整屏乱晃。
  static const settle = Cubic(0.2, 1.06, 0.3, 1);
}

/// 间距刻度。
///
/// 只有 4 档（8 / 12 / 20 / 24）时，页面里剩下的间距只能硬写 4 / 6 / 10 / 14 / 16 / 18，
/// 于是同一屏里出现 14 和 16 这种「差 2px」的间距，肉眼看不出、但整体节奏就是散的。
/// 现在补成一条 4px 递增的刻度。
abstract final class AppSpace {
  /// 卡片之间的间距。
  static const gap = 12.0;

  /// 元素内部的紧密间距。
  static const tight = 8.0;

  /// 页面左右留白。
  static const page = 20.0;

  /// 页面级区块之间的间距。
  static const section = 24.0;

  /// 极小间距（图标与文字之间）。
  static const hair = 4.0;

  /// 小间距（徽章内边距、小标签之间）。
  static const micro = 6.0;

  /// 卡片内边距。
  static const inset = 16.0;

  /// 卡片内的紧凑内边距（列表行）。
  static const insetTight = 13.0;

  /// 大卡片内边距。
  static const insetLoose = 18.0;
}

abstract final class AppTheme {
  static ThemeData dark({bool redUp = true}) => _theme(Brightness.dark, redUp: redUp);
  static ThemeData light({bool redUp = true}) => _theme(Brightness.light, redUp: redUp);

  static TextTheme _textTheme(ColorScheme scheme) {
    return TextTheme(
      displaySmall: TextStyle(
        fontSize: 34,
        fontWeight: FontWeight.w900,
        letterSpacing: -1.2,
        color: scheme.onSurface,
        height: 1.15,
      ),
      headlineMedium: TextStyle(
        fontSize: 26,
        fontWeight: FontWeight.w900,
        letterSpacing: -0.8,
        color: scheme.onSurface,
        height: 1.2,
      ),
      headlineSmall: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.5,
        color: scheme.onSurface,
        height: 1.25,
      ),
      titleLarge: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, letterSpacing: -0.2, color: scheme.onSurface),
      titleMedium: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: scheme.onSurface),
      titleSmall: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: scheme.onSurface),
      bodyLarge: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, height: 1.45, color: scheme.onSurface),
      bodyMedium: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, height: 1.45, color: scheme.onSurface),
      bodySmall: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, height: 1.4, color: scheme.onSurfaceVariant),
      labelLarge: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: scheme.onSurface),
      labelMedium: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: scheme.onSurfaceVariant),
      labelSmall: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: scheme.onSurfaceVariant),
    );
  }

  static ThemeData _theme(Brightness brightness, {bool redUp = true}) {
    final dark = brightness == Brightness.dark;
    final base = dark ? Tone.dark : Tone.light;
    final tone = redUp == base.redUp ? base : base.withRedUp(redUp);
    final scheme = ColorScheme(
      brightness: brightness,
      primary: tone.accent,
      onPrimary: tone.onAccent,
      secondary: AppColors.aqua,
      onSecondary: const Color(0xFF04231C),
      error: AppColors.danger,
      onError: Colors.white,
      surface: tone.bg,
      onSurface: tone.text,
      surfaceContainerHighest: tone.surfaceAlt,
      onSurfaceVariant: tone.textSoft,
      outline: tone.line,
      outlineVariant: tone.line,
    );
    final textTheme = _textTheme(scheme);
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      extensions: <ThemeExtension<dynamic>>[MarketPalette(redUp: redUp)],
      scaffoldBackgroundColor: tone.bg,
      canvasColor: tone.bg,
      // InkSparkle 走 GPU fragment shader，部分 Mali / Adreno 机型上首次点击
      // 会现编 shader，表现为「点一下卡一下」。InkRipple 是纯 CPU 光栅，
      // 观感差别很小，但点击链路稳定。
      splashFactory: InkRipple.splashFactory,
      // MizuSubscript 必须排在第一位：它是 3.6KB 的子集字体，只含
      // 数字 / 下标数字 `₀–₉`。中文字体（Noto Sans SC / CJK）全系没有
      // U+2080–2089 字形，没有这一层，任何 `0.0₅8086` 都会渲染成方块。
      // 它不参与中文排版：主字体有字形时根本不会走到 fallback。
      fontFamilyFallback: const [
        'MizuSubscript',
        'PingFang SC',
        'Noto Sans CJK SC',
        'Noto Sans SC',
        'Heiti SC',
      ],
      textTheme: textTheme,
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: textTheme.titleLarge,
        iconTheme: IconThemeData(color: scheme.onSurface, size: 22),
      ),
      cardTheme: CardThemeData(
        color: tone.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
      ),
      iconTheme: IconThemeData(color: tone.textSoft, size: AppControl.iconXl),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: tone.surfaceAlt,
        hintStyle: TextStyle(color: tone.textFaint, fontSize: 14, fontWeight: FontWeight.w500),
        // 统一的输入框高度：52 与主按钮一致，表单读起来是一条横线。
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(AppRadius.md), borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: tone.border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
          borderSide: BorderSide(color: tone.accent, width: 1.4),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: tone.accent,
          foregroundColor: tone.onAccent,
          minimumSize: const Size(64, AppControl.button),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
          disabledBackgroundColor: tone.surfaceAlt,
          disabledForegroundColor: tone.textFaint,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.onSurface,
          minimumSize: const Size(64, AppControl.button),
          side: BorderSide(color: tone.border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.md)),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: tone.accent,
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          side: WidgetStatePropertyAll(BorderSide(color: tone.line)),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) =>
                states.contains(WidgetState.selected) ? tone.accent.withValues(alpha: 0.14) : Colors.transparent,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected) ? tone.accent : tone.textSoft,
          ),
          textStyle: const WidgetStatePropertyAll(TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
          shape: WidgetStatePropertyAll(RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sm))),
          padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10, vertical: 10)),
        ),
      ),
      dividerTheme: DividerThemeData(color: tone.line, thickness: 1, space: 1),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: tone.surface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.xl))),
        showDragHandle: true,
        dragHandleColor: tone.line,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: tone.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.lg)),
        titleTextStyle: textTheme.titleLarge,
        contentTextStyle: textTheme.bodyMedium,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: tone.snackSurface,
        contentTextStyle: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadius.sm)),
      ),
      // 五个平台都用同一套：水平推入 + 旧页视差后退，**纯位移**。
      //
      // 刻意不用默认的 `ZoomPageTransitionsBuilder`（Android）：它是整页
      // 缩放 + 淡入，缩放让 raster cache 每帧失效、淡入每帧 saveLayer，
      // 中低端机上必掉帧。也不用 `CupertinoPageTransitionsBuilder`：
      // 那个带边缘阴影和手势返回，阴影每帧 blur，成本更高。
      //
      // 这里只有 `FractionalTranslation` —— 改 paint offset，不重绘、
      // 不合成，是移动端最便宜的转场形态。
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: MizuPageTransitionsBuilder(),
          TargetPlatform.iOS: MizuPageTransitionsBuilder(),
          TargetPlatform.macOS: MizuPageTransitionsBuilder(),
          TargetPlatform.windows: MizuPageTransitionsBuilder(),
          TargetPlatform.linux: MizuPageTransitionsBuilder(),
        },
      ),
    );
  }
}
