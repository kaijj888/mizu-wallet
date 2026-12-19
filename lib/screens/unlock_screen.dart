import '../widgets/sheets.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/attempt_guard.dart';
import '../core/biometric.dart';
import '../core/models.dart';
import '../core/pattern_lock.dart';
import '../core/secure_flag.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

class UnlockScreen extends StatefulWidget {
  const UnlockScreen({super.key, required this.controller});
  final WalletController controller;
  @override
  State<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<UnlockScreen> {
  final password = TextEditingController();
  final _lock = PatternLockController();
  bool busy = false;
  bool biometricAvailable = false;
  bool hasPattern = false;
  bool patternMode = false;
  bool patternError = false;

  /// 正在验证这一笔图案（KDF 21 万轮跑着）。
  ///
  /// 单独一个状态而不是复用 [busy]：busy 会盖一层全屏遮罩，把刚画的
  /// 轨迹一起盖掉 —— 恰好把用户最想看的反馈弄没了。
  bool _verifying = false;
  String? error;
  /// 密码错误的次数提示（图案失败会显示剩余次数）。
  int failures = 0;
  DateTime? _lockedUntil;
  Timer? _ticker;
  /// 本页当前正在解的那个地址。换钱包时与之比对，异步结果不串台。
  String? _wallet;
  /// 「换个钱包」面板开着时不要弹指纹：用户正在选人，弹窗会挡住列表。
  bool _switchSheetOpen = false;
  /// 防截屏保护的释放函数（引用计数管理）。
  Future<void> Function()? _releaseSecure;

  String get _scope => 'unlock_${widget.controller.address}';

  bool get _cooling => _lockedUntil != null && DateTime.now().isBefore(_lockedUntil!);

  int get _remainSeconds {
    if (!_cooling) return 0;
    return _lockedUntil!.difference(DateTime.now()).inSeconds + 1;
  }

  @override
  void initState() {
    super.initState();
    _wallet = widget.controller.address;
    // 解锁页输入支付密码：禁止截屏/录屏。
    _releaseSecure = SecureFlag.acquire();
    _initSecurity();
    _restoreCooldown();
  }

  @override
  void didUpdateWidget(covariant UnlockScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 兜底：即使调用方忘了给 key，换钱包也必须整体重来一遍。
    // 否则图案开关、指纹按钮、「已输入的那个密码」都会停在上一个钱包上。
    if (oldWidget.controller.address != widget.controller.address) {
      _resetForNewWallet();
    }
  }

  /// 彻底清掉上一个钱包在解锁页留下的任何状态。
  void _resetForNewWallet() {
    _wallet = widget.controller.address;
    _ticker?.cancel();
    _ticker = null;
    password.clear();
    _lock.clear();
    setState(() {
      busy = false;
      _verifying = false;
      patternError = false;
      error = null;
      failures = 0;
      _lockedUntil = null;
      hasPattern = false;
      patternMode = false;
      biometricAvailable = false;
    });
    _initSecurity();
    _restoreCooldown();
  }

  /// 这个异步结果还属于当前钱包吗？
  ///
  /// 换钱包后，上一个钱包的指纹弹窗 / 图案校验可能才刚返回。
  /// 不挡掉的话，A 钱包的密码会被拿去解 B 钱包的 vault
  /// （表现为「密码明明是对的，却提示密码错误」），甚至解错锁。
  bool get _stillCurrent => mounted && widget.controller.address == _wallet;

  Future<void> _restoreCooldown() async {
    final remain = await AttemptGuard.cooldown(_scope);
    if (!_stillCurrent || remain == Duration.zero) return;
    _startCooldown(remain);
  }

  Future<void> _initSecurity() async {
    // 全部按「当前钱包地址」的凭据与用途判定：A 钱包开的指纹/图案
    // 不会在 B 钱包出现；用户关掉「打开 App 时」这一项后，这里也不该
    // 再弹指纹或切图案 —— 那等于把开关当摆设。
    final target = widget.controller.address;
    final kind = await widget.controller.methodFor(CredentialUsage.unlock);
    final pattern = await widget.controller.hasPatternCredential();
    final bio = kind == CredentialKind.biometric &&
        await BiometricService.instance.available();
    if (!mounted || widget.controller.address != target) return;
    setState(() {
      // 图案在这里是兜底角色：录了指纹但仍然保留图案时，指纹被取消
      // 还能画图案进去，不必退到密码。
      hasPattern = pattern && kind != CredentialKind.password;
      // 用户已经在输密码时，不要因为迟到的检测结果把界面切成图案。
      if (!busy) patternMode = kind == CredentialKind.pattern;
      biometricAvailable = bio;
    });
    if (bio) _biometricUnlock();
  }

  void _startCooldown(Duration duration) {
    if (!mounted) return;
    setState(() {
      _lockedUntil = DateTime.now().add(duration);
      patternError = false;
    });
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (!_cooling) {
        timer.cancel();
        setState(() => _lockedUntil = null);
      } else {
        setState(() {});
      }
    });
  }

  Future<void> _biometricUnlock() async {
    if (_cooling || _switchSheetOpen) return;
    final target = widget.controller.address;
    // 2026-11-08：不再「先 local_auth 认证一次，再去读明文密码」。
    // 现在密文路径由系统 BiometricPrompt 在解密时带 CryptoObject 认证，
    // 认证与解密是同一个硬件动作，只弹一次框；旧明文路径由 controller
    // 内部补一道 local_auth。两条路的行为对这里完全一致。
    final stored = await widget.controller.biometricUnlockPassword();
    // 系统指纹框弹出期间用户换了钱包：这个密码属于上一个钱包，绝不能拿来解新的。
    if (!mounted || widget.controller.address != target) return;
    if (stored == null || stored.isEmpty) {
      // 密钥被系统作废（用户新录了指纹）：这条路过不去了，必须明说。
      if (widget.controller.biometricCredentialInvalid) {
        setState(() => patternMode = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.tr('unlock.bioInvalid'))),
        );
        return;
      }
      // 用户取消或识别失败：有图案就直接切过去，别让人只剩输密码一条路。
      if (hasPattern) {
        setState(() {
          patternMode = true;
          patternError = false;
        });
      }
      // 给出明确反馈，否则看起来像「点了没反应」。
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('bio.cancelled'))),
      );
      return;
    }
    await _unlockWith(stored, fromBiometric: true);
  }

  Future<void> _unlockWith(String value, {bool fromBiometric = false}) async {
    if (value.isEmpty || busy || (_cooling && !fromBiometric)) return;
    final target = widget.controller.address;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      // PBKDF2 210,000 轮的派生耗时是刻意的防暴力破解设计。
      await widget.controller.unlock(value);
      if (!_stillCurrent) return;
      await AttemptGuard.clear(_scope);
    } catch (exception) {
      if (!mounted || widget.controller.address != target) return;
      // 用本地化文案，不直接展示底层异常（内部是硬编码中文）。
      setState(() => error = context.tr('unlock.wrongPassword'));
      if (!fromBiometric) {
        final wait = await AttemptGuard.fail(_scope);
        if (!mounted) return;
        setState(() => failures++);
        if (wait > Duration.zero) {
          HapticFeedback.heavyImpact();
          _startCooldown(wait);
        } else {
          HapticFeedback.mediumImpact();
        }
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _onPattern(List<int> path) async {
    if (_cooling || busy || _verifying) return;
    // 抬手瞬间就给反馈。
    //
    // 之前是：抬手 → 等 PBKDF2 21 万轮跑完 → 才 setState(busy) 转圈，
    // 中间那一两秒画面完全冻住、手指已经离开屏幕，看起来像卡死。
    // 现在轨迹保留、文案变「验证中」、下方跑一条进度线，等结果再变红/变绿。
    final target = widget.controller.address;
    _lock.lock();
    setState(() {
      _verifying = true;
      patternError = false;
    });
    try {
      // 验证与解密是同一次操作：图案错就解不开 vault，不存在
      // 「验证过了但拿不到密钥」这种中间态。
      final ok = await widget.controller.unlockWithPattern(path);
      if (!mounted || widget.controller.address != target) return;
      if (ok) {
        _lock.accept(hold: const Duration(milliseconds: 320));
        await AttemptGuard.clear(_scope);
        return; // stage 已切 ready，本页即将被替换
      }
      _lock.reject();
      setState(() => patternError = true);
      final wait = await AttemptGuard.fail(_scope);
      if (!mounted) return;
      setState(() => failures++);
      if (wait > Duration.zero) _startCooldown(wait);
    } catch (_) {
      // 派生失败（数据损坏等）也按「这一笔没过」处理，绝不放行。
      if (!mounted) return;
      _lock.reject();
      setState(() => patternError = true);
    } finally {
      if (mounted) setState(() => _verifying = false);
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _lock.dispose();
    _releaseSecure?.call();
    password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Stack(
          children: [
            AppBackground(
              child: SafeArea(
                child: patternMode ? _patternBody() : _passwordBody(),
              ),
            ),
            // 解锁验证中：全屏遮罩 + 明确反馈，避免「点了没反应」。
            // 用 ModalBarrier 而不是 ColoredBox：后者不拦截点击，
            // 用户可以在 PBKDF2 派生期间反复点按钮。
            if (busy) ...[
              const ModalBarrier(dismissible: false, color: Color(0x8C000000)),
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                    Text(context.tr('unlock.verifying'), style: const TextStyle(fontWeight: FontWeight.w700)),
                  ],
                ),
              ),
            ],
          ],
        ),
      );

  Widget _header({double logo = 72}) => Column(
        children: [
          MizuLogo(size: logo),
          const SizedBox(height: 16),
          Text(context.tr('unlock.welcomeBack'), style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w900)),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  widget.controller.accountName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: context.tone.textSoft),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                shortAddress(widget.controller.address),
                style: TextStyle(fontSize: 11.5, fontFamily: 'monospace', color: context.tone.textFaint),
              ),
            ],
          ),
        ],
      );

  // ---------- 图案解锁 ----------
  Widget _patternBody() {
    final cooling = _cooling;
    final tip = cooling
        ? context.tr('unlock.lockedFor').replaceFirst('{s}', '$_remainSeconds')
        : _verifying
            ? context.tr('unlock.verifyingPattern')
            : patternError
                ? context.tr('unlock.patternWrong')
                : context.tr('unlock.usePattern');
    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxHeight < 560;
              final pad = constraints.maxWidth < 360 ? 24.0 : 40.0;
              return SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(pad, compact ? 16 : 34, pad, 8),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: constraints.maxHeight - (compact ? 24 : 42)),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      _header(logo: compact ? 56 : 72),
                      SizedBox(height: compact ? 14 : 26),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 200),
                        child: Text(
                          tip,
                          key: ValueKey(tip),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: cooling || patternError
                                ? context.tone.danger
                                : _verifying
                                    ? context.tone.accent
                                    : context.tone.textSoft,
                          ),
                        ),
                      ),
                      SizedBox(height: compact ? 6 : 12),
                      PatternLock(
                        controller: _lock,
                        enabled: !cooling && !busy && !_verifying,
                        onCompleted: _onPattern,
                        dotSize: compact ? 246 : 286,
                      ),
                      // 验证中：一条细进度线比转圈更贴合「我这一笔画正在被核对」，
                      // 而且不会把刚画的轨迹遮住。
                      if (_verifying) ...[
                        const SizedBox(height: 8),
                        SizedBox(
                          width: compact ? 180 : 210,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                              minHeight: 2.5,
                              backgroundColor: context.tone.line,
                              color: context.tone.accent,
                            ),
                          ),
                        ),
                      ],
                      if (!cooling && !_verifying && failures > 0 && !patternError) ...[
                        const SizedBox(height: 4),
                        Text(
                          context.tr('unlock.attemptsLeft').replaceFirst('{n}', '${(5 - failures).clamp(1, 5)}'),
                          style: TextStyle(fontSize: 11.5, color: context.tone.textFaint),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (biometricAvailable && !cooling)
                  OutlinedButton.icon(
                    onPressed: busy ? null : _biometricUnlock,
                    icon: const Icon(Icons.fingerprint_rounded, size: 20),
                    label: Text(context.tr('bio.tap')),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 50)),
                  ),
                if (biometricAvailable && !cooling) const SizedBox(height: 6),
                TextButton(
                  onPressed: () => setState(() => patternMode = false),
                  child: Text(context.tr('unlock.usePassword')),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  // ---------- 密码解锁（系统输入法 + 遮盖显示） ----------
  Widget _passwordBody() {
    final cooling = _cooling;
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: constraints.maxHeight - 24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _header(logo: constraints.maxHeight < 600 ? 56 : 72),
              const SizedBox(height: 24),
              TextField(
                controller: password,
                obscureText: true,
                enableSuggestions: false,
                autocorrect: false,
                enabled: !cooling,
                keyboardType: TextInputType.visiblePassword,
                onSubmitted: _unlockWith,
                decoration: InputDecoration(
                  hintText: context.tr('kb.enterPassword'),
                  prefixIcon: const Icon(Icons.lock_outline_rounded),
                ),
              ),
              if (cooling || error != null) ...[
                const SizedBox(height: 12),
                Text(
                  cooling ? context.tr('unlock.lockedFor').replaceFirst('{s}', '$_remainSeconds') : error!,
                  style: TextStyle(color: context.tone.danger, fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ],
              const SizedBox(height: 18),
              FilledButton(
                onPressed: (busy || cooling) ? null : () => _unlockWith(password.text),
                style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 52)),
                child: Text(context.tr('unlock.unlock')),
              ),
              if (biometricAvailable) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: (busy || cooling) ? null : _biometricUnlock,
                  icon: const Icon(Icons.fingerprint_rounded, size: 20),
                  label: Text(context.tr('bio.tap')),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 50)),
                ),
              ],
              if (hasPattern) ...[
                const SizedBox(height: 6),
                TextButton(
                  onPressed: busy ? null : () => setState(() => patternMode = true),
                  child: Text(context.tr('unlock.usePattern')),
                ),
              ],
              if (widget.controller.wallets.length > 1) ...[
                const SizedBox(height: 2),
                // 多钱包时必须给「换个钱包」入口：忘记当前钱包密码否则彻底锁死。
                TextButton(
                  onPressed: busy ? null : _switchWallet,
                  child: Text(context.tr('unlock.switchWallet')),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                context.tr('unlock.hint'),
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, height: 1.5, color: context.tone.textFaint),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 切换到其它钱包：避免忘记当前钱包密码后无路可走。
  Future<void> _switchWallet() async {
    final wallets = widget.controller.wallets;
    if (wallets.isEmpty) return;
    _switchSheetOpen = true;
    // 每个钱包用哪种凭据是**各自独立**的：A 可能是指纹、B 是图案、C 只有密码。
    // 列表里先标出来，用户切过去之前就知道会被要求什么，不会以为是 bug。
    // 按「解锁用途实际会问什么」标，而不是「有没有录过」：
    // 用户把「打开 App 时」关掉之后，这里不该还挂着一个指纹图标。
    final kinds = <String, CredentialKind>{};
    for (final wallet in wallets) {
      kinds[wallet.address] = await widget.controller.methodFor(
        CredentialUsage.unlock,
        wallet.address,
      );
    }
    if (!mounted) {
      _switchSheetOpen = false;
      return;
    }
    final selected = await showLiquidSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Text(
              sheetContext.tr('unlock.switchWallet'),
              style: sheetContext.text.titleLarge?.copyWith(fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 12),
            for (final wallet in wallets)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const TokenAvatar(symbol: 'SUI', size: 40),
                title: Text(wallet.name, style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(
                  shortAddress(wallet.address),
                  style: TextStyle(fontFamily: 'monospace', fontSize: 11, color: sheetContext.colors.onSurfaceVariant),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (kinds[wallet.address] == CredentialKind.biometric)
                      Tooltip(
                        message: sheetContext.tr('settings.methodBiometric'),
                        child: Icon(Icons.fingerprint_rounded, size: 18, color: sheetContext.colors.onSurfaceVariant),
                      )
                    else if (kinds[wallet.address] == CredentialKind.pattern)
                      Tooltip(
                        message: sheetContext.tr('unlock.usePattern'),
                        child: Icon(Icons.gesture_rounded, size: 18, color: sheetContext.colors.onSurfaceVariant),
                      )
                    else
                      Tooltip(
                        message: sheetContext.tr('settings.methodPassword'),
                        child: Icon(Icons.lock_outline_rounded, size: 18, color: sheetContext.colors.onSurfaceVariant),
                      ),
                    if (wallet.address == widget.controller.address)
                      Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: Icon(Icons.check_circle_rounded, color: sheetContext.colors.primary),
                      ),
                  ],
                ),
                onTap: () => Navigator.pop(sheetContext, wallet.address),
              ),
          ],
        ),
      ),
    );
    _switchSheetOpen = false;
    if (selected == null || !mounted) return;
    await widget.controller.switchWallet(selected);
  }
}
