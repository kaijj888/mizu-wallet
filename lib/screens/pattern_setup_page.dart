import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/pattern_lock.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// 图案设置页：先画一次，再画一次确认，成功后写入控制器。
///
/// 单独一页，而不是塞在开关列表下面：
/// 「开关一栏、画图一栏」会让人以为这是两件事，而且那一格会随着开关
/// 忽大忽小地把整页顶来顶去。现在开关只负责入口，画图有独立空间。
class PatternSetupPage extends StatefulWidget {
  const PatternSetupPage({
    super.key,
    required this.controller,
    required this.password,
  });

  final WalletController controller;
  final String password;

  @override
  State<PatternSetupPage> createState() => _PatternSetupPageState();
}

enum _SetupStep { first, confirm, saving, done }

class _PatternSetupPageState extends State<PatternSetupPage> {
  final PatternLockController _lock = PatternLockController();
  List<int>? _first;
  _SetupStep _step = _SetupStep.first;
  String? _hint;
  bool _hintIsError = false;

  bool get _busy => _step == _SetupStep.saving || _step == _SetupStep.done;


  Future<void> _onCompleted(List<int> path) async {
    if (_busy) return;
    if (isWeakPattern(path)) {
      _lock.reject();
      setState(() {
        _first = null;
        _step = _SetupStep.first;
        _hint = context.tr('onboard.patternWeak');
        _hintIsError = true;
      });
      return;
    }
    if (_step == _SetupStep.first) {
      _lock.accept();
      HapticFeedback.lightImpact();
      setState(() {
        _first = path;
        _step = _SetupStep.confirm;
        _hint = null;
        _hintIsError = false;
      });
      return;
    }
    if (!listEquals(_first, path)) {
      _lock.reject();
      setState(() {
        _first = null;
        _step = _SetupStep.first;
        _hint = context.tr('onboard.patternMismatch');
        _hintIsError = true;
      });
      return;
    }
    // 两次一致：图案先变绿给出「这一笔对了」的确认，再进入保存态。
    _lock.accept(hold: const Duration(milliseconds: 520));
    setState(() {
      _step = _SetupStep.saving;
      _hint = null;
      _hintIsError = false;
    });
    try {
      await widget.controller.setPattern(path, widget.password);
      if (!mounted) return;
      setState(() => _step = _SetupStep.done);
      HapticFeedback.mediumImpact();
      await Future<void>.delayed(const Duration(milliseconds: 820));
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _step = _SetupStep.first;
        _first = null;
        _hint = context.tr('settings.patternSetFailed');
        _hintIsError = true;
      });
    }
  }

  @override
  void dispose() {
    _lock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return PopScope(
      // 保存中禁止返回：否则页面退出了，写入仍在后台完成，
      // 用户会看到「我明明退出来了，怎么图案又生效了」。
      canPop: !_busy,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        HapticFeedback.lightImpact();
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(context.tr('settings.patternSaving'))));
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.tr('settings.patternUnlock')),
          automaticallyImplyLeading: !_busy,
          actions: [
            if (_busy)
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Center(
                  child: Text(
                    context.tr('common.saving'),
                    style: TextStyle(fontSize: 12, color: tone.textFaint, fontWeight: FontWeight.w600),
                  ),
                ),
              ),
          ],
        ),
        body: AppBackground(
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxHeight < 640;
                return SingleChildScrollView(
                  padding: EdgeInsets.fromLTRB(20, compact ? 4 : 12, 20, 24),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: constraints.maxHeight - (compact ? 28 : 36)),
                    child: Column(
                      children: [
                        _StepBar(step: _step),
                        SizedBox(height: compact ? 16 : 26),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 220),
                          child: _title(context),
                        ),
                        SizedBox(height: compact ? 4 : 8),
                        Text(
                          _subtitle(context),
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12.5, height: 1.5, color: tone.textFaint),
                        ),
                        SizedBox(height: compact ? 12 : 22),
                        if (_step == _SetupStep.saving || _step == _SetupStep.done)
                          Padding(
                            padding: EdgeInsets.symmetric(vertical: compact ? 40 : 64),
                            child: _SavingState(done: _step == _SetupStep.done),
                          )
                        else
                          PatternLock(
                            controller: _lock,
                            onCompleted: _onCompleted,
                            dotSize: compact ? 250 : 290,
                          ),
                        SizedBox(height: compact ? 10 : 18),
                        AnimatedSize(
                          duration: const Duration(milliseconds: 180),
                          child: _hint == null
                              ? const SizedBox(width: double.infinity)
                              : Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                  decoration: BoxDecoration(
                                    color: (_hintIsError ? tone.danger : tone.accent).withValues(alpha: 0.10),
                                    borderRadius: BorderRadius.circular(AppRadius.sm),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        _hintIsError ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
                                        size: 16,
                                        color: _hintIsError ? tone.danger : tone.accent,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          _hint!,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            height: 1.4,
                                            color: _hintIsError ? tone.danger : tone.accent,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _title(BuildContext context) {
    final (text, key) = switch (_step) {
      _SetupStep.first => (_hintIsError ? context.tr('settings.patternRetry') : context.tr('onboard.patternDraw'), 'a'),
      _SetupStep.confirm => (context.tr('settings.patternConfirm'), 'b'),
      _SetupStep.saving => (context.tr('settings.patternSaving'), 'c'),
      _SetupStep.done => (context.tr('settings.patternEnabled'), 'd'),
    };
    return Text(
      text,
      key: ValueKey(key),
      textAlign: TextAlign.center,
      style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, letterSpacing: -0.3),
    );
  }

  String _subtitle(BuildContext context) => switch (_step) {
        _SetupStep.first => context.tr('settings.patternDrawHint'),
        _SetupStep.confirm => context.tr('settings.patternConfirmHint'),
        _SetupStep.saving => context.tr('settings.patternSavingHint'),
        _SetupStep.done => context.tr('settings.patternEnabledHint'),
      };
}

/// 顶部两步进度条：当前步用品牌色，完成步变淡，未开始为线色。
class _StepBar extends StatelessWidget {
  const _StepBar({required this.step});
  final _SetupStep step;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    final index = switch (step) {
      _SetupStep.first => 0,
      _SetupStep.confirm => 1,
      _ => 2,
    };
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < 2; i++) ...[
          AnimatedContainer(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            width: 34,
            height: 4,
            decoration: BoxDecoration(
              color: i < index ? tone.accent.withValues(alpha: 0.45) : i == index ? tone.accent : tone.line,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          if (i == 0) const SizedBox(width: 6),
        ],
      ],
    );
  }
}

/// 保存 / 完成状态：带进度环的对勾，比裸转圈更有结束感。
class _SavingState extends StatelessWidget {
  const _SavingState({required this.done});
  final bool done;

  @override
  Widget build(BuildContext context) {
    final tone = context.tone;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 82,
          height: 82,
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (!done)
                SizedBox(
                  width: 82,
                  height: 82,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.6,
                    color: tone.accent,
                    backgroundColor: tone.accent.withValues(alpha: 0.12),
                  ),
                )
              else
                Container(
                  width: 82,
                  height: 82,
                  decoration: BoxDecoration(
                    color: tone.success.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                ),
              Icon(
                done ? Icons.check_rounded : Icons.lock_outline_rounded,
                size: 34,
                color: done ? tone.success : tone.accent,
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          done
            ? context.tr('settings.patternEnabledHint')
            : context.tr('settings.patternSavingHint'),
          style: TextStyle(fontSize: 12, color: tone.textFaint),
        ),
      ],
    );
  }
}
