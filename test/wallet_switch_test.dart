import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/multisig.dart';

/// 4.9.3：换钱包 / 多签这两条路上「逻辑上确实会坏」的地方。
///
/// 这些不是样式问题，是真实会把人锁在门外的路径：
///   1. 解锁页换钱包时复用同一个 State → 新钱包卡在上一个钱包的图案界面；
///   2. 换钱包不卸签名器 → 旧私钥还挂在原生会话槽里；
///   3. 启动时当前地址已失效 → 直接进主页对着空账户；
///   4. 多签允许同一个私钥重复加入 → 一个私钥就能凑满阈值；
///   5. 多签把可读错误又包成「没有上链」，用户看不到真正原因。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final app = File('lib/app.dart').readAsStringSync();
  final unlock = File('lib/screens/unlock_screen.dart').readAsStringSync();
  final controller = File('lib/state/wallet_controller.dart').readAsStringSync();
  final multisig = File('lib/core/multisig.dart').readAsStringSync();

  group('换钱包：解锁页必须整体重来', () {
    test('解锁页按地址重新建 State', () {
      expect(app.contains('key: ValueKey(widget.controller.address)'), isTrue,
          reason: 'stage 仍是 locked 时 Flutter 会复用同一个 State，不换 key 就不会重跑 initState');
    });

    test('即使忘了 key，地址变了也要重置本地状态', () {
      expect(unlock.contains('void didUpdateWidget(covariant UnlockScreen oldWidget)'), isTrue);
      final body = _methodBody(unlock, 'void _resetForNewWallet()');
      expect(body.contains('password.clear()'), isTrue, reason: '上一个钱包输入的密码不能留在输入框里');
      expect(body.contains('patternMode = false'), isTrue);
      expect(body.contains('hasPattern = false'), isTrue);
      expect(body.contains('biometricAvailable = false'), isTrue);
      expect(body.contains('failures = 0'), isTrue);
    });

    test('上一个钱包的异步结果不能解新钱包', () {
      expect(unlock.contains('bool get _stillCurrent'), isTrue);
      final bio = _methodBody(unlock, 'Future<void> _biometricUnlock()');
      expect(bio.contains('widget.controller.address != target'), isTrue,
          reason: '指纹框弹着的时候用户换了钱包，返回的密码属于上一个钱包');
      final pattern = _methodBody(unlock, 'Future<void> _onPattern(List<int> path)');
      expect(pattern.contains('widget.controller.address != target'), isTrue);
      final input = _methodBody(unlock, 'Future<void> _unlockWith(String value, {bool fromBiometric = false})');
      expect(input.contains('widget.controller.address != target'), isTrue);
    });

    test('换钱包面板开着时不弹指纹框', () {
      expect(unlock.contains('_switchSheetOpen'), isTrue);
    });
  });

  group('换钱包：签名器必须立刻卸掉', () {
    test('只有 _dropSigner 一个清零点', () {
      expect(controller.contains('void _dropSigner()'), isTrue);
      expect(controller.contains('_activeSigner = null'), isTrue);
    });

    test('切钱包 / 切多签 / 观察地址 / 删钱包 / 删多签都会卸', () {
      for (final signature in [
        'Future<void> switchWallet(String address)',
        'Future<void> switchToMultisig(MultisigAccount account)',
        'Future<void> watch(String value)',
        'Future<void> deleteWallet(String address)',
        'Future<void> removeMultisig(String address)',
      ]) {
        final body = _methodBody(controller, signature);
        expect(body.contains('_dropSigner()'), isTrue, reason: '$signature 没有卸签名器');
      }
    });

    test('切到多签地址时把 activeMultisig 一起带过去', () {
      final body = _methodBody(controller, 'Future<void> switchWallet(String address)');
      expect(body.contains('activeMultisigAddress = isMultisig ? address : null'), isTrue,
          reason: '否则主页会用「我的钱包」展示多签地址，签名入口全部失效');
    });
  });

  group('上锁：页面不能留在别的账户上', () {
    final shell = File('lib/screens/home_shell.dart').readAsStringSync();

    test('退到后台超过一分钟自动上锁', () {
      expect(shell.contains('_autoLockAfter'), isTrue);
      expect(shell.contains('widget.controller.lock()'), isTrue);
      final body = _methodBody(shell, 'void didChangeAppLifecycleState(AppLifecycleState state)');
      expect(body.contains('AppLifecycleState.paused'), isTrue);
      expect(body.contains('AppLifecycleState.hidden'), isTrue);
      expect(body.contains('AppLifecycleState.inactive'), isFalse,
          reason: 'inactive 在拉通知栏 / 系统指纹框时也会触发，不能拿来计时');
    });

    test('上锁时把压在根路由上面的页面全部弹掉', () {
      expect(app.contains('navigatorKey: _navigator'), isTrue);
      final body = _methodBody(app, 'void _onStageChanged()');
      expect(body.contains('popUntil((route) => route.isFirst)'), isTrue,
          reason: '只换 home 不弹栈，用户还能在上一个钱包的详情页上点按钮');
    });

    test('lock() 无条件卸签名器', () {
      final body = _methodBody(controller, 'void lock()');
      final drop = body.indexOf('_dropSigner()');
      final early = body.indexOf('if (_currentRecord == null) return;');
      expect(drop, greaterThan(0));
      expect(early, greaterThan(drop), reason: '早退之前必须先把私钥清掉');
    });
  });

  group('冷启动：当前地址失效要有兜底', () {
    test('地址不在钱包 / 多签 / 观察列表里就换一个', () {
      final body = _methodBody(controller, 'Future<void> initialize()');
      expect(body.contains('isWalletAddress'), isTrue);
      expect(body.contains('isMultisigAddress'), isTrue);
      expect(body.contains('isWatchAddress'), isTrue);
      expect(body.contains('activeMultisigAddress'), isTrue,
          reason: '多签被删掉之后 active_multisig 还留在 prefs 里');
    });
  });

  group('多签：逻辑漏洞', () {
    test('同一个私钥不能重复加入', () {
      final body = _methodBody(multisig, 'Future<MultisigAccount> create({');
      expect(body.contains('memberAddresses.toSet().length'), isTrue,
          reason: '重复成员会让一个私钥凑满 2-of-2');
      expect(body.contains('error.msDuplicateMember'), isTrue);
    });

    test('阈值必须落在 1..总权重 之间', () {
      final body = _methodBody(multisig, 'Future<String> sendSui({');
      expect(body.contains('account.threshold < 1 || account.threshold > totalWeight'), isTrue);
      expect(body.contains('error.msThresholdRange'), isTrue);
    });

    test('留言发布用真正参与签名的人，而不是最先输入的那个', () {
      final body = _methodBody(multisig, 'Future<String> sendSui({');
      expect(body.contains('sender: chosen.first.getAddress()'), isTrue);
      expect(body.contains('signers.first.getAddress()'), isFalse);
    });

    test('已经翻好的错误不再包一层「没有上链」', () {
      final body = _methodBody(multisig, 'Future<String> sendSui({');
      expect(body.contains('} on VaultException {'), isTrue);
      expect(body.contains('rethrow'), isTrue);
    });

    test('交易成功后本地备注写失败不能报成失败', () {
      final body = _methodBody(multisig, 'Future<String> sendSui({');
      expect(body.contains('try {\n          await onMemo?.call(result.digest, memo.trim());'), isTrue,
          reason: '必须包 try/catch：钱已经付出去了');
    });
  });

  group('多签账户数据兼容', () {
    const json = {
      'address': '0xabc',
      'name': 'Treasury',
      'threshold': 2,
      'members': ['0xa', '0xb'],
      'createdAt': '2026-01-01',
    };

    test('老数据没有权重 / 公钥时按 1 处理，不崩', () {
      final account = MultisigAccount.fromJson(json);
      expect(account.memberWeights, isEmpty);
      expect(account.weightOf('0xa'), 1);
      expect(account.pubkeyOf('0xa'), isNull);
      expect(account.weightOf('0xnot-member'), 1);
    });

    test('写回再读出来保持一致', () {
      final account = MultisigAccount.fromJson({
        ...json,
        'weights': [2, 1],
        'pubkeys': ['p1', 'p2'],
      });
      final back = MultisigAccount.fromJson(account.toJson());
      expect(back.threshold, 2);
      expect(back.memberWeights, [2, 1]);
      expect(back.memberPubkeys, ['p1', 'p2']);
      expect(back.weightOf('0xa'), 2);
    });
  });
}

String _methodBody(String source, String signature) {
  final start = source.indexOf(signature);
  if (start < 0) return '';
  var parens = 0;
  var open = -1;
  for (var i = start; i < source.length; i++) {
    final ch = source[i];
    if (ch == '(') parens++;
    if (ch == ')') parens--;
    if (ch == '{' && parens <= 0) {
      open = i;
      break;
    }
  }
  if (open < 0) return '';
  var depth = 0;
  for (var i = open; i < source.length; i++) {
    final ch = source[i];
    if (ch == '{') depth++;
    if (ch == '}') {
      depth--;
      if (depth == 0) return source.substring(open, i + 1);
    }
  }
  return '';
}
