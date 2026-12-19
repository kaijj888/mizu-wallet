/// 发射配置草稿的完整序列化。
///
/// 旧实现只把 `名称|代号|简介|X` 四个字段拼成字符串存，
/// 30 多个配置项里的其余部分恢复不出来 —— 存了草稿再打开等于白填。
/// 这里锁住「整份配置全存全取」。
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_models.dart';

void main() {
  test('全字段往返一致', () {
    const d = LaunchDraft(
      name: '测试币',
      symbol: 'TEST',
      description: '描述',
      logoBlobId: 'blob-logo',
      bannerBlobId: 'blob-banner',
      videoBlobId: 'blob-video',
      x: 'https://x.com/a',
      telegram: 'https://t.me/a',
      website: 'https://a.dev',
      discord: 'https://discord.gg/a',
      totalSupply: 123456789,
      decimals: 9,
      pairAsset: 'USDC',
      curveKind: CurveKind.constantProduct,
      virtualSuiReserve: 42.5,
      graduationSui: 88.8,
      creatorFeeBps: 120,
      creatorRewardTo: '0xabc',
      shareWithHolders: true,
      shareWithCharity: true,
      mayhem: true,
      cashback: true,
      firstBuySui: 1.25,
      slippageBps: 750,
      priorityFeeMist: 1234,
      vanitySuffix: 'beef',
      immutableCore: true,
      freezeMetadata: true,
      burnLiquidity: false,
      independentCurve: false,
      devVestingMonths: 6,
      creatorBondSui: 2.5,
    );

    final back = LaunchDraft.fromJson(
        jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>);

    expect(back.name, d.name);
    expect(back.symbol, d.symbol);
    expect(back.description, d.description);
    expect(back.logoBlobId, d.logoBlobId);
    expect(back.bannerBlobId, d.bannerBlobId);
    expect(back.videoBlobId, d.videoBlobId);
    expect(back.x, d.x);
    expect(back.telegram, d.telegram);
    expect(back.website, d.website);
    expect(back.discord, d.discord);
    expect(back.totalSupply, d.totalSupply);
    expect(back.decimals, d.decimals);
    expect(back.pairAsset, d.pairAsset);
    expect(back.curveKind, d.curveKind);
    expect(back.virtualSuiReserve, d.virtualSuiReserve);
    expect(back.graduationSui, d.graduationSui);
    expect(back.creatorFeeBps, d.creatorFeeBps);
    expect(back.creatorRewardTo, d.creatorRewardTo);
    expect(back.shareWithHolders, d.shareWithHolders);
    expect(back.shareWithCharity, d.shareWithCharity);
    expect(back.mayhem, d.mayhem);
    expect(back.cashback, d.cashback);
    expect(back.firstBuySui, d.firstBuySui);
    expect(back.slippageBps, d.slippageBps);
    expect(back.priorityFeeMist, d.priorityFeeMist);
    expect(back.vanitySuffix, d.vanitySuffix);
    expect(back.immutableCore, d.immutableCore);
    expect(back.freezeMetadata, d.freezeMetadata);
    expect(back.burnLiquidity, d.burnLiquidity);
    expect(back.independentCurve, d.independentCurve);
    expect(back.devVestingMonths, d.devVestingMonths);
    expect(back.creatorBondSui, d.creatorBondSui);
  });

  test('缺字段 / 类型错 / null 一律回落默认值，不让整份草稿报废', () {
    final back = LaunchDraft.fromJson(<String, dynamic>{
      'name': '只有名字',
      'totalSupply': '不是数字',
      'decimals': null,
      'virtualSuiReserve': 12.5,
      'creatorFeeBps': 77,
      'mayhem': 'yes',
      'curveKind': '不存在的曲线',
      'logoBlobId': 123,
    });

    expect(back.name, '只有名字');
    expect(back.symbol, '');
    expect(back.totalSupply, 1000000000, reason: '字符串解析失败应回落默认');
    expect(back.decimals, 6, reason: 'null 应回落默认');
    expect(back.virtualSuiReserve, 12.5, reason: '数字型字符串/数字要能吃');
    expect(back.creatorFeeBps, 77);
    expect(back.mayhem, false, reason: '非 bool 应回落默认');
    expect(back.curveKind, CurveKind.constantProduct);
    expect(back.logoBlobId, isNull, reason: '非字符串应视为无');
  });

  test('数字型字符串能正确解析（手改过的草稿）', () {
    final back = LaunchDraft.fromJson(<String, dynamic>{
      'totalSupply': '888888888',
      'virtualSuiReserve': '15.5',
      'decimals': '9',
    });
    expect(back.totalSupply, 888888888);
    expect(back.virtualSuiReserve, 15.5);
    expect(back.decimals, 9);
  });

  test('JSON 里带版本号，将来加字段不破坏旧草稿', () {
    final j = const LaunchDraft().toJson();
    expect(j['v'], 1);
  });
}
