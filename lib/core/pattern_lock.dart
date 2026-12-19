import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pointycastle/export.dart' as pc;

import '../theme/app_theme.dart';
import 'secure_wallet.dart' show EntropyFactory;

/// 图案锁外部控制器。
///
/// 关键设计：画完一笔之后，**路径不会立刻消失**。由调用方决定这一笔是
/// 成功（变绿、脉冲）还是失败（变红、抖动），失败时用户能清楚看到自己
/// 刚画的轨迹错在哪，而不是「手一松就没了，只剩一行字」。
class PatternLockController extends ChangeNotifier {
  _PatternLockState? _state;

  void _attach(_PatternLockState state) => _state = state;
  void _detach(_PatternLockState state) {
    if (identical(_state, state)) _state = null;
  }

  /// 是否已经画了一笔（还未被清除）。
  bool get hasTrail => _state?._path.isNotEmpty ?? false;

  /// 当前这一笔是否正在等待判定（用于禁用输入）。
  bool get busy => _state?._locked ?? false;

  /// 失败：轨迹变红 + 抖动，[hold] 后自动清除。
  void reject({Duration hold = const Duration(milliseconds: 720)}) {
    _state?._flash(PatternFlash.error, hold);
  }

  /// 成功：轨迹变绿 + 脉冲，[hold] 后自动清除。
  void accept({Duration hold = const Duration(milliseconds: 420)}) {
    _state?._flash(PatternFlash.success, hold);
  }

  /// 立刻清空轨迹。
  void clear() => _state?._clear();

  /// 解锁输入（判定中禁止再画）。
  void lock() => _state?._setLocked(true);
  void unlock() => _state?._setLocked(false);
}

enum PatternFlash { none, error, success }

/// 九宫格图案锁。
///
/// 交互约定（对齐系统图案锁，但反馈更明确）：
/// 1. 拖动时轨迹实时跟随手指，经过的点自动补上中间点；
/// 2. 抬手后轨迹保留，等待 [controller] 判定；
/// 3. 判定失败 → 整条轨迹变红并左右抖动，停留约 0.7s 再消失；
/// 4. 判定成功 → 轨迹变绿并轻微放大，随后进入下一步。
class PatternLock extends StatefulWidget {
  const PatternLock({
    super.key,
    required this.onCompleted,
    this.onProgress,
    this.controller,
    this.enabled = true,
    this.autoClear = false,
    this.dotSize = 300,
  });

  final ValueChanged<List<int>> onCompleted;
  final ValueChanged<int>? onProgress;
  final PatternLockController? controller;

  /// 外部禁用（例如保存中）。
  final bool enabled;

  /// 没有控制器时，抬手后多久自动清除（兼容旧调用）。
  final bool autoClear;

  /// 期望的正方形边长，实际会按可用空间收缩。
  final double dotSize;

  @override
  State<PatternLock> createState() => _PatternLockState();
}

class _PatternLockState extends State<PatternLock> with SingleTickerProviderStateMixin {
  final List<int> _path = [];
  Offset? _current;
  PatternFlash _flashState = PatternFlash.none;
  bool _locked = false;
  late final AnimationController _shake = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 420),
  );

  @override
  void initState() {
    super.initState();
    widget.controller?._attach(this);
  }

  @override
  void didUpdateWidget(covariant PatternLock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?._detach(this);
      widget.controller?._attach(this);
    }
  }

  @override
  void dispose() {
    widget.controller?._detach(this);
    _shake.dispose();
    super.dispose();
  }

  // ---------- 外部控制 ----------

  void _setLocked(bool value) {
    if (!mounted) return;
    setState(() => _locked = value);
  }

  void _clear() {
    if (!mounted) return;
    setState(() {
      _path.clear();
      _current = null;
      _flashState = PatternFlash.none;
    });
    widget.onProgress?.call(0);
  }

  Future<void> _flash(PatternFlash type, Duration hold) async {
    if (!mounted) return;
    setState(() {
      _flashState = type;
      _current = null;
      _locked = true;
    });
    if (type == PatternFlash.error) {
      HapticFeedback.heavyImpact();
      _shake.forward(from: 1);
    } else {
      HapticFeedback.lightImpact();
    }
    await Future<void>.delayed(hold);
    if (!mounted) return;
    _clear();
    _setLocked(false);
  }

  // ---------- 手势 ----------

  /// 命中半径按格子尺寸自适应，小屏上不会出现「点缝里没反应」。
  double _hitRadius(Size size) {
    final cell = math.min(size.width / 3, size.height / 3);
    return cell * 0.42;
  }

  Offset _center(int index, Size size) {
    final cellW = size.width / 3;
    final cellH = size.height / 3;
    return Offset(cellW * (index % 3 + 0.5), cellH * (index ~/ 3 + 0.5));
  }

  void _hitTest(Offset position, Size size, bool add) {
    if (!widget.enabled || _locked) return;
    final radius = _hitRadius(size);
    for (var index = 0; index < 9; index++) {
      final center = _center(index, size);
      if ((position - center).distance <= radius) {
        if (add && !_path.contains(index)) {
          final additions = <int>[..._between(_path.isEmpty ? null : _path.last, index), index];
          HapticFeedback.selectionClick();
          setState(() {
            _path.addAll(additions);
            _current = position;
            // 重新开始画时清掉上一次的红/绿残留。
            _flashState = PatternFlash.none;
          });
          widget.onProgress?.call(_path.length);
        } else if (!add || _path.isNotEmpty) {
          setState(() => _current = position);
        }
        return;
      }
    }
    if (add && _path.isNotEmpty) setState(() => _current = position);
  }

  /// 自动补上两点之间经过的未选中间点（同行 / 同列 / 对角线）。
  List<int> _between(int? last, int next) {
    if (last == null) return const [];
    final lr = last ~/ 3, lc = last % 3;
    final nr = next ~/ 3, nc = next % 3;
    final dr = nr - lr, dc = nc - lc;
    final straight = dr == 0 || dc == 0;
    final diagonal = dr.abs() == dc.abs();
    if (!straight && !diagonal) return const [];
    final steps = dr == 0 ? dc.abs() : dr.abs();
    if (steps <= 1) return const [];
    final sr = dr == 0 ? 0 : dr ~/ steps;
    final sc = dc == 0 ? 0 : dc ~/ steps;
    final result = <int>[];
    var r = lr + sr, c = lc + sc;
    while (r != nr || c != nc) {
      final idx = r * 3 + c;
      if (!_path.contains(idx)) result.add(idx);
      r += sr;
      c += sc;
    }
    return result;
  }

  void _finish() {
    if (_locked) return;
    if (_path.isEmpty) {
      setState(() => _current = null);
      return;
    }
    final result = List<int>.from(_path);
    setState(() => _current = null);
    widget.onCompleted(result);
    // 没有控制器时退化为「抬手即清」，避免轨迹一直挂着。
    if (widget.controller == null) {
      if (widget.autoClear) {
        Future<void>.delayed(const Duration(milliseconds: 180), () {
          if (mounted && _flashState == PatternFlash.none) _clear();
        });
      } else {
        _clear();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final color = switch (_flashState) {
      PatternFlash.error => tone.danger,
      PatternFlash.success => tone.success,
      PatternFlash.none => tone.accent,
    };
    return LayoutBuilder(
      builder: (context, constraints) {
        final side = math.min(
          widget.dotSize,
          math.min(constraints.maxWidth, constraints.maxHeight.isFinite ? constraints.maxHeight : widget.dotSize),
        );
        return Center(
          child: SizedBox(
            width: side,
            height: side,
            child: AnimatedBuilder(
              animation: _shake,
              builder: (context, child) {
                // 衰减式左右抖动：t 从 1 递减到 0，振幅随之收敛。
                final t = _shake.isAnimating ? _shake.value : 0.0;
                final damped = t * t;
                final dx = math.sin(t * math.pi * 7) * 10 * damped;
                return Transform.translate(offset: Offset(dx, 0), child: child);
              },
              child: RepaintBoundary(
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (event) => _hitTest(event.localPosition, Size.square(side), true),
                  onPointerMove: (event) => _hitTest(event.localPosition, Size.square(side), true),
                  onPointerUp: (_) => _finish(),
                  onPointerCancel: (_) {
                    if (!_locked) {
                      setState(() {
                        _current = null;
                        _path.clear();
                      });
                    }
                  },
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(begin: 1, end: _flashState == PatternFlash.success ? 1.04 : 1),
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutBack,
                    builder: (context, scale, child) => Transform.scale(scale: scale, child: child),
                    child: CustomPaint(
                      painter: _PatternPainter(
                        path: _path,
                        current: _current,
                        color: color,
                        idleColor: tone.textFaint.withValues(alpha: 0.55),
                        ringFill: color.withValues(alpha: _flashState == PatternFlash.none ? 0.075 : 0.12),
                        activeFill: color.withValues(alpha: 0.16),
                        hollow: _locked && _flashState == PatternFlash.none,
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _PatternPainter extends CustomPainter {
  _PatternPainter({
    required this.path,
    required this.current,
    required this.color,
    required this.idleColor,
    required this.ringFill,
    required this.activeFill,
    this.hollow = false,
  });

  final List<int> path;
  final Offset? current;
  final Color color;
  final Color idleColor;
  final Color ringFill;
  final Color activeFill;
  final bool hollow;

  Offset _center(int index, Size size) {
    final cellW = size.width / 3;
    final cellH = size.height / 3;
    return Offset(cellW * (index % 3 + 0.5), cellH * (index ~/ 3 + 0.5));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final cell = math.min(size.width / 3, size.height / 3);
    final ring = cell * 0.42; // 外圈半径
    final dotIdle = cell * 0.075;
    final dotActive = cell * 0.115;

    // 底层柔光：让整块图案区在深色背景上有「浮起来」的质感。
    if (path.isNotEmpty) {
      canvas.drawCircle(
        size.center(Offset.zero),
        cell * 1.45,
        Paint()
          ..shader = RadialGradient(colors: [color.withValues(alpha: 0.10), color.withValues(alpha: 0)])
              .createShader(Rect.fromCircle(center: size.center(Offset.zero), radius: cell * 1.45)),
      );
    }

    // 轨迹：先画一层更宽的半透明底光，再画主体，边缘更润。
    if (path.isNotEmpty) {
      final points = [for (final index in path) _center(index, size)];
      final trail = Path()..moveTo(points.first.dx, points.first.dy);
      for (final point in points.skip(1)) {
        trail.lineTo(point.dx, point.dy);
      }
      if (current != null) trail.lineTo(current!.dx, current!.dy);

      canvas.drawPath(
        trail,
        Paint()
          ..color = color.withValues(alpha: 0.18)
          ..style = PaintingStyle.stroke
          ..strokeWidth = cell * 0.26
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, cell * 0.06),
      );
      canvas.drawPath(
        trail,
        Paint()
          ..color = color.withValues(alpha: 0.92)
          ..style = PaintingStyle.stroke
          ..strokeWidth = cell * 0.085
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // 九个点
    for (var index = 0; index < 9; index++) {
      final center = _center(index, size);
      final active = path.contains(index);
      if (active) {
        canvas.drawCircle(center, ring, Paint()..color = activeFill);
        canvas.drawCircle(
          center,
          ring,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = cell * 0.022
            ..color = color.withValues(alpha: 0.9),
        );
        canvas.drawCircle(center, dotActive, Paint()..color = color);
      } else {
        // 静止态：淡淡的实心环 + 中心点，比「一大团灰」干净。
        canvas.drawCircle(center, ring * 0.92, Paint()..color = ringFill);
        canvas.drawCircle(
          center,
          dotIdle,
          Paint()..color = hollow ? idleColor.withValues(alpha: 0.35) : idleColor,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PatternPainter oldDelegate) =>
      oldDelegate.path.length != path.length ||
      oldDelegate.current != current ||
      oldDelegate.color != color ||
      oldDelegate.hollow != hollow;
}

/// 旧版图案哈希（v1，无盐 SHA-256）。
///
/// 九宫格图案的全部合法组合只有约 39 万种，无盐 SHA-256 在本地几秒就能枚举完。
/// 保留它只为兼容已升级用户的历史数据，新设置的图案一律走 [hashPatternV2]。
String hashPattern(List<int> path) => crypto.sha256.convert(utf8.encode(path.join('-'))).toString();

/// 图案哈希 v2：随机盐 + PBKDF2-HMAC-SHA256。
///
/// 图案熵天生很低，只能靠「每次尝试都变贵」来补：30,000 轮在手机上约 40-90ms，
/// 用户几乎无感，但把离线枚举的成本抬高三个数量级。
/// 存储格式：`v2$<iterations>$<saltB64>$<hashB64>`。
const patternHashIterations = 30000;

Future<String> hashPatternV2(List<int> path) async {
  final salt = Uint8List.fromList(List<int>.generate(16, (_) => math.Random.secure().nextInt(256)));
  final digest = await Isolate.run(() => _pbkdf2(utf8.encode(path.join('-')), salt, patternHashIterations));
  return 'v2\$$patternHashIterations\$${base64Encode(salt)}\$${base64Encode(digest)}';
}

/// 校验图案：同时支持 v2（PBKDF2）与 v1（旧 SHA-256）。
Future<bool> verifyPatternHash(List<int> path, String stored) async {
  if (stored.startsWith('v2\$')) {
    final parts = stored.split('\$');
    if (parts.length != 4) return false;
    final iterations = int.tryParse(parts[1]) ?? patternHashIterations;
    final salt = base64Decode(parts[2]);
    final expected = base64Decode(parts[3]);
    final actual = await Isolate.run(() => _pbkdf2(utf8.encode(path.join('-')), salt, iterations));
    return _constantTimeEquals(actual, expected);
  }
  return stored == hashPattern(path);
}

// ── 图案 → 密钥（2026-11-08）────────────────────────────────────────────
//
// 老结构是「图案哈希做比对 + 密码明文躺在安全存储里」。两个问题：
//   1. 存储泄露（root / 调试 / 备份）时，密码直接是明文，图案毫无意义；
//   2. 哈希比对与密码读取是两件事，攻击者可以只攻前者。
//
// 现在把两者合成一件事：**解密密钥就是图案本身派生出来的**。
// 图案错 → AES-GCM tag 校验失败 → 既验证失败，也拿不到任何明文。
// 离线爆破必须针对图案重跑 PBKDF2，且没有任何可分离的"验证神谕"。

/// 图案派生的轮数。比哈希版（3 万）高一个量级：这里一次派生同时承担
/// 「验证 + 解封」，用户只在解锁时付一次，而攻击者每次猜测都要付满。
const patternSealIterations = 210000;

const _patternSealTag = 'mizu-pattern-v1';
const _patternBundleTag = 'mizu-pattern-v2';

/// 图案封存里除了密码，还能带上 vault 主密钥。
///
/// 为什么：图案解出来的密码还要再跑一次 21 万轮 PBKDF2 才能解开 vault，
/// 用户看到的就是「画完冻一下，转圈又冻一下」。把主密钥一起封进去之后，
/// 图案解锁只剩一次 KDF，AES 解密是毫秒级。
class PatternBundle {
  const PatternBundle({required this.password, this.vaultKey});

  final String password;

  /// 设置图案时派生出的 vault 主密钥；引导期（钱包还没创建）时为 null。
  final Uint8List? vaultKey;
}

/// 用图案封存 [secret]，返回 `seal1$<iter>$<saltB64>$<ivB64>$<ctB64>`。
Future<String> sealWithPattern(List<int> path, String secret) =>
    _seal(path, secret, _patternSealTag, prefix: 'seal1');

/// 用图案封存「密码 + vault 主密钥」，返回 `seal2$…`。
Future<String> sealBundleWithPattern(List<int> path, String password, Uint8List vaultKey) {
  final plaintext = jsonEncode({'p': password, 'k': base64Encode(vaultKey)});
  return _seal(path, plaintext, _patternBundleTag, prefix: 'seal2');
}

/// 用图案解封。返回 null 表示**图案不对**（或密文损坏），两者都不该泄露区别。
Future<String?> openWithPattern(List<int> path, String sealed) async {
  final plaintext = await _open(path, sealed, _patternSealTag, prefix: 'seal1');
  return plaintext;
}

/// 解开 seal2：一次 KDF 同时拿到密码与 vault 主密钥。
Future<PatternBundle?> openBundleWithPattern(List<int> path, String sealed) async {
  final plaintext = await _open(path, sealed, _patternBundleTag, prefix: 'seal2');
  if (plaintext == null) return null;
  try {
    final map = jsonDecode(plaintext) as Map<String, dynamic>;
    final password = map['p'] as String?;
    if (password == null) return null;
    final encoded = map['k'] as String?;
    return PatternBundle(
      password: password,
      vaultKey: encoded == null ? null : base64Decode(encoded),
    );
  } catch (_) {
    return null;
  }
}

Future<String> _seal(List<int> path, String secret, String tag, {required String prefix}) async {
  final salt = EntropyFactory.systemBytes(16);
  final iv = EntropyFactory.systemBytes(12);
  final key = await Isolate.run(
    () => _pbkdf2(utf8.encode('seal|${path.join('-')}'), salt, patternSealIterations),
  );
  try {
    final cipher = pc.GCMBlockCipher(pc.AESEngine())
      ..init(
        true,
        pc.AEADParameters(pc.KeyParameter(key), 128, iv, utf8.encode(tag)),
      );
    final cipherText = cipher.process(Uint8List.fromList(utf8.encode(secret)));
    return '$prefix\$$patternSealIterations\$${base64Encode(salt)}\$${base64Encode(iv)}\$${base64Encode(cipherText)}';
  } finally {
    key.fillRange(0, key.length, 0);
  }
}

Future<String?> _open(List<int> path, String sealed, String tag, {required String prefix}) async {
  if (!sealed.startsWith('$prefix\$')) return null;
  final parts = sealed.split('\$');
  if (parts.length != 5) return null;
  final iterations = int.tryParse(parts[1]) ?? patternSealIterations;
  final salt = base64Decode(parts[2]);
  final iv = base64Decode(parts[3]);
  final cipherText = base64Decode(parts[4]);
  final key = await Isolate.run(
    () => _pbkdf2(utf8.encode('seal|${path.join('-')}'), salt, iterations),
  );
  try {
    final cipher = pc.GCMBlockCipher(pc.AESEngine())
      ..init(
        false,
        pc.AEADParameters(pc.KeyParameter(key), 128, iv, utf8.encode(tag)),
      );
    return utf8.decode(cipher.process(cipherText));
  } catch (_) {
    // GCM 认证失败 = 图案不匹配。不区分「错图案」与「数据损坏」：
    // 区分本身就是在给攻击者提供信息。
    return null;
  } finally {
    key.fillRange(0, key.length, 0);
  }
}

/// 是否为图案封存格式（用于识别需要升级的旧数据）。
bool isSealedPattern(String stored) => stored.startsWith('seal1\$');

/// 是否为「密码 + 主密钥」的新封装。
bool isBundlePattern(String stored) => stored.startsWith('seal2\$');

Uint8List _pbkdf2(List<int> password, Uint8List salt, int iterations) {
  final derivator = pc.PBKDF2KeyDerivator(pc.HMac(pc.SHA256Digest(), 64))
    ..init(pc.Pbkdf2Parameters(salt, iterations, 32));
  return derivator.process(Uint8List.fromList(password));
}

/// 固定时间比较，避免通过耗时差异猜前缀（虽然这里比较的是摘要，仍保持好习惯）。
bool _constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

/// 常见弱图案黑名单（L 形、第一行等），引导用户设置更安全的图案。
bool isWeakPattern(List<int> path) {
  if (path.length < 4) return true;
  const weaks = [
    [0, 1, 2, 3], [0, 3, 6, 7], [0, 1, 2, 5], [0, 4, 8], [2, 4, 6],
    [0, 1, 2], [3, 4, 5], [6, 7, 8], [0, 3, 6], [1, 4, 7], [2, 5, 8],
    [8, 7, 6, 5], [6, 3, 0, 1], [2, 1, 0], [0, 4, 8, 5],
  ];
  final key = path.join('-');
  return weaks.any((w) => w.join('-') == key);
}
