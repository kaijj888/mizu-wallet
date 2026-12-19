/// 官方包**血缘链**判定。
///
/// ## 背景（2026-11-05 主网实测发现）
///
/// Sui 包升级后 `MovePackage.address` 变成**新地址**，但：
/// - `linkage[].originalId` 仍是首次发布的包 ID；
/// - 旧类型的 type tag 里仍是 original ID；
/// - 新类型的 type tag 用升级后的新地址。
///
/// 主网实测 `0x2` 包：`linkage[0].originalId = 0x...0001`，
/// 而 `typeOrigins[].definingId` 全是 `0x...0002` —— 两者语义完全不同。
///
/// 所以「官方包」是一条**血缘链**而不是一个地址。
/// 旧实现要求事件地址 / coinType 包段 / packageId **严格等于** original ID，
/// 官方包第一次升级，所有真币会被全部误杀 —— 误杀合法资产和放行假币一样是缺陷。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:mizu_wallet/core/launchpad_config.dart';
import 'package:mizu_wallet/core/launchpad_models.dart';
import 'package:mizu_wallet/core/launchpad_policy.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // 官方 original 包。
  const original =
      '0xabababababababababababababababababababababababababababababababab';
  // 官方包的第一次升级（地址变了）。
  const upgraded =
      '0xcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd';
  // 第三方 fork 包。
  const fork =
      '0xefefefefefefefefefefefefefefefefefefefefefefefefefefefefefefefef';

  const reg = '0x1212121212121212121212121212121212121212121212121212121212121212';

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    LaunchpadConfig.instance.configureForTest();
  });

  group('未配置时', () {
    test('任何地址都不算官方血缘（fail-closed）', () {
      expect(LaunchpadPolicy.isConfigured, isFalse);
      expect(LaunchpadPolicy.isOfficialPackageAddress(original), isFalse);
      expect(LaunchpadPolicy.isOfficialPackageAddress(upgraded), isFalse);
      expect(LaunchpadPolicy.isOfficialCoinType('$original::launchpad::Coin'),
          isFalse);
    });
  });

  group('配置 original ID 后', () {
    setUp(() async {
      await LaunchpadConfig.instance.save(packageId: original, registryId: reg);
    });

    test('original 包本身属于官方血缘', () {
      expect(LaunchpadPolicy.isOfficialPackageAddress(original), isTrue);
    });

    test('尚未核对的升级包地址**不被**认（不能凭地址猜血缘）', () {
      expect(LaunchpadPolicy.isOfficialPackageAddress(upgraded), isFalse,
          reason: '没查过链上 linkage 就不能采信，否则等于按地址放行');
    });

    test('链上核对通过后升级包地址进入血缘集合', () async {
      final added =
          await LaunchpadConfig.instance.addLineage([upgraded]);
      expect(added, isTrue);
      expect(LaunchpadPolicy.isOfficialPackageAddress(upgraded), isTrue);
    });

    test('fork 包永远不在血缘集合里', () async {
      await LaunchpadConfig.instance.addLineage([upgraded]);
      expect(LaunchpadPolicy.isOfficialPackageAddress(fork), isFalse);
      expect(LaunchpadPolicy.isOfficialCoinType('$fork::launchpad::Coin'),
          isFalse);
    });

    test('升级包发行的新币：coinType 包段是新地址也要被认', () async {
      await LaunchpadConfig.instance.addLineage([upgraded]);
      expect(
        LaunchpadPolicy.isOfficialCoinType('$upgraded::launchpad::Coin'),
        isTrue,
        reason: '升级后新类型用新包地址，误杀就等于官方包一升级全平台失灵',
      );
    });

    test('升级包发射的事件：事件地址是新地址也要被认', () async {
      await LaunchpadConfig.instance.addLineage([upgraded]);
      expect(
        LaunchpadPolicy.isOfficialEventFrom(
            '$upgraded::launchpad::NewCoin', upgraded),
        isTrue,
      );
    });

    test('isAdmitted：升级包发行的币要通过准入', () async {
      await LaunchpadConfig.instance.addLineage([upgraded]);
      final coin = LaunchCoin(
        coinType: '$upgraded::launchpad::Coin',
        name: 'Upgraded',
        symbol: 'UPG',
        description: '',
        creator: '0x1111111111111111111111111111111111111111111111111111111111111111',
        createdAt: DateTime(2026),
        progress: 0.1,
        raisedMist: BigInt.from(1000000000),
        graduationMist: BigInt.from(85000000000),
        priceSui: 0.001,
        marketCapSui: 1000,
        change24h: 0,
        volume24hMist: BigInt.zero,
        totalSupply: BigInt.from(1000000000000),
        curveSellable: BigInt.from(793100000000),
        holders: const [],
        trades: const [],
        dev: DevInfo(
          address: '0x1111111111111111111111111111111111111111111111111111111111111111',
          firstBuyMist: BigInt.zero,
          holdingAmount: BigInt.zero,
          totalSupply: BigInt.from(1000000000000),
          soldAmount: BigInt.zero,
          createdAt: DateTime(2026),
          verified: false,
        ),
        socials: const LaunchSocials(),
        pairAsset: 'SUI',
        creatorFeeBps: 50,
        registryAdmitted: true,
        packageId: upgraded,
      );
      expect(LaunchpadPolicy.isAdmitted(coin), isTrue);
    });

    test('换包会清空旧血缘（否则旧包升级链会被误认为官方）', () async {
      await LaunchpadConfig.instance.addLineage([upgraded]);
      expect(LaunchpadConfig.instance.lineage, contains(upgraded));

      await LaunchpadConfig.instance.save(
          packageId: fork, registryId: reg);
      expect(LaunchpadConfig.instance.lineage, isNot(contains(upgraded)));
      expect(LaunchpadPolicy.isOfficialPackageAddress(upgraded), isFalse);
      expect(LaunchpadPolicy.isOfficialPackageAddress(fork), isTrue);
    });

    test('血缘集合持久化：重启后仍在', () async {
      await LaunchpadConfig.instance.addLineage([upgraded]);
      // 模拟冷启动：内存清空，prefs 里还在。
      LaunchpadConfig.instance.configureForTest();
      expect(LaunchpadPolicy.isOfficialPackageAddress(upgraded), isFalse);
      await LaunchpadConfig.instance.load();
      expect(LaunchpadPolicy.isOfficialPackageAddress(upgraded), isTrue);
    });

    test('addLineage 只接受合法 32 字节地址', () async {
      final added = await LaunchpadConfig.instance
          .addLineage(['0xnothex', '0x2', fork]);
      expect(added, isTrue);
      expect(LaunchpadConfig.instance.lineage, isNot(contains('0xnothex')));
      expect(LaunchpadConfig.instance.lineage, isNot(contains('0x2')));
      expect(LaunchpadConfig.instance.lineage, contains(fork));
    });
  });

  group('血缘判定的两个原始信号', () {
    setUp(() async {
      await LaunchpadConfig.instance.save(packageId: original, registryId: reg);
    });

    test('linkage.originalId 命中 → 官方血缘', () {
      expect(
        LaunchpadPolicy.isOfficialEmittingPackage(
          packageAddress: upgraded,
          originalId: original,
        ),
        isTrue,
      );
    });

    test('typeOrigins.definingId 命中 → 官方血缘（升级包仍定义着老类型）', () {
      expect(
        LaunchpadPolicy.isOfficialEmittingPackage(
          packageAddress: upgraded,
          definingIds: [original, upgraded],
        ),
        isTrue,
      );
    });

    test('两个信号都不命中 → 不认', () {
      expect(
        LaunchpadPolicy.isOfficialEmittingPackage(
          packageAddress: fork,
          originalId: fork,
          definingIds: [fork],
        ),
        isFalse,
      );
    });
  });
}
