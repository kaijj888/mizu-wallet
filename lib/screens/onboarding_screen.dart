import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/secure_flag.dart';
import '../core/secure_wallet.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

enum _OnboardingStep { entry, entropy, password, backup, verify, restore, watch }

class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({super.key, required this.controller});
  final WalletController controller;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  _OnboardingStep step = _OnboardingStep.entry;
  int words = 12;
  final List<int> entropy = <int>[];
  final List<Offset> trail = <Offset>[];
  double entropyProgress = 0;

  /// 钱包名称：留空就用 controller 生成的默认序号名（Mizu 1、Mizu 2…）。
  final nameInput = TextEditingController();
  String mnemonic = '';
  bool busy = false;
  final password = TextEditingController();
  final confirmation = TextEditingController();
  final phraseInput = TextEditingController();
  final addressInput = TextEditingController();
  final verification = List.generate(3, (_) => TextEditingController());
  String? error;
  /// 防截屏保护的释放函数（引用计数管理）。
  Future<void> Function()? _releaseSecure;

  @override
  void initState() {
    super.initState();
    // 引导流程要输入助记词与密码，全程防截屏（引用计数管理）。
    _releaseSecure = SecureFlag.acquire();
  }

  @override
  void dispose() {
    _releaseSecure?.call();
    password.dispose();
    confirmation.dispose();
    phraseInput.dispose();
    addressInput.dispose();
    for (final controller in verification) {
      controller.dispose();
    }
    super.dispose();
  }

  void _go(_OnboardingStep next) => setState(() {
        step = next;
        error = null;
        // 返回重新选择时：清空熵与轨迹，进度归零
        if (next == _OnboardingStep.entropy) {
          entropy.clear();
          trail.clear();
          entropyProgress = 0;
        }
        // 回到入口：丢弃内存中的助记词与密码，绝不遗留未完成的创建过程
        if (next == _OnboardingStep.entry) {
          mnemonic = '';
          password.clear();
          confirmation.clear();
          for (final controller in verification) {
            controller.clear();
          }
        }
      });

  /// 累积熵：按下、移动都算。
  ///
  /// 之前只监听 onPointerMove，用户「点一下」完全没反应，会被当成控件坏了；
  /// 现在按下先记一次（含位置与时间），之后每次移动继续累加，
  /// 点击后按住拖动就是连续采集。
  void _addEntropy(PointerEvent event) {
    if (entropyProgress >= 1) return;
    final isDown = event is PointerDownEvent;
    // 移动事件必须有位移才计数，否则静止的长按会灌入大量重复样本。
    if (!isDown && event.delta.distance < 0.5) return;
    final time = DateTime.now().microsecondsSinceEpoch;
    final position = event.position;
    // 按下时多取几组：一次点击的样本本来就少，但用户必须「看得见」它动了。
    final repeats = isDown ? 6 : 1;
    for (var i = 0; i < repeats; i++) {
      entropy.addAll([
        (time + i) & 0xff,
        (time >> 8) & 0xff,
        position.dx.toInt() & 0xff,
        position.dy.toInt() & 0xff,
        event.delta.dx.toInt() & 0xff,
        event.delta.dy.toInt() & 0xff,
      ]);
    }
    if (entropy.length > 16384) entropy.removeRange(0, 4096);
    if (isDown) HapticFeedback.lightImpact();
    setState(() {
      // 1/320：轨迹长度约为上一版的两倍，滑一遍不再「嗖」地满格。
      entropyProgress = (entropyProgress + (isDown ? 6 : 1) / 320).clamp(0, 1);
      trail.add(position);
      if (trail.length > 160) trail.removeAt(0);
    });
  }

  Future<void> _create() async {
    if (password.text.length < 8) {
      setState(() => error = context.tr('onboard.passwordTooShort'));
      return;
    }
    if (password.text != confirmation.text) {
      setState(() => error = context.tr('onboard.passwordMismatch'));
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      // 仅生成助记词到内存，不落盘。备份验证通过后才持久化，
      // 杜绝「验证前强退 → 重新打开却已有钱包」的安全漏洞。
      mnemonic = EntropyFactory.mnemonic(words: words, userEntropy: entropy);
      entropy.fillRange(0, entropy.length, 0);
      _go(_OnboardingStep.backup);
    } catch (exception) {
      setState(() => error = exception.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _import() async {
    final phrase = phraseInput.text.trim().split(RegExp(r'\s+')).join(' ');
    if (password.text.length < 8 || password.text != confirmation.text) {
      setState(() => error = context.tr('onboard.importPasswordReq'));
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await widget.controller.createWallet(mnemonic: phrase, password: password.text, name: nameInput.text);
      await widget.controller.finishSetup();
    } catch (exception) {
      setState(() => error = exception.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _watch() async {
    setState(() => busy = true);
    try {
      await widget.controller.watch(addressInput.text);
    } catch (exception) {
      setState(() => error = exception.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _verify() async {
    final phrase = mnemonic.split(' ');
    final indexes = words == 12 ? [1, 5, 9] : [2, 11, 20];
    final valid = List.generate(3, (index) => verification[index].text.trim().toLowerCase() == phrase[indexes[index]].toLowerCase());
    if (!valid.every((item) => item)) {
      setState(() => error = context.tr('onboard.verifyFail'));
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      // 验证通过后才真正加密落盘，随即进入应用。
      // 指纹 / 图案不在这里设置：创建完就能用，之后在「设置 → 解锁方式」里开。
      await widget.controller.createWallet(mnemonic: mnemonic, password: password.text, name: nameInput.text);
      mnemonic = '';
      for (final controller in verification) {
        controller.clear();
      }
      await widget.controller.finishSetup();
    } catch (exception) {
      setState(() => error = exception.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: AppBackground(
        child: SafeArea(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 350),
            switchInCurve: Curves.easeOutCubic,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: SlideTransition(
                position: Tween(begin: const Offset(0.035, 0), end: Offset.zero).animate(animation),
                child: child,
              ),
            ),
            child: switch (step) {
              _OnboardingStep.entry => _entry(),
              _OnboardingStep.entropy => _entropy(),
              _OnboardingStep.password => _passwordPage(),
              _OnboardingStep.backup => _backup(),
              _OnboardingStep.verify => _verifyPage(),
              _OnboardingStep.restore => _restore(),
              _OnboardingStep.watch => _watchPage(),
            },
          ),
        ),
      ),
    );
  }

  Widget _entry() => SingleChildScrollView(
        key: const ValueKey('entry'),
        padding: const EdgeInsets.fromLTRB(24, 30, 24, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const _Brand(),
            const SizedBox(height: 54),
            Container(
              height: 178,
              width: double.infinity,
              // 与首页 hero 同一处问题：光球是负偏移的方块，不裁圆角会
              // 在右上角露出一块直角光斑。
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(36),
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF0E1B2E), Color(0xFF0A1524), Color(0xFF101A30)],
                ),
                border: Border.all(color: const Color(0xFF22314A)),
              ),
              child: Stack(
                children: [
                  const Positioned(right: -20, top: -38, child: _GlowOrb()),
                  Positioned(
                    left: 26,
                    top: 28,
                    bottom: 24,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                          decoration: BoxDecoration(
                            color: AppColors.suiBlue.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(context.tr('onboard.onlyOnSui'), style: const TextStyle(color: AppColors.suiBlue, fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.3)),
                        ),
                        const Spacer(),
                        Text(context.tr('onboard.heroTitle'), style: context.text.titleLarge?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 8),
                        Text(context.tr('onboard.heroSub'), style: const TextStyle(color: Color(0xFF9AA8BC), fontSize: 13)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 38),
            Text(context.tr('onboard.headline'), style: context.text.headlineMedium?.copyWith(fontWeight: FontWeight.w900, letterSpacing: -0.8)),
            const SizedBox(height: 12),
            Text(
              context.tr('onboard.headlineDesc'),
              style: context.text.bodyLarge?.copyWith(color: context.colors.onSurfaceVariant, height: 1.6),
            ),
            const SizedBox(height: 30),
            FilledButton.icon(
              onPressed: () => _go(_OnboardingStep.entropy),
              icon: const Icon(Icons.add_rounded),
              label: Text(context.tr('onboard.create')),
              style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 58)),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => _go(_OnboardingStep.restore),
              icon: const Icon(Icons.download_rounded),
              label: Text(context.tr('onboard.import')),
              style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 56)),
            ),
            const SizedBox(height: 12),
            Center(
              child: TextButton.icon(
                onPressed: () => _go(_OnboardingStep.watch),
                icon: const Icon(Icons.visibility_outlined, size: 19),
                label: Text(context.tr('onboard.watchBtn')),
              ),
            ),
            const SizedBox(height: 18),
            // 这行在窄屏 / 系统字号放大时会顶出右边界（实测 13px）。
            // 文案是固定的一句话，能折行就折行，别让它溢出。
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.shield_outlined, size: 15, color: context.colors.onSurfaceVariant),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    context.tr('onboard.securityFooter'),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, height: 1.4, color: context.colors.onSurfaceVariant),
                  ),
                ),
              ],
            ),
            if (widget.controller.hasWallet) ...[
              const SizedBox(height: 14),
              Center(
                child: TextButton.icon(
                  onPressed: widget.controller.cancelSetup,
                  icon: const Icon(Icons.arrow_back_rounded, size: 18),
                  label: Text(context.tr('onboard.returnWallet')),
                ),
              ),
            ],
          ],
        ),
      );

  /// 步骤头。
  ///
  /// [current] 为 null 表示这页**不在四步创建流程里**（导入 / 观察）。
  /// 原来这两种也照样画一条 `1/4` 的进度条 —— 它既不会推进，也不代表任何东西，
  /// 用户看到的就是「一条卡在 25% 的破条」。这里改成模式标签，进度条只属于
  /// 真的有四步的那条线，并把「第几步」写成字，条才有意义。
  Widget _stepHeader(String title, String subtitle, int? current, {String? badgeKey}) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          IconButton(
            onPressed: busy ? null : () => _go(_OnboardingStep.entry),
            icon: const Icon(Icons.arrow_back_ios_new_rounded),
            padding: EdgeInsets.zero,
            alignment: Alignment.centerLeft,
          ),
          const SizedBox(height: 18),
          if (current != null)
            Row(
              children: [
                Expanded(
                  child: LinearProgressIndicator(
                    value: current / 4,
                    minHeight: 4,
                    borderRadius: BorderRadius.circular(8),
                    backgroundColor: context.colors.surfaceContainerHighest,
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  context.trArgs('onboard.stepOf', {'n': '$current'}),
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: context.colors.onSurfaceVariant),
                ),
              ],
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: context.colors.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                context.tr(badgeKey ?? 'onboard.importBadge'),
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: context.colors.primary),
              ),
            ),
          const SizedBox(height: 26),
          Text(title, style: context.text.headlineSmall?.copyWith(fontWeight: FontWeight.w900)),
          const SizedBox(height: 10),
          Text(subtitle, style: TextStyle(color: context.colors.onSurfaceVariant, height: 1.55)),
        ],
      );

  Widget _entropy() => SingleChildScrollView(
        key: const ValueKey('entropy'),
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _stepHeader(context.tr('onboard.entropyTitle'), context.tr('onboard.entropySub'), 1),
            const SizedBox(height: 26),
            Row(
              children: [
                Text(context.tr('onboard.phraseLength')),
                const Spacer(),
                SegmentedButton<int>(
                  segments: [
                    ButtonSegment(value: 12, label: Text(context.tr('onboard.word12'))),
                    ButtonSegment(value: 24, label: Text(context.tr('onboard.word24'))),
                  ],
                  selected: {words},
                  onSelectionChanged: (value) => setState(() => words = value.first),
                ),
              ],
            ),
            const SizedBox(height: 22),
            Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _addEntropy,
              onPointerMove: _addEntropy,
              child: Container(
                height: 280,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: context.colors.primary.withValues(alpha: 0.055),
                  borderRadius: BorderRadius.circular(30),
                  border: Border.all(color: context.colors.primary.withValues(alpha: 0.28)),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(30),
                  child: CustomPaint(
                    painter: _EntropyPainter(trail, context.colors.primary),
                    child: Center(
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 250),
                        opacity: entropyProgress == 0 ? 1 : 0.25,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.gesture_rounded, size: 48, color: context.colors.primary),
                            const SizedBox(height: 14),
                            Text(context.tr('onboard.slideHere'), style: TextStyle(color: context.colors.primary, fontWeight: FontWeight.w700)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 22),
            Row(
              children: [
                Text('${context.tr('onboard.entropyCollected')} ${(entropyProgress * 100).round()}%', style: const TextStyle(fontWeight: FontWeight.w700)),
                const Spacer(),
                Text(entropyProgress >= 1 ? context.tr('onboard.entropyReady') : context.tr('onboard.keepSliding'), style: TextStyle(fontSize: 12, color: context.colors.onSurfaceVariant)),
              ],
            ),
            const SizedBox(height: 10),
            LinearProgressIndicator(value: entropyProgress, minHeight: 8, borderRadius: BorderRadius.circular(8)),
            const SizedBox(height: 28),
            FilledButton(
              onPressed: entropyProgress >= 1 ? () => _go(_OnboardingStep.password) : null,
              style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 56)),
              child: Text(context.tr('onboard.continuePassword')),
            ),
          ],
        ),
      );

  /// 密码页：系统输入法 + 遮盖显示。
  Widget _passwordBox(TextEditingController controller, String hint, int index) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: controller,
          obscureText: true,
          enableSuggestions: false,
          autocorrect: false,
          keyboardType: TextInputType.visiblePassword,
          decoration: InputDecoration(hintText: hint, prefixIcon: const Icon(Icons.lock_outline_rounded)),
        ),
      );

  Widget _passwordPage() => SingleChildScrollView(
        key: const ValueKey('password'),
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _stepHeader(context.tr('onboard.encryptTitle'), context.tr('onboard.encryptSub'), 2),
            const SizedBox(height: 26),
            TextField(
              controller: nameInput,
              maxLength: 20,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: context.tr('onboard.walletName'),
                hintText: widget.controller.suggestWalletName(),
                prefixIcon: const Icon(Icons.badge_outlined),
                counterText: '',
                helperText: context.tr('onboard.walletNameHint'),
              ),
            ),
            const SizedBox(height: 12),
            _passwordBox(password, context.tr('onboard.passwordMin'), 0),
            _passwordBox(confirmation, context.tr('onboard.passwordAgain'), 1),
            _error(),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: busy ? null : _create,
              style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 56)),
              child: busy ? const _ButtonLoading() : Text(context.tr('onboard.generate')),
            ),
          ],
        ),
      );

  Widget _backup() {
    final phrase = mnemonic.split(' ');
    return SingleChildScrollView(
      key: const ValueKey('backup'),
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _stepHeader(context.tr('onboard.backupTitle'), context.tr('onboard.backupSub'), 3),
          const SizedBox(height: 24),
          GlassCard(
            padding: const EdgeInsets.all(16),
            child: GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 2.1,
              ),
              itemCount: phrase.length,
              itemBuilder: (context, index) => Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: context.colors.primary.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text.rich(
                  TextSpan(
                    text: '${index + 1}  ',
                    style: TextStyle(color: context.colors.onSurfaceVariant, fontSize: 10),
                    children: [TextSpan(text: phrase[index], style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700))],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Center(
            child: TextButton.icon(
              onPressed: () {
                // 2026-11-08：这里原来是裸 `Clipboard.setData(mnemonic)`，
                // 复制完**永远留在剪贴板里** —— Android/iOS 的剪贴板历史、
                // 输入法的剪贴板面板、任何后台 App 都能读到完整助记词。
                // 走统一的 sensitive 通道：60 秒后自动清空，且只在内容仍是
                // 这条时才清（不会把用户后来复制的东西抹掉）。
                copyToClipboard(
                  context,
                  mnemonic,
                  message: context.tr('onboard.copiedOffline'),
                  sensitive: true,
                );
              },
              icon: const Icon(Icons.copy_rounded, size: 18),
              label: Text(context.tr('onboard.safeCopy')),
            ),
          ),
          _securityNote(context.tr('onboard.neverUpload')),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: () => _go(_OnboardingStep.verify),
            style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 56)),
            child: Text(context.tr('onboard.doneBackup')),
          ),
        ],
      ),
    );
  }

  Widget _verifyPage() {
    final indexes = words == 12 ? [1, 5, 9] : [2, 11, 20];
    return _formPage(
      keyValue: 'verify',
      title: context.tr('onboard.finalCheck'),
      subtitle: context.tr('onboard.finalCheckSub'),
      step: 4,
      children: [
        ...List.generate(3, (index) => Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: TextField(
                controller: verification[index],
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: trN(context, 'onboard.wordN', indexes[index] + 1),
                  prefixIcon: const Icon(Icons.verified_user_outlined),
                ),
              ),
            )),
        _error(),
        const SizedBox(height: 20),
        FilledButton(
          onPressed: busy ? null : _verify,
          style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 56)),
          child: busy ? const _ButtonLoading() : Text(context.tr('onboard.enterApp')),
        ),
      ],
    );
  }

  Widget _restore() => _formPage(
        keyValue: 'restore',
        title: context.tr('onboard.importTitle'),
        subtitle: context.tr('onboard.importSub'),
        // 导入不是「创建流程的第 1 步」，它自己一屏就结束 —— 不画进度条。
        step: null,
        badgeKey: 'onboard.importBadge',
        children: [
          TextField(
            controller: phraseInput,
            minLines: 4,
            maxLines: 6,
            autocorrect: false,
            enableSuggestions: false,
            decoration: InputDecoration(hintText: context.tr('onboard.mnemonicHint'), alignLabelWithHint: true),
          ),
          const SizedBox(height: 14),
          _passwordBox(password, context.tr('onboard.setNewPassword'), 0),
          _passwordBox(confirmation, context.tr('onboard.passwordAgain'), 1),
          _securityNote(context.tr('onboard.importLocal')),
          _error(),
          const SizedBox(height: 22),
          FilledButton(
            onPressed: busy ? null : _import,
            style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 56)),
            child: busy ? const _ButtonLoading() : Text(context.tr('onboard.verifyImport')),
          ),
        ],
      );

  Widget _watchPage() => _formPage(
        keyValue: 'watch',
        title: context.tr('onboard.watchTitle'),
        subtitle: context.tr('onboard.watchSub'),
        step: null,
        badgeKey: 'onboard.watchBadge',
        children: [
          TextField(
            controller: addressInput,
            autocorrect: false,
            decoration: InputDecoration(hintText: context.tr('onboard.addressHint'), prefixIcon: const Icon(Icons.visibility_outlined)),
          ),
          _securityNote(context.tr('onboard.watchPublic')),
          _error(),
          const SizedBox(height: 22),
          FilledButton(
            onPressed: busy ? null : _watch,
            style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 56)),
            child: busy ? const _ButtonLoading() : Text(context.tr('onboard.startWatch')),
          ),
        ],
      );

  Widget _formPage({
    required String keyValue,
    required String title,
    required String subtitle,
    required int? step,
    String? badgeKey,
    required List<Widget> children,
  }) =>
      SingleChildScrollView(
        key: ValueKey(keyValue),
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _stepHeader(title, subtitle, step, badgeKey: badgeKey),
            const SizedBox(height: 28),
            ...children,
          ],
        ),
      );

  Widget _securityNote(String text) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.info_outline_rounded, size: 18, color: context.colors.onSurfaceVariant),
            const SizedBox(width: 9),
            Expanded(child: Text(text, style: TextStyle(fontSize: 12, height: 1.5, color: context.colors.onSurfaceVariant))),
          ],
        ),
      );

  Widget _error() => error == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text(error!, style: TextStyle(color: context.tone.danger, height: 1.45)),
        );
}

class _Brand extends StatelessWidget {
  const _Brand();
  @override
  Widget build(BuildContext context) => Row(
        children: [
          const MizuLogo(size: 42),
          const SizedBox(width: 12),
          const Text('Mizu', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: -1)),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: context.tone.accent.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
            child: Text('SUI', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: context.tone.accent)),
          ),
        ],
      );
}

class _GlowOrb extends StatelessWidget {
  const _GlowOrb();
  @override
  Widget build(BuildContext context) => Container(
        width: 190,
        height: 190,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [AppColors.suiBlue.withValues(alpha: 0.22), Colors.transparent]),
        ),
        // 引导页的氛围光球里放品牌图，比水滴水印更像「品牌」而不是占位符。
        child: const Center(child: MizuLogo(size: 82, radius: 26)),
      );
}

class _ButtonLoading extends StatelessWidget {
  const _ButtonLoading();
  @override
  Widget build(BuildContext context) => const SizedBox(width: 23, height: 23, child: CircularProgressIndicator(strokeWidth: 2.4));
}

class _EntropyPainter extends CustomPainter {
  _EntropyPainter(this.points, this.color);
  final List<Offset> points;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    final paint = Paint()
      ..color = color.withValues(alpha: 0.65)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (final point in points.skip(1)) {
      path.lineTo(point.dx, point.dy);
    }
    canvas.drawPath(path, paint);
    for (final point in points) {
      canvas.drawCircle(point, 4, Paint()..color = color.withValues(alpha: 0.35));
    }
  }

  @override
  bool shouldRepaint(covariant _EntropyPainter oldDelegate) => true;
}
