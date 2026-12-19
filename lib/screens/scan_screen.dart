import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/models.dart';
import '../core/suins.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';

/// 扫码结果的分类。
///
/// 扫出来的东西不止一种：地址要送去转账，网址要送进 DApp 浏览器，
/// 其它（合约地址、base64 交易、纯文本）只能复制。
sealed class ScanResult {
  const ScanResult();
}

/// 扫到一个 Sui 地址。
class ScanAddress extends ScanResult {
  const ScanAddress(this.address);
  final String address;
}

/// 扫到一个 http(s) 网址。
class ScanUrl extends ScanResult {
  const ScanUrl(this.url);
  final String url;
}

/// 扫到其它内容。
class ScanOther extends ScanResult {
  const ScanOther(this.text);
  final String text;
}

/// 分类器：把二维码原始文本归类。
///
/// 单独抽出来是为了能写纯单元测试（不需要真相机）。
ScanResult classifyScan(String raw) {
  final text = raw.trim();
  if (isSuiAddress(text)) return ScanAddress(text);
  final lower = text.toLowerCase();
  // SuiNS 域名：`alice.sui` / `@alice`，交给转账页解析成地址。
  final named = SuiNs.normalize(text);
  if (named != null) return ScanAddress(named);
  // 支付链接 `sui:0x…?amount=1.5`（也见过 `sui://`），取其中的收款目标。
  if (lower.startsWith('sui:')) {
    var body = text.substring(4);
    final query = body.indexOf('?');
    if (query >= 0) body = body.substring(0, query);
    if (body.startsWith('//')) body = body.substring(2);
    body = body.trim();
    if (isSuiAddress(body)) return ScanAddress(body);
    final target = SuiNs.normalize(body);
    if (target != null) return ScanAddress(target);
  }
  if (lower.startsWith('http://') || lower.startsWith('https://')) return ScanUrl(text);
  // 0x 开头的短地址（可能是被截断展示的）也当作地址候选，交给上层再判断。
  if (lower.startsWith('0x') && lower.length >= 32) return ScanAddress(text);
  return ScanOther(text);
}

/// 扫码页：实时相机取景，识别到内容后按类型分发。
///
/// 之所以自己写而不是用现成封装，是因为本 App 需要**识别即跳转**：
/// 扫到地址立刻进转账页，扫到网址立刻进 DApp 浏览器，
/// 少一次「复制 → 粘贴」的手工操作。
class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  /// 返回识别结果；用户按返回键取消则返回 null。
  static Future<ScanResult?> scan(BuildContext context) {
    return Navigator.of(context).push<ScanResult>(
      MaterialPageRoute(builder: (_) => const ScanScreen()),
    );
  }

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> with SingleTickerProviderStateMixin {
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.normal,
    formats: const [BarcodeFormat.qrCode],
  );

  late final AnimationController _line = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  )..repeat(reverse: true);

  bool _handled = false;
  String? _manual;

  @override
  void dispose() {
    _line.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _onDetect(BarcodeCapture capture) async {
    if (_handled) return;
    final raw = capture.barcodes.isEmpty ? null : capture.barcodes.first.rawValue;
    if (raw == null || raw.trim().isEmpty) return;
    _handled = true;
    final result = classifyScan(raw);
    if (mounted) Navigator.of(context).pop(result);
  }

  void _toggleTorch() {
    _controller.toggleTorch();
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(controller: _controller, onDetect: _onDetect, errorBuilder: (context, error) {
            return _ErrorPane(
              message: _t(context, 'scan.cameraError', '无法打开相机', 'Camera unavailable'),
              detail: error.errorDetails?.message,
            );
          }),
          // 取景遮罩：四周压暗，中间留一个方框。
          const _FrameMask(),
          Center(
            child: Container(
              width: 232,
              height: 232,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white.withValues(alpha: 0.92), width: 3),
              ),
              child: Stack(
                children: [
                  // 扫描线：上下往返。
                  AnimatedBuilder(
                    animation: _line,
                    builder: (context, _) => Positioned(
                      top: 8 + _line.value * 200,
                      left: 10,
                      right: 10,
                      child: Container(
                        height: 2,
                        decoration: BoxDecoration(
                          color: const Color(0xFF4DA2FF),
                          borderRadius: BorderRadius.circular(2),
                          boxShadow: [
                            BoxShadow(color: const Color(0xFF4DA2FF).withValues(alpha: 0.75), blurRadius: 8),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // 顶部操作条
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              child: Row(
                children: [
                  _CircleButton(
                    icon: Icons.close_rounded,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  const Spacer(),
                  _CircleButton(icon: Icons.flashlight_on_rounded, onTap: _toggleTorch),
                ],
              ),
            ),
          ),
          // 底部提示
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 26),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text(
                    _t(context, 'scan.hint', '把二维码放进框里', 'Put the QR code inside the frame'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _t(context, 'scan.hintSub', '识别地址可直接转账，识别网址可直接打开', 'Addresses go straight to send, links open in the browser'),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.62), fontSize: 11.5, height: 1.5),
                  ),
                ],
              ),
            ),
          ),
          if (_manual != null)
            Positioned(
              left: 16,
              right: 16,
              bottom: 90,
              child: Material(
                color: tone.surface,
                borderRadius: BorderRadius.circular(AppRadius.sm),
                child: ListTile(
                  dense: true,
                  title: Text(_manual!, maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: IconButton(
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: _manual!));
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text(_t(context, 'scan.copied', '已复制', 'Copied'))),
                      );
                    },
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 相机打不开时的兜底面板。
class _ErrorPane extends StatelessWidget {
  const _ErrorPane({this.message, this.detail});
  final String? message;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF0B0F16),
      padding: const EdgeInsets.all(28),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.no_photography_outlined, color: Colors.white54, size: 42),
            const SizedBox(height: 14),
            Text(
              message ?? 'Camera unavailable',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600),
            ),
            if (detail != null && detail!.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                detail!,
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white.withValues(alpha: 0.5), fontSize: 11, height: 1.4),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 圆形图标按钮（相机页在深色底上，不能用浅色主题的按钮样式）。
class _CircleButton extends StatelessWidget {
  const _CircleButton({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.42),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Icon(icon, color: Colors.white, size: 21),
        ),
      ),
    );
  }
}

/// 取景框外的压暗遮罩（四块矩形拼出来，中间是透明的）。
class _FrameMask extends StatelessWidget {
  const _FrameMask();

  @override
  Widget build(BuildContext context) {
    const box = 232.0;
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final h = constraints.maxHeight;
        final left = (w - box) / 2;
        final top = (h - box) / 2;
        final shade = Colors.black.withValues(alpha: 0.55);
        return Stack(
          children: [
            Positioned(left: 0, right: 0, top: 0, height: top.clamp(0, h), child: ColoredBox(color: shade)),
            Positioned(left: 0, right: 0, top: top + box, bottom: 0, child: ColoredBox(color: shade)),
            Positioned(left: 0, width: left.clamp(0, w), top: top, height: box, child: ColoredBox(color: shade)),
            Positioned(left: left + box, right: 0, top: top, height: box, child: ColoredBox(color: shade)),
          ],
        );
      },
    );
  }
}

/// 兜底翻译：key 还没进 `_values` 时用内置文案，避免界面裸露 key。
String _t(BuildContext context, String key, String zh, String en) {
  final value = context.tr(key);
  if (value != key) return value;
  return Localizations.localeOf(context).languageCode == 'en' ? en : zh;
}
