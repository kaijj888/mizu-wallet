/// 优先费（Tip）**接线护栏**：锁死「tip 真的写进 tx.setGasPrice、不是装饰」。
///
/// 用户最在意的点：「你有没有真正去官方文档看，这个玩意你给我改成了玩具
/// 一样的那种只是装饰那我这个岂不是不安全了？」—— 上一轮「最高阈值」就是
/// 纯装饰（只存值、没进交易），本轮 tip 必须逐环节验证确实传到链上交易。
///
/// 这些是静态分析看不到的接线缺口：编译能过、单测能过，但 tip 值可能
/// 在 controller 里被丢掉，导致用户加价却按参考价提交（甚至反过来）。
/// 用源码断言把「链路」锁住，配合 slippage_test.dart 的纯函数换算测试。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('tip → setGasPrice 全链路接线', () {
    test('controller.executeSwap 接收 tipSui 并真实 setGasPrice', () {
      final c = File('lib/state/wallet_controller.dart').readAsStringSync();
      expect(c.contains('double tipSui = 0.0'), isTrue,
          reason: 'executeSwap 必须有 tipSui 参数');
      expect(c.contains('tx.setGasPrice(tipGasPrice)'), isTrue,
          reason: 'tip 必须真的调用 setGasPrice 写进交易，不能只存值');
      expect(c.contains('PriorityFee.gasPriceMist('), isTrue,
          reason: '必须用链上参考价换算，不能编造 gas price');
      expect(c.contains('SuiApi.instance.networkStats(network: network)'), isTrue,
          reason: '参考价必须来自链上 epoch.referenceGasPrice');
      // 取价失败必须 fail-closed（catch 后不加价），不能抛错或编造。
      expect(c.contains('} catch (_) {'), isTrue);
      // budget 不应被 tip 改动（gas budget 是 units 上限，加价不改用量）。
      expect(c.contains('budgetWithTip'), isFalse,
          reason: '不应同步抬高 gas budget，避免多锁余额 / 干扰升档重试');
    });

    test('默认 tip=0 时零请求零回归（仅 tip>0 才取链上参考价）', () {
      final c = File('lib/state/wallet_controller.dart').readAsStringSync();
      // networkStats 调用必须被 if (tip > 0) 包住。
      final guard = c.indexOf('if (tip > 0)');
      final call = c.indexOf('SuiApi.instance.networkStats(network: network)');
      expect(guard, greaterThanOrEqualTo(0));
      expect(call, greaterThan(guard),
          reason: '取参考价必须在 tip>0 分支内，默认 0 不发请求、不 setGasPrice');
    });

    test('兑换页把 _config.effectiveTipSui 传给 executeSwap', () {
      final s = File('lib/screens/swap_screen.dart').readAsStringSync();
      // 2026-11-08：这里必须是 effectiveTipSui 而不是 tipSui。
      // 自动档的语义是「跟随报价 · 无需设定」，Tip 恒为 0；用 tipSui 会把
      // 手动档设的 2 SUI 带进自动档（用户截图里那个 $1.72 就是这么来的）。
      expect(s.contains('tipSui: _config.effectiveTipSui'), isTrue,
          reason: '用户设的 tip 必须传到执行入口，且自动档必须归零');
      expect(s.contains('tipSui: _config.tipSui'), isFalse,
          reason: '不能直接透传 tipSui，否则自动档仍会付手动档的加价');
      // 收起摘要行最右是**优先费**（用户指定），不是网络费；按真实汇率折算，
      // 无汇率时组件回退 SUI 文本，绝不编造 '$'。
      expect(s.contains('PriorityFee.fiatText(tipSui, _suiUsd)'), isTrue,
          reason: '摘要只折算优先费，网络费在展开态单独显示');
      expect(s.contains('feeFiatText:'), isTrue);
    });

    test('发射配置页草稿落地真实 tip，不再写死 0', () {
      final s = File('lib/screens/launch_create_screen.dart').readAsStringSync();
      expect(s.contains('priorityFeeMist: PriorityFee.mist(_config.effectiveTipSui)'), isTrue,
          reason: '草稿必须写这一单真实生效的 tip（自动档为 0），不能是 priorityFeeMist: 0');
      expect(s.contains('priorityFeeMist: 0'), isFalse);
      expect(s.contains('priorityFeeSui: d.priorityFeeMist / 1e9'), isTrue,
          reason: '回填草稿时也要恢复 tip');
    });

    test('「固定」已改名「手动」，SlippageMode 用 manual', () {
      final core = File('lib/core/slippage.dart').readAsStringSync();
      expect(core.contains('enum SlippageMode { auto, manual }'), isTrue);
      expect(core.contains('SlippageMode.fixed'), isFalse);
      // 2026-11-07：模式名改走 i18n（英文界面不能蹦出中文），
      // 因此 core 里**不应**再有中文字面量，文案在 strings_extra 里。
      expect(core.contains("'手动'"), isFalse,
          reason: '模式名必须走 i18n，不能硬编码中文');
      final l10n = File('lib/l10n/strings_extra.dart').readAsStringSync();
      expect(l10n.contains("'slippage.mode.manual'"), isTrue);
      expect(l10n.contains("'slippage.mode.auto'"), isTrue);
    });
  });

  group('官方口径如实记录（不写「无优先费」）', () {
    test('文案承认 Tip 存在且默认 0', () {
      final l10n = File('lib/l10n/strings_extra.dart').readAsStringSync();
      expect(l10n.contains('ReferencePrice + Tip'), isTrue);
      expect(l10n.contains('优先费确实存在') || l10n.contains('Tip 会真实写进'), isTrue);
      // 上一轮的错误措辞「不额外加价/无优先费」不能再出现。
      expect(l10n.contains('不额外加价'), isFalse);
    });

    test('priority_fee.dart 引用官方文档原文依据', () {
      final p = File('lib/core/priority_fee.dart').readAsStringSync();
      expect(p.contains('docs.sui.io/concepts/tokenomics/gas-in-sui'), isTrue);
      expect(p.contains('ReferencePrice + Tip'), isTrue);
      expect(p.contains('higher priority'), isTrue);
    });
  });
}
