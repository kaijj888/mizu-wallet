import 'dart:convert';

import 'package:bip39_plus/bip39_plus.dart' as bip39;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sui_dart/grpc/sui_grpc_client.dart' show SuiGrpcClient, SuiGrpcClientOptions, TransactionIncludeOptions, TransactionResponse, BalanceChange;
import 'package:sui_dart/sui.dart' hide BalanceChange;

import '../core/biometric.dart';
import '../core/biometric_vault.dart';
import '../core/signer.dart';
import '../core/models.dart';
import '../core/cetus_swap.dart';
import '../core/gas_estimate.dart';
import '../core/launchpad_models.dart' show LaunchCoin;
import '../core/launchpad_policy.dart' show LaunchpadPolicy;
import '../core/launchpad_simulation.dart'
    show LaunchSimulation, runLaunchpadDryRun;
import '../core/multisig.dart';
import '../core/priority_fee.dart';
import '../core/note_module.dart';
import '../core/pattern_lock.dart';
import '../core/secure_wallet.dart';
import '../core/sui_api.dart';
import '../l10n/app_localizations.dart';

enum AppStage { onboarding, locked, ready }

/// 快捷凭据的用途。
///
/// 凭据本身一个钱包只有一份（密码必有，图案 / 指纹可选），这里只是一个
/// **用途标记**：哪几个操作要用它。
///
/// - [unlock]：进 App 时解锁钱包；
/// - [sign]：转账 / 兑换 / dApp 签名前的确认。
///
/// 分开的理由不是「存两份」—— 录一次指纹就该两处都能用 —— 而是让用户
/// 可以选择「只在签名时要求指纹、打开 App 时仍用密码」（或者反过来）。
enum CredentialUsage { unlock, sign }

/// 某个钱包在某个用途上实际使用的解锁方式。
///
/// 有多个快捷凭据时按 [password] < [pattern] < [biometric] 的便利程度回落：
/// 指纹可用就弹指纹，指纹失效或被取消就退到图案，再不行退到密码。
enum CredentialKind { password, pattern, biometric }

Map<String, String> _encryptVault(Map<String, Object> input) =>
    VaultCrypto.encrypt(input['mnemonic']! as String, input['password']! as String);

String _decryptVault(Map<String, Object> input) => VaultCrypto.decrypt(
      (input['payload']! as Map).cast<String, dynamic>(),
      input['password']! as String,
    );

/// 在 isolate 里派生 vault 主密钥，并用它试解一次。
///
/// 一次 KDF 同时完成两件事：**验证密码**（GCM tag 不对就抛异常）和
/// **拿到密钥**（图案锁要封存的就是它）。只回传 32 字节，不回传明文。
Uint8List _deriveVaultKey(Map<String, Object> input) {
  final payload = (input['payload']! as Map).cast<String, dynamic>();
  final password = input['password']! as String;
  final key = VaultCrypto.deriveKey(payload, password);
  VaultCrypto.decryptWithKey(payload, key);
  return key;
}

class WalletController extends ChangeNotifier {
  final SecureWalletStore _store = SecureWalletStore();
  final FlutterSecureStorage _bioStore = const FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );

  /// 引导期（钱包尚未创建）托管解锁密码的临时键，createWallet 时迁移。
  static const _pendingUnlockKey = 'pending_unlock_password';
  static const _pendingBioKey = 'pending_bio_enabled';
  static const _pendingPatternHashKey = 'pending_pattern_hash';
  static const _pendingPatternSealKey = 'pending_pattern_seal';

  /// 引导期凭据是为哪个地址封的。迁移时用来拒绝「张冠李戴」。
  static const _pendingAddressKey = 'pending_credential_address';

  AppStage stage = AppStage.onboarding;
  ThemeMode themeMode = ThemeMode.dark;
  Locale locale = const Locale('zh');
  String network = 'mainnet';
  List<WalletRecord> wallets = <WalletRecord>[];
  List<MultisigAccount> multisigAccounts = <MultisigAccount>[];
  String? currentAddress;
  String? watchAddress;
  String? activeMultisigAddress;
  // 注意：以下三个标记仅用于引导流程（onboarding）的 UI 展示。
  // 正式解锁 / 设置页一律按「当前钱包地址」查询安全存储凭据，
  // 绝不能用全局开关判定——否则 A 钱包开的指纹会泄漏到 B 钱包。
  bool biometricEnabled = false;
  bool patternEnabled = false;
  String? patternHash;

  /// 指纹凭据的存储前缀。
  ///
  /// 带这个前缀 = 内容是用 AndroidKeyStore 里「必须过生物识别才能用」的
  /// AES 密钥加密过的密文；不带 = 旧版本留下的明文密码。
  static const _sealedPrefix = 'keystore1\$';

  /// 凭据按地址存：一个钱包每种凭据只有一份，与「用在哪」无关。
  ///
  /// 沿用 bio_ / pat_ / path_ 这些老键，老用户的数据不用迁移。
  String _bioKey(String address) => 'bio_$address';
  String _patKey(String address) => 'pat_$address';
  String _pathKey(String address) => 'path_$address';

  /// 哪个操作用这份凭据。存成 `unlock,sign` 这样的短标记。
  String _usageKey(String address) => 'usage_$address';

  /// 4.9.3 的「签名槽」遗留键。
  ///
  /// 那一版把签名凭据单独存了一份，密文用的 Keystore 别名是 `地址@sign`。
  /// 密钥别名不可迁移，所以密文不能搬到主键（搬了就解不开）；只做
  /// **只读兼容**：主键没有时按旧 id 解一次，让升级用户不必重录指纹。
  String _legacySignBioKey(String address) => 'bio@sign_$address';
  String _legacySignPatKey(String address) => 'pat@sign_$address';
  String _legacySignPathKey(String address) => 'path@sign_$address';

  /// 指纹密文对应的 Keystore 别名 id。
  ///
  /// 一个钱包一把：解锁和签名共用同一份密文，也就共用同一把密钥，
  /// 删掉指纹时一次销毁即可，不会出现「删了签名还留着解锁」的半截状态。
  String _bioId(String address) => address;

  /// 旧签名槽密文的别名 id。
  String _legacySignBioId(String address) => '$address@sign';

  /// 这个钱包当前的用途开关。
  ///
  /// 没写过标记（老版本升级上来的）时按旧存储推断：解锁槽有凭据就算
  /// 解锁开着，签名槽有凭据就算签名开着。推断结果立刻落盘，此后一律
  /// 以标记为准 —— 标记才是用户真正的选择。
  Future<Set<CredentialUsage>> usagesFor({String? address}) async {
    final target = address ?? currentAddress;
    if (target == null) return <CredentialUsage>{};
    final raw = await _bioStore.read(key: _usageKey(target));
    if (raw != null) {
      final result = <CredentialUsage>{};
      if (raw.contains('unlock')) result.add(CredentialUsage.unlock);
      if (raw.contains('sign')) result.add(CredentialUsage.sign);
      return result;
    }
    final inferred = <CredentialUsage>{};
    if (await _hasPrimaryCredential(target)) inferred.add(CredentialUsage.unlock);
    if (await _hasLegacySignCredential(target)) inferred.add(CredentialUsage.sign);
    if (inferred.isNotEmpty) await _writeUsages(target, inferred);
    return inferred;
  }

  Future<bool> isUsageEnabled(CredentialUsage usage, {String? address}) async =>
      (await usagesFor(address: address)).contains(usage);

  /// 打开 / 关闭某个用途。
  ///
  /// 关闭只是「不再用这份凭据」，凭据本身留着，所以不需要密码：
  /// 少用一道便捷验证不会降低安全性，用户随时可以再打开。
  Future<void> setUsage(CredentialUsage usage, bool enabled, {String? address}) async {
    final target = address ?? currentAddress;
    if (target == null) return;
    final current = await usagesFor(address: target);
    if (enabled) {
      current.add(usage);
    } else {
      current.remove(usage);
    }
    await _writeUsages(target, current);
    notifyListeners();
  }

  Future<void> _writeUsages(String address, Set<CredentialUsage> usages) async {
    final ordered = CredentialUsage.values.where(usages.contains).map((e) => e.name).join(',');
    await _bioStore.write(key: _usageKey(address), value: ordered);
  }

  Future<bool> _hasPrimaryCredential(String address) async {
    for (final key in [_bioKey(address), _patKey(address), _pathKey(address)]) {
      final value = await _bioStore.read(key: key);
      if (value != null && value.isNotEmpty) return true;
    }
    return false;
  }

  Future<bool> _hasLegacySignCredential(String address) async {
    for (final key in [
      _legacySignBioKey(address),
      _legacySignPatKey(address),
      _legacySignPathKey(address),
    ]) {
      final value = await _bioStore.read(key: key);
      if (value != null && value.isNotEmpty) return true;
    }
    return false;
  }

  /// 清掉一个钱包的全部快捷凭据（含硬件密钥与用途标记）。
  Future<void> _clearAllCredentials(String address) async {
    await _bioStore.delete(key: _bioKey(address));
    await _bioStore.delete(key: _patKey(address));
    await _bioStore.delete(key: _pathKey(address));
    await _bioStore.delete(key: _legacySignBioKey(address));
    await _bioStore.delete(key: _legacySignPatKey(address));
    await _bioStore.delete(key: _legacySignPathKey(address));
    await _bioStore.delete(key: _usageKey(address));
    await BiometricVault.delete(_bioId(address));
    await BiometricVault.delete(_legacySignBioId(address));
  }

  /// 指纹凭据已被系统作废的地址集合（典型原因：用户新录了一枚指纹）。
  ///
  /// **必须按地址记，不能用一个布尔**：A 钱包换了指纹被作废，B 钱包的指纹
  /// 是好的，全局标记会让 B 钱包在用户取消指纹时也弹「指纹已失效」。
  final Set<String> _bioInvalidAddresses = <String>{};

  /// 当前钱包的指纹凭据是否已被系统作废。
  ///
  /// 置位后解锁页要明确告诉用户「换密码解锁」，而不是让系统框反复弹、
  /// 每次都失败。重新开启指纹会清掉它。
  bool get biometricCredentialInvalid => isBiometricInvalid();

  /// 指定地址的指纹凭据是否已被系统作废（多签成员钱包也能查）。
  bool isBiometricInvalid([String? address]) {
    final target = address ?? currentAddress;
    return target != null && _bioInvalidAddresses.contains(target);
  }

  /// 当前钱包的指纹凭据是否仍是明文托管的旧格式（设置页用来提示升级）。
  bool biometricLegacy = false;
  bool autoHideRiskTokens = true;

  /// 行情配色：true = 红涨绿跌（中国大陆习惯），false = 绿涨红跌（欧美习惯）。
  bool redUp = true;

  /// 每个地址（按网络隔离）的资产缓存 + 更新时间（切换钱包立即展示旧数据，再静默更新）
  /// 键必须包含网络：否则切到 testnet 后仍会展示 mainnet 的余额。
  final Map<String, WalletOverview> overviewCache = {};
  final Map<String, DateTime> overviewCacheTime = {};
  final Set<String> hiddenTokens = {};

  /// 用户显式点过「显示」的代币：优先于自动隐藏规则。
  final Set<String> shownTokens = {};

  /// 代币可见性版本号。
  ///
  /// 每次隐藏 / 显示代币就 +1。
  ///
  /// 为什么需要它：首页的代币列表是按 `isTokenHidden` 过滤的，
  /// 但 controller 的 `notifyListeners` 之前只用来触发「地址/网络变了要重载」，
  /// 隐藏代币之后首页**不会重建** —— 用户点了隐藏，列表里那个币还在。
  /// 页面通过比较这个版本号就知道「可见性变了，需要 setState」。
  int tokenVisibilityRevision = 0;

  /// **代币集合**版本号。
  ///
  /// 每次添加 / 删除自定义代币就 +1。
  ///
  /// 为什么需要它（和可见性版本号是两回事）：
  /// 用户反馈「添加代币添加后没有显示」——
  /// `addCustomToken` 调了 `notifyListeners()`，但首页只在
  /// 「地址变了 / 网络变了 / 可见性变了」时才 `setState`。
  /// 添加自定义代币时这三样都没变 → 首页**不重建** →
  /// 刚添加的币在列表里看不到（要下拉刷新才出来）。
  ///
  /// 页面通过比较这个版本号就知道「代币集合变了，需要 setState」。
  int tokenRegistryRevision = 0;

  /// 资产缓存键：地址 + 网络。
  String cacheKeyFor(String address, [String? net]) => '$address@${net ?? network}';

  /// 转账留言：digest -> memo（本地备注，跟随钱包展示在交易详情）。
  final Map<String, String> _memos = {};

  /// 最近一笔带留言的转账里，链上附加失败的原因（null = 成功/没写留言）。
  ///
  /// 留言没上去时钱照样转出去了，用户必须知道「这句话只存在本机」，
  /// 否则他会以为对方能在区块浏览器里看到。
  String? lastNoteError;

  /// 留言按钱包地址隔离：同一笔交易在不同钱包下的备注互不相同。
  String _memoKey(String digest) => '${currentAddress ?? 'global'}::$digest';

  bool get watchOnly => watchAddress != null && currentAddress == watchAddress;
  bool get isMultisigActive => activeMultisigAddress != null && currentAddress == activeMultisigAddress;
  String? get address => currentAddress;
  bool get hasWallet => wallets.isNotEmpty;
  MultisigAccount? get activeMultisig {
    if (activeMultisigAddress == null) return null;
    for (final account in multisigAccounts) {
      if (account.address == activeMultisigAddress) return account;
    }
    return null;
  }

  Future<void> initialize() async {
    final preferences = await SharedPreferences.getInstance();
    // 必须在这里赋值：_loadOverviewCache 依赖 _prefs，否则启动时读缓存会抛
    // "Null check operator used on a null value"，导致缓存静默失效（每次都转圈）。
    _prefs = preferences;
    themeMode = preferences.getString('theme') == 'light' ? ThemeMode.light : ThemeMode.dark;
    final language = preferences.getString('language');
    locale = Locale(language == 'en' ? 'en' : 'zh');
    // 网络值必须做白名单校验：历史脏数据会让设置页 DropdownButton 断言崩溃。
    final storedNetwork = preferences.getString('network');
    network = {'mainnet', 'testnet', 'devnet'}.contains(storedNetwork) ? storedNetwork! : 'mainnet';
    watchAddress = preferences.getString('watch_address');
    activeMultisigAddress = preferences.getString('active_multisig');
    autoHideRiskTokens = preferences.getBool('auto_hide_risk') ?? true;
    redUp = preferences.getBool('red_up') ?? true;
    hiddenTokens.addAll(
      (preferences.getStringList('hidden_tokens') ?? [])
          .map(normalizeCoinType),
    );
    shownTokens.addAll(
      (preferences.getStringList('shown_tokens') ?? [])
          .map(normalizeCoinType),
    );
    _loadMemos(preferences);
    wallets = await _store.list();
    multisigAccounts = await MultisigService.instance.list();
    _loadOverviewCache();
    _loadCustomTokens(preferences);
    currentAddress = preferences.getString('current_address');
    if (currentAddress == null && wallets.isNotEmpty) currentAddress = wallets.first.address;
    if (currentAddress == null && watchAddress != null) currentAddress = watchAddress;
    // 旧版本（<=3.2.8）图案哈希为全局单 key，迁移到当前钱包地址下；
    // 全局 bio/pattern 开关不再使用（解锁一律按地址凭据判定）。
    final legacyHash = preferences.getString('pattern_hash');
    if (legacyHash != null && currentAddress != null) {
      final existing = await _bioStore.read(key: 'path_$currentAddress');
      if (existing == null) {
        await _bioStore.write(key: 'path_$currentAddress', value: legacyHash);
      }
    }
    await preferences.remove('pattern_hash');
    await preferences.remove('pattern_enabled');
    await preferences.remove('biometric_enabled');
    biometricEnabled = false;
    patternEnabled = false;
    patternHash = null;
    // 当前地址可能已经失效：钱包在本机被删、多签被移除、观察地址被清掉。
    // 以前这里不校验，启动后 stage 会落到 ready，主页对着一个不存在的
    // 账户显示 0 余额、点什么都报错 —— 用户看到的就是「一进 APP 就坏了」。
    //
    // 只在**确实还有别的账户**时才替换：找不到任何候选就保持原样，
    // 宁可让用户看到一条明确的错误，也不能因为一次读取失败就把人踢回引导页。
    final isWalletAddress = wallets.any((w) => w.address == currentAddress);
    final isMultisigAddress = multisigAccounts.any((a) => a.address == currentAddress);
    final isWatchAddress = currentAddress != null && currentAddress == watchAddress;
    if (currentAddress != null && !isWalletAddress && !isMultisigAddress && !isWatchAddress) {
      if (wallets.isNotEmpty) {
        currentAddress = wallets.first.address;
      } else if (multisigAccounts.isNotEmpty) {
        currentAddress = multisigAccounts.first.address;
      } else if (watchAddress != null) {
        currentAddress = watchAddress;
      }
    }
    if (activeMultisigAddress != null &&
        !multisigAccounts.any((a) => a.address == activeMultisigAddress)) {
      activeMultisigAddress = currentAddress != null &&
              multisigAccounts.any((a) => a.address == currentAddress)
          ? currentAddress
          : null;
    }
    final current = _currentRecord;
    if (currentAddress != null) {
      stage = current != null ? AppStage.locked : AppStage.ready;
    }
  }

  /// 当前账户的显示名。
  ///
  /// 用户自定义的名字（钱包记录 / 多签记录）原样展示；
  /// 「我的钱包」「观察钱包」这类系统默认名按当前语言渲染。
  String get accountName {
    if (watchOnly) return AppLocalizations.tOf('wallet.watchWallet');
    final record = _currentRecord;
    if (record != null) return record.name;
    final multisig = activeMultisig;
    if (multisig != null) return multisig.name;
    return AppLocalizations.tOf('wallet.myWallet');
  }

  void _loadMemos(SharedPreferences preferences) {
    try {
      for (final raw in preferences.getStringList('tx_memos') ?? []) {
        final item = jsonDecode(raw) as Map<String, dynamic>;
        final digest = item['d'] as String?;
        final memo = item['m'] as String?;
        if (digest != null && memo != null && memo.isNotEmpty) _memos[digest] = memo;
      }
    } catch (_) {
      // 忽略损坏记录
    }
  }

  /// 保存/更新留言（同一 digest 覆盖）。
  Future<void> saveMemo(String digest, String memo) async {
    if (digest.isEmpty || memo.trim().isEmpty) return;
    _memos[_memoKey(digest)] = memo.trim();
    await _persistMemos();
    // 与 updateMemo / deleteMemo 保持一致：写盘后要通知界面刷新。
    notifyListeners();
  }

  /// 修改已有留言：内容为空则视为删除。
  Future<void> updateMemo(String digest, String memo) async {
    final key = _memoKey(digest);
    if (memo.trim().isEmpty) {
      _memos.remove(key);
    } else {
      _memos[key] = memo.trim();
    }
    await _persistMemos();
    notifyListeners();
  }

  /// 删除留言。
  Future<void> deleteMemo(String digest) async {
    _memos.remove(_memoKey(digest));
    await _persistMemos();
    notifyListeners();
  }

  Future<void> _persistMemos() async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList(
      'tx_memos',
      _memos.entries.map((e) => jsonEncode({'d': e.key, 'm': e.value})).toList(),
    );
  }

  String? memoFor(String digest) => _memos[_memoKey(digest)];

  // ---------- 自定义代币 ----------
  /// 从本地持久化恢复自定义代币到运行时注册表。
  void _loadCustomTokens(SharedPreferences preferences) {
    try {
      var restored = 0;
      for (final raw in preferences.getStringList('custom_tokens') ?? []) {
        final item = jsonDecode(raw) as Map<String, dynamic>;
        final coinType = item['t'] as String?;
        final symbol = item['s'] as String?;
        if (coinType == null || symbol == null) continue;
        TokenRegistry.registerCustom(
          coinType,
          TokenMeta(
            symbol: symbol,
            decimals: item['d'] as int?,
            iconUrl: item['i'] as String?,
          ),
        );
        restored++;
      }
      // 恢复出来的代币也算「集合变了」——
      // 否则启动时首页拿到的版本号与 controller 的一致，
      // 页面不会 setState，自定义代币就显示不出来。
      if (restored > 0) tokenRegistryRevision++;
    } catch (_) {
      // 忽略损坏记录
    }
  }

  /// 添加自定义代币：注册 + 持久化。
  Future<void> addCustomToken(String coinType, TokenMeta meta) async {
    TokenRegistry.registerCustom(coinType, meta);
    final preferences = await SharedPreferences.getInstance();
    final normalized = normalizeCoinType(coinType);
    // 去重：同一个 coinType 只保留一条记录。
    // 之前是直接 `list.add`，重复添加会在持久化里堆多条，
    // 恢复时又注册多次，列表里出现重复行。
    final list = (preferences.getStringList('custom_tokens') ?? [])
        .where((raw) {
          try {
            final item = jsonDecode(raw) as Map<String, dynamic>;
            return normalizeCoinType(item['t'] as String? ?? '') != normalized;
          } catch (_) {
            return true;
          }
        })
        .toList();
    list.add(jsonEncode({
      't': normalized,
      's': meta.symbol,
      'd': meta.decimals,
      'i': meta.iconUrl,
    }));
    await preferences.setStringList('custom_tokens', list);
    // ⚠️ 集合变了 —— 首页要重建，否则刚添加的代币在列表里看不到
    // （用户反馈「添加代币添加后没有显示」）。
    tokenRegistryRevision++;
    notifyListeners();
  }

  Future<void> removeCustomToken(String coinType) async {
    TokenRegistry.unregisterCustom(coinType);
    final preferences = await SharedPreferences.getInstance();
    final normalized = normalizeCoinType(coinType);
    final list = (preferences.getStringList('custom_tokens') ?? [])
        .where((raw) {
          try {
            return normalizeCoinType((jsonDecode(raw) as Map<String, dynamic>)['t'] as String) != normalized;
          } catch (_) {
            return true;
          }
        })
        .toList();
    await preferences.setStringList('custom_tokens', list);
    // 同上：删除也要让首页重建。
    tokenRegistryRevision++;
    notifyListeners();
  }

  void _loadOverviewCache() {
    try {
      final raw = _cachePrefs.getString('overview_cache');
      if (raw == null) return;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      for (final entry in map.entries) {
        final value = entry.value as Map<String, dynamic>;
        overviewCache[entry.key] = WalletOverview.fromJson((value['data'] as Map).cast<String, dynamic>());
        overviewCacheTime[entry.key] = DateTime.tryParse(value['time'] as String? ?? '') ?? DateTime.now();
      }
    } catch (_) {
      // 缓存损坏直接忽略，重新拉取即可
    }
  }

  SharedPreferences get _cachePrefs => _prefs!;
  SharedPreferences? _prefs;

  /// 写入资产缓存（按地址 + 网络隔离）。
  Future<void> cacheOverview(String address, WalletOverview overview, {String? net}) async {
    final key = cacheKeyFor(address, net);
    overviewCache[key] = overview;
    overviewCacheTime[key] = DateTime.now();
    _prefs ??= await SharedPreferences.getInstance();
    final map = <String, dynamic>{};
    for (final entry in overviewCache.entries) {
      map[entry.key] = {
        'data': entry.value.toJson(),
        'time': overviewCacheTime[entry.key]!.toIso8601String(),
      };
    }
    await _prefs!.setString('overview_cache', jsonEncode(map));
  }

  /// 读取某地址在当前网络的缓存资产。
  WalletOverview? cachedOverviewFor(String address, [String? net]) =>
      overviewCache[cacheKeyFor(address, net)];

  /// 给其它页面用的「确保有一份余额」。
  ///
  /// 兑换页的代币选择器要按「我持有的」分组，但它只能读缓存 ——
  /// 冷启动直接进兑换页时缓存还是空的，于是分组整个不出现，
  /// 用户看到的就是「我有余额的币为什么不靠前、余额也不显示」。
  ///
  /// 有缓存就立刻返回，没有（或超过 [maxAge]）才真正发一次请求。
  Future<WalletOverview?> ensureOverview({
    Duration maxAge = const Duration(minutes: 2),
  }) async {
    final address = this.address;
    if (address == null) return null;
    final net = network;
    final cached = cachedOverviewFor(address, net);
    final time = cachedTimeFor(address, net);
    if (cached != null &&
        time != null &&
        DateTime.now().difference(time) < maxAge) {
      return cached;
    }
    try {
      final fresh = await SuiApi.instance.walletOverview(address, network: net);
      await cacheOverview(address, fresh, net: net);
      return fresh;
    } catch (_) {
      // 网络失败就把手上那份旧缓存给出去，总比空列表强。
      return cached;
    }
  }

  DateTime? cachedTimeFor(String address, [String? net]) =>
      overviewCacheTime[cacheKeyFor(address, net)];

  /// 切换网络时清空所有资产缓存：不同网络的余额语义完全不同，
  /// 保留旧值会让用户误以为资产没有变化。
  void clearOverviewCache() {
    overviewCache.clear();
    overviewCacheTime.clear();
    _prefs?.remove('overview_cache');
  }

  WalletRecord? get _currentRecord {
    for (final record in wallets) {
      if (record.address == currentAddress) return record;
    }
    return null;
  }

  /// 生成一个未被占用的默认钱包名：Mizu 1、Mizu 2……
  ///
  /// 之前所有新钱包都叫「我的钱包」，多钱包用户在切换列表里根本分不清谁是谁。
  String suggestWalletName() {
    final taken = wallets.map((w) => w.name.trim()).toSet();
    // 观察钱包、多签地址也算占用，避免出现两个同名条目。
    for (var i = 1; i < 10000; i++) {
      final candidate = 'Mizu $i';
      if (!taken.contains(candidate)) return candidate;
    }
    return 'Mizu ${DateTime.now().millisecondsSinceEpoch % 10000}';
  }

  /// 名字全局唯一：重名会让用户在「删除钱包」「切换钱包」时选错，
  /// 这是真实资产风险，必须拦住。
  bool isNameTaken(String name, {String? exceptAddress}) {
    final target = name.trim().toLowerCase();
    if (target.isEmpty) return false;
    for (final wallet in wallets) {
      if (wallet.address == exceptAddress) continue;
      if (wallet.name.trim().toLowerCase() == target) return true;
    }
    return false;
  }

  Future<String> createWallet({
    required String mnemonic,
    required String password,
    String? name,
  }) async {
    if (!bip39.validateMnemonic(mnemonic)) {
      throw const VaultException('error.mnemonicInvalid');
    }
    final dynamic account = SuiAccount.fromMnemonics(mnemonic, SignatureScheme.Ed25519);
    final address = account.getAddress() as String;

    // 同一个助记词再次导入 = 同一个地址。此时**不能**只覆盖 vault：
    // 上一份指纹 / 图案凭据里封的是旧密码，留着它，用户按指纹解锁只会
    // 得到「密码错误」（新 vault 用新密码加密，旧凭据解不出来）。
    WalletRecord? existing;
    for (final wallet in wallets) {
      if (wallet.address == address) existing = wallet;
    }
    // 重名只会让用户在切换列表里选错人；同一个地址必须沿用原来的名字。
    final resolvedName = existing?.name ?? _resolveName(name);
    var passwordUnchanged = true;
    if (existing != null) {
      try {
        await compute(_decryptVault, {'payload': existing.payload, 'password': password});
      } catch (_) {
        passwordUnchanged = false;
      }
      if (!passwordUnchanged) {
        // 密码变了：旧的密码本体已经打不开 vault，所有封着旧密码的
        // 快捷凭据（图案 / 指纹）连带硬件密钥一起作废。
        await _clearAllCredentials(address);
        _bioInvalidAddresses.remove(address);
      }
    }
    final record = WalletRecord(
      address: address,
      name: resolvedName,
      createdAt: existing?.createdAt ?? DateTime.now().toIso8601String(),
      payload: await compute(_encryptVault, {'mnemonic': mnemonic, 'password': password}),
    );
    await _store.save(record);
    wallets = await _store.list();
    currentAddress = address;
    watchAddress = null;
    activeMultisigAddress = null;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('current_address', address);
    await preferences.remove('watch_address');
    await preferences.remove('active_multisig');
    notifyListeners();
    return mnemonic;
  }

  /// 把引导期的 pending 凭据迁移到指定地址的地址键，并清理 pending 键。
  ///
  /// 引导流程的顺序是：创建钱包 → 安全设置（指纹 / 图案）→ 完成。
  /// 安全设置发生在钱包已落盘之后，因此迁移必须放在安全设置之后的
  /// [finishSetup]；早期版本把迁移写在 createWallet 里，导致安全设置
  /// 写入的 pending 凭据永远不被迁移，指纹 / 图案解锁形同虚设，
  /// 且明文密码长期滞留在安全存储中。
  Future<void> _migratePendingCredentials(String address) async {
    // 2026-11-08：不再用「pending 密码存在」当迁移的总开关。
    //
    // 图案路径现在根本不写 pending 明文密码（密码已被图案密钥封存），
    // 用旧门槛会让「只设了图案」的用户永远迁移不到 pat_$address ——
    // 表现就是图案开关凭空消失。
    final pending = await _bioStore.read(key: _pendingUnlockKey);
    final pendingBio = await _bioStore.read(key: _pendingBioKey);
    final pendingPattern = await _bioStore.read(key: _pendingPatternHashKey);
    final pendingAddress = await _bioStore.read(key: _pendingAddressKey);
    // 引导期开的指纹 / 图案是给「当时那个地址」封的。用户中途返回、
    // 改而导入另一个钱包时，把这个地址的凭据搬过去只会得到一份永远解不开的
    // 数据（指纹弹框后报密钥失效、图案画对了却说密码错误）。
    // 旧版本没有记录地址，pendingAddress 为 null 时按原逻辑迁移。
    final belongsToOther = pendingAddress != null &&
        pendingAddress.isNotEmpty &&
        pendingAddress != address;
    if (belongsToOther) {
      await _bioStore.delete(key: _pendingUnlockKey);
      await _bioStore.delete(key: _pendingBioKey);
      await _bioStore.delete(key: _pendingPatternHashKey);
      await _bioStore.delete(key: _pendingPatternSealKey);
      await _bioStore.delete(key: _pendingAddressKey);
      return;
    }
    if (pendingBio == '1' && pending != null && pending.isNotEmpty) {
      // 旧版本在这里同时往 pat_ 塞了一份密码（生物识别 / 图案互斥，
      // 那份数据没有任何用处，却让图案那条路多了一份明文）。
      // 现在只搬 bio_：pending 值本身就是密文时，密文可以直接搬 ——
      // 密钥 id 就是钱包地址，引导期和正式期是同一个。
      await _bioStore.write(key: 'bio_$address', value: pending);
    }
    if (pendingPattern != null && pendingPattern.isNotEmpty) {
      await _bioStore.write(key: 'path_$address', value: pendingPattern);
      final pendingSeal = await _bioStore.read(key: _pendingPatternSealKey);
      if (pendingSeal != null && pendingSeal.isNotEmpty) {
        await _bioStore.write(key: 'pat_$address', value: pendingSeal);
      } else if (pending != null && pending.isNotEmpty && !pending.startsWith(_sealedPrefix)) {
        // 极旧路径兜底：只有 pending 确实是明文密码时才能这样搬。
        // 若它是指纹的硬件密文，搬进 pat_ 只会让图案永远解不开。
        await _bioStore.write(key: 'pat_$address', value: pending);
      }
    }
    await _bioStore.delete(key: _pendingUnlockKey);
    await _bioStore.delete(key: _pendingBioKey);
    await _bioStore.delete(key: _pendingPatternHashKey);
    await _bioStore.delete(key: _pendingPatternSealKey);
    await _bioStore.delete(key: _pendingAddressKey);
  }

  Future<void> finishSetup() async {
    // 引导期设置的安全凭据此刻才迁移到当前地址（此时地址已确定）。
    final address = currentAddress;
    if (address != null && address.isNotEmpty) {
      await _migratePendingCredentials(address);
    }
    stage = AppStage.ready;
    notifyListeners();
  }

  void startOnboarding() {
    stage = AppStage.onboarding;
    notifyListeners();
  }

  /// 从引导流程返回：已有钱包时回到钱包，否则停留在引导入口。
  ///
  /// 若已在安全设置步骤启用了指纹 / 图案，凭据托管在 pending 键下；
  /// 此处钱包已落盘，需迁移到当前地址，否则残留的 pending 会串到下一个钱包。
  Future<void> cancelSetup() async {
    final address = currentAddress;
    if (address != null && address.isNotEmpty) {
      await _migratePendingCredentials(address);
    }
    stage = wallets.isNotEmpty ? AppStage.ready : AppStage.onboarding;
    notifyListeners();
  }

  Future<void> unlock(String password) async {
    final record = _currentRecord;
    if (record == null) {
      stage = AppStage.ready;
      notifyListeners();
      return;
    }
    await compute(_decryptVault, {'payload': record.payload, 'password': password});
    // 2026-11-08：这里原来会把密码**明文**回写到 bio_ / pat_。
    //
    // 现在两者都是密文（Keystore 绑定密钥 / 图案派生密钥），无条件回写
    // 等于每次解锁都把刚做好的封装拆掉，退回「密码明文躺在存储里」。
    // 因此改成只读地刷新标记，绝不写入任何凭据。
    await _refreshCredentialFlags();
    stage = AppStage.ready;
    notifyListeners();
  }

  /// 当前（或指定）钱包是否已录入指纹：以该地址的托管凭据是否存在为准。
  Future<bool> hasBiometricCredential({String? address}) async {
    final target = address ?? currentAddress;
    if (target == null) return false;
    for (final key in [_bioKey(target), _legacySignBioKey(target)]) {
      final value = await _bioStore.read(key: key);
      if (value != null && value.isNotEmpty) return true;
    }
    return false;
  }

  /// 当前（或指定）钱包是否已设置图案。
  ///
  /// 以封存凭据（pat_）是否存在为准：新格式只有它，旧格式才有 path_ 哈希。
  Future<bool> hasPatternCredential({String? address}) async {
    final target = address ?? currentAddress;
    if (target == null) return false;
    for (final key in [
      _patKey(target),
      _pathKey(target),
      _legacySignPatKey(target),
      _legacySignPathKey(target),
    ]) {
      final value = await _bioStore.read(key: key);
      if (value != null && value.isNotEmpty) return true;
    }
    return false;
  }

  /// 这个钱包已录入的快捷凭据，按「指纹 > 图案」排列（不含密码）。
  ///
  /// 解锁页和签名网关拿它做回落：指纹被取消 / 被系统作废时退到图案，
  /// 而不是直接掉回密码输入框。
  Future<List<CredentialKind>> shortcutsFor({String? address}) async {
    final result = <CredentialKind>[];
    if (await hasBiometricCredential(address: address)) result.add(CredentialKind.biometric);
    if (await hasPatternCredential(address: address)) result.add(CredentialKind.pattern);
    return result;
  }

  /// 这个用途该问什么。
  ///
  /// 先看用户有没有把「这个操作」交给快捷凭据；没开就老实用密码。
  /// 开了则按便利程度取最高一档：指纹 > 图案 > 密码。
  Future<CredentialKind> methodFor(CredentialUsage usage, [String? address]) async {
    if (!await isUsageEnabled(usage, address: address)) return CredentialKind.password;
    final shortcuts = await shortcutsFor(address: address);
    if (shortcuts.contains(CredentialKind.biometric)) return CredentialKind.biometric;
    if (shortcuts.contains(CredentialKind.pattern)) return CredentialKind.pattern;
    return CredentialKind.password;
  }

  /// 当前钱包的指纹凭据是否还是「明文托管」的旧格式。
  ///
  /// 设置页据此显示一行「可升级」，而不是在解锁过程中偷偷弹一次指纹框
  /// —— 用户刚输完密码就被要求按手指，只会以为出 bug 了。
  Future<bool> biometricNeedsUpgrade({String? address}) async {
    final target = address ?? currentAddress;
    if (target == null) return false;
    final value = await _bioStore.read(key: _bioKey(target)) ??
        await _bioStore.read(key: _legacySignBioKey(target));
    return value != null && value.isNotEmpty && !value.startsWith(_sealedPrefix);
  }

  /// 只读刷新「旧格式 / 已失效」标记，不写任何凭据。
  Future<void> _refreshCredentialFlags() async {
    final target = currentAddress;
    if (target == null) {
      biometricLegacy = false;
      return;
    }
    final value = await _bioStore.read(key: _bioKey(target));
    biometricLegacy = value != null && value.isNotEmpty && !value.startsWith(_sealedPrefix);
    // 密封格式存在 = 硬件密钥这条路是通的，之前的"失效"判断可以撤销
    // （用户可能已经在设置里重新开过一次）。同理只针对这个地址。
    if (value != null && value.startsWith(_sealedPrefix)) {
      _bioInvalidAddresses.remove(target);
    }
    notifyListeners();
  }

  /// 引导流程重进时恢复安全设置页的开关展示（pending 键是否存在）。
  Future<void> restoreOnboardingSecurityFlags() async {
    final bio = await _bioStore.read(key: _pendingBioKey);
    final pattern = await _bioStore.read(key: _pendingPatternHashKey);
    biometricEnabled = bio == '1';
    patternEnabled = pattern != null && pattern.isNotEmpty;
    notifyListeners();
  }

  /// 生物识别解锁：拿到当前钱包托管的解锁密码。
  ///
  /// 两种存储格式：
  /// - **密文**（`keystore1$…`）：交给 [BiometricVault.open]，由系统
  ///   BiometricPrompt 带 CryptoObject 解封 —— 认证与解密是同一次硬件操作，
  ///   中途拿不到任何明文；
  /// - **明文**（旧格式）：先过一道 local_auth 再返回，并在下次开启时升级。
  ///
  /// 返回 null 一律意味着「这次没拿到密码」，调用方切回密码输入即可。
  /// 密码解锁这条权威路径与本方法完全无关 —— 这里坏掉不会让钱包打不开。
  /// 解锁：用指纹凭据换回支付密码。
  ///
  /// 密码解锁这条权威路径与本方法无关 —— 这里坏掉不会让钱包打不开。
  Future<String?> biometricUnlockPassword([String? address]) => _biometricPassword(address);

  /// 签名确认：同一份指纹凭据换回密码。
  ///
  /// 与解锁共用一份密文 —— 这就是「录一次指纹，两处都能用」。
  /// 是否允许指纹签名由「签名」这个用途开关决定，见 [methodFor]。
  Future<String?> biometricSignPassword([String? address]) => _biometricPassword(address);

  Future<String?> _biometricPassword([String? address]) async {
    final target = address ?? currentAddress;
    if (target == null) return null;
    // 主键是唯一写入口。4.9.3 的旧签名槽只读兼容：那份密文的 Keystore
    // 别名是 `地址@sign`，搬到主键就解不开了，所以就地解一次。
    var key = _bioKey(target);
    var id = _bioId(target);
    var stored = await _bioStore.read(key: key);
    if (stored == null || stored.isEmpty) {
      key = _legacySignBioKey(target);
      id = _legacySignBioId(target);
      stored = await _bioStore.read(key: key);
    }
    if (stored == null || stored.isEmpty) return null;

    if (stored.startsWith(_sealedPrefix)) {
      final result = await BiometricVault.open(
        id: id,
        sealed: stored.substring(_sealedPrefix.length),
        title: AppLocalizations.tOf('bio.promptTitle'),
        subtitle: AppLocalizations.tOf('bio.promptSubtitle'),
      );
      if (result.isOk) return result.value;
      if (result.status == BioVaultStatus.keyInvalid ||
          result.status == BioVaultStatus.keyMissing) {
        // 密钥随「新录入指纹」被系统永久作废：密文再也解不开。
        // 清掉它，避免下次解锁还在弹一个必然失败的认证框。
        // 只标记这一个地址，别的钱包的指纹不受影响。
        _bioInvalidAddresses.add(target);
        await _bioStore.delete(key: key);
        await BiometricVault.delete(id);
        notifyListeners();
      }
      return null;
    }

    // 旧格式（明文）。仍然是「校验后取明文」，但至少不会在没认证的情况下泄露；
    // 下次用户重新开启指纹时会换成密文。
    final ok = await BiometricService.instance.authenticate(
      AppLocalizations.tOf('bio.reason'),
    );
    return ok ? stored : null;
  }

  /// 删除当前钱包的指纹凭据（含硬件密钥）。调用方必须先验过密码。
  Future<void> removeBiometric({String? address}) async {
    final target = address ?? currentAddress;
    if (target == null) return;
    await _bioStore.delete(key: _bioKey(target));
    await _bioStore.delete(key: _legacySignBioKey(target));
    await BiometricVault.delete(_bioId(target));
    await BiometricVault.delete(_legacySignBioId(target));
    _bioInvalidAddresses.remove(target);
    biometricLegacy = false;
    // 删掉凭据后用途开关没有意义，一起清掉，避免「开关开着但没凭据」。
    await _pruneUsages(target);
    notifyListeners();
  }

  /// 删掉凭据后，把仍然开着、却已经没有任何凭据可用的用途关掉。
  Future<void> _pruneUsages(String address) async {
    final remaining = await shortcutsFor(address: address);
    if (remaining.isNotEmpty) return;
    await _bioStore.delete(key: _usageKey(address));
  }

  /// 开启生物识别时调用：把密码交给「必须过指纹」的硬件密钥托管。
  ///
  /// [verify] 为 true 时先校验密码（设置页使用）；引导流程刚设完密码，传 false 免二次派生。
  ///
  /// 与图案**不互斥**：指纹是首选、图案是兜底，两者共存才能在指纹被系统
  /// 作废（换了一枚手指）时还有路可走。引导期一律写 pending，不污染地址键。
  ///
  /// 返回 false 表示**用户在系统弹窗里取消了**，此时什么都没写 ——
  /// 调用方必须复位界面，否则会显示「已开启」但实际没有凭据。
  Future<bool> enableBiometricWithPassword(
    String password, {
    bool verify = true,
  }) async {
    final onboarding = stage == AppStage.onboarding || _currentRecord == null;
    // 硬件能力查询与 PBKDF2 互不依赖，并行做：串行只是白等一个通道往返。
    final hardware = BiometricVault.supported();
    if (!onboarding && verify) {
      await compute(_decryptVault, {'payload': _currentRecord!.payload, 'password': password});
    }

    // 1) 首选：用硬件密钥加密。这一步会弹一次系统生物识别 ——
    //    「把密码交给 Keystore」必须由本人当场授权，跳过它就没有意义。
    //    只弹这一次：一份密文同时供解锁和签名使用。
    final target = currentAddress;
    String? sealed;
    if (target != null && await hardware) {
      final result = await BiometricVault.seal(
        id: _bioId(target),
        secret: password,
        title: AppLocalizations.tOf('bio.promptTitle'),
        subtitle: AppLocalizations.tOf('bio.promptSubtitle'),
      );
      if (result.isCancelled) return false;
      if (result.isOk && result.value != null) {
        sealed = '$_sealedPrefix${result.value}';
      }
      // 其它失败（无强生物识别 / KeyStore 异常）不阻断开启：
      // 降级成本机可用性，但会在 biometricLegacy 里如实标记，设置页可见。
    }
    final value = sealed ?? password;

    if (onboarding) {
      await _bioStore.write(key: _pendingUnlockKey, value: value);
      await _bioStore.write(key: _pendingBioKey, value: '1');
      // 记下这份密文是给哪个地址封的：引导流程中途换了钱包（返回再导入另一个），
      // 迁移时才能发现「这份凭据不属于这个地址」，而不是把它硬塞过去。
      await _bioStore.write(key: _pendingAddressKey, value: target ?? '');
      // 互斥：清掉引导期可能已设置的图案。
      await _bioStore.delete(key: _pendingPatternHashKey);
      await _bioStore.delete(key: _pendingPatternSealKey);
      patternEnabled = false;
      patternHash = null;
    } else if (target != null) {
      // 同 setPattern：先算「是不是第一份凭据」，再写密文。
      final firstCredential = (await usagesFor(address: target)).isEmpty;
      await _bioStore.write(key: _bioKey(target), value: value);
      // 旧签名槽的密文作废：它封的是同一份密码，留着只会成为第二把钥匙。
      await _bioStore.delete(key: _legacySignBioKey(target));
      _bioInvalidAddresses.remove(target);
      // 第一次录入快捷凭据：默认解锁和签名都用它 —— 用户刚按下指纹，
      // 期待的就是「以后这两处都不用输密码」。之后在设置页里关掉某一项
      // 是明确选择，这里不覆盖。
      if (firstCredential) {
        await _writeUsages(target, {...CredentialUsage.values});
      }
    }
    biometricLegacy = sealed == null;
    notifyListeners();
    return true;
  }

  /// 设置九宫格图案。
  ///
  /// 封存两样东西：支付密码，以及 **vault 主密钥**。
  /// 带上主密钥是为了让解锁只跑一次 KDF —— 否则图案解出密码后还要拿密码
  /// 再跑 21 万轮才能解开 vault，用户等的是两段加起来的和。
  Future<void> setPattern(List<int> path, String password) async {
    // v2：随机盐 + PBKDF2，仅引导期用来标记「设置过图案」。
    final hash = await hashPatternV2(path);
    final onboarding = stage == AppStage.onboarding || _currentRecord == null;
    final record = _currentRecord;
    if (!onboarding && record == null) {
      throw const VaultException('error.walletNotFound');
    }
    final String sealed;
    if (onboarding) {
      // 钱包还没创建，没有 vault 可派生主密钥，只能先封密码；
      // 首次用图案解锁后会自动升级成 seal2（见 unlockWithPattern）。
      sealed = await sealWithPattern(path, password);
    } else {
      // 一次 compute 同时完成「验证密码」与「取主密钥」。
      final key = await compute(_deriveVaultKey, {
        'payload': record!.payload,
        'password': password,
      });
      try {
        sealed = await sealBundleWithPattern(path, password, key);
      } finally {
        key.fillRange(0, key.length, 0);
      }
    }
    if (onboarding) {
      // 注意：这里**不写** _pendingUnlockKey。
      // 图案路径已经把密码封进 sealed 里了，再存一份明文只是白白增加
      // 泄露面。迁移（_migratePendingCredentials）也不再依赖它。
      await _bioStore.write(key: _pendingPatternHashKey, value: hash);
      await _bioStore.write(key: _pendingPatternSealKey, value: sealed);
      // 与指纹一样记下封存时的地址，避免中途换钱包后凭据串台。
      await _bioStore.write(key: _pendingAddressKey, value: currentAddress ?? '');
      await _bioStore.delete(key: _pendingBioKey);
      await _bioStore.delete(key: _pendingUnlockKey);
      biometricEnabled = false;
    } else {
      final target = currentAddress;
      if (target != null) {
        // 必须先算：写进 pat_ 之后 usagesFor 会把它当成「已有凭据」，
        // 推断出 unlock 用途，于是「首次录入默认两处都开」就失效了。
        final firstCredential = (await usagesFor(address: target)).isEmpty;
        await _bioStore.write(key: _patKey(target), value: sealed);
        // path_ 那套 3 万轮的哈希不再写：seal2 解不开就是图案不对，
        // 多留一个便宜 7 倍的验证器只会降低图案的爆破成本。
        await _bioStore.delete(key: _pathKey(target));
        // 旧签名槽的图案封存是自包含的（只靠图案派生密钥），可以直接搬。
        await _bioStore.delete(key: _legacySignPatKey(target));
        await _bioStore.delete(key: _legacySignPathKey(target));
        // 与指纹同规则：第一次录入快捷凭据默认两处都开。
        if (firstCredential) {
          await _writeUsages(target, {...CredentialUsage.values});
        }
      }
    }
    // 会话标记仅供引导流程 UI 使用。
    patternEnabled = true;
    patternHash = hash;
    notifyListeners();
  }

  /// 删除当前钱包的图案凭据。调用方必须先验过支付密码。
  Future<void> removePattern({String? address}) async {
    final target = address ?? currentAddress;
    patternEnabled = false;
    patternHash = null;
    await _bioStore.delete(key: _pendingPatternHashKey);
    await _bioStore.delete(key: _pendingPatternSealKey);
    await _bioStore.delete(key: _pendingAddressKey);
    if (target == null) {
      notifyListeners();
      return;
    }
    await _bioStore.delete(key: _patKey(target));
    await _bioStore.delete(key: _pathKey(target));
    await _bioStore.delete(key: _legacySignPatKey(target));
    await _bioStore.delete(key: _legacySignPathKey(target));
    // 删光了就把用途开关一并关掉，不留「开着但没凭据」的空开关。
    await _pruneUsages(target);
    notifyListeners();
  }

  /// 用图案换回支付密码（签名确认用）。
  ///
  /// 解锁走 [unlockWithPattern]：那里图案例外还带着 vault 主密钥，一次
  /// KDF 直接开锁。签名不需要解开整个钱包，只要拿回密码去签这一笔。
  /// 返回 null = 图案不对（或没配图案）。
  Future<String?> patternPassword(List<int> path, [String? address]) async {
    final target = address ?? currentAddress;
    if (target == null) return null;
    var stored = await _bioStore.read(key: _patKey(target));
    if (stored == null || stored.isEmpty) {
      // 4.9.3 的签名槽遗留：图案封存是自包含的，直接读出来用。
      stored = await _bioStore.read(key: _legacySignPatKey(target));
    }
    if (stored == null || stored.isEmpty) return null;
    if (isBundlePattern(stored)) {
      final bundle = await openBundleWithPattern(path, stored);
      return bundle?.password;
    }
    if (isSealedPattern(stored)) return openWithPattern(path, stored);
    // 极旧格式（pat_ 里是明文密码）只可能出现在解锁键，这里不认。
    return null;
  }

  /// 删掉一种快捷凭据。调用方必须先验过支付密码。
  Future<void> removeCredential(CredentialKind kind, {String? address}) async {
    switch (kind) {
      case CredentialKind.biometric:
        await removeBiometric(address: address);
      case CredentialKind.pattern:
        await removePattern(address: address);
      case CredentialKind.password:
        // 密码是根本，不在这里改。
        break;
    }
  }

  /// 图案解锁：**一次 KDF，直接解开 vault**。
  ///
  /// 返回 true = 已解锁（stage 已切到 ready）；
  /// 返回 false = 图案不对（或数据损坏），调用方按失败处理。
  ///
  /// 为什么不返回密码了：返回密码意味着解锁页还要拿它再跑一次 21 万轮
  /// PBKDF2 才能解 vault，用户看到的就是「画完冻一下 → 转圈 → 再等」。
  /// 现在图案直接解出 vault 主密钥，解密是毫秒级。
  Future<bool> unlockWithPattern(List<int> path) async {
    final record = _currentRecord;
    final target = currentAddress;
    if (record == null || target == null) return false;
    var stored = await _bioStore.read(key: _patKey(target));
    if (stored == null || stored.isEmpty) {
      // 4.9.3 只开过「签名图案」的钱包：那份封存同样能解出密码与主密钥。
      stored = await _bioStore.read(key: _legacySignPatKey(target));
    }
    if (stored == null || stored.isEmpty) return false;

    Uint8List? key;
    String? password;
    if (isBundlePattern(stored)) {
      // 新格式：一次 KDF 同时拿到密码与主密钥，GCM 解不开就是图案不对。
      final bundle = await openBundleWithPattern(path, stored);
      if (bundle == null) return false;
      password = bundle.password;
      key = bundle.vaultKey;
      if (key != null) {
        try {
          VaultCrypto.decryptWithKey(record.payload, key);
        } catch (_) {
          // 主密钥与当前 vault 对不上（改过密码 / 数据被换过）：
          // 不把它当成「图案错误」，退回密码重派生一次。
          key.fillRange(0, key.length, 0);
          key = null;
        }
      }
    } else if (isSealedPattern(stored)) {
      // 旧格式（只封了密码）：能解开说明图案对。
      password = await openWithPattern(path, stored);
      if (password == null) return false;
    } else {
      // 极旧格式：pat_ 是明文密码，path_ 是图案哈希。
      final hash = await _bioStore.read(key: _pathKey(target));
      if (hash == null || hash.isEmpty) return false;
      if (!await verifyPatternHash(path, hash)) return false;
      password = stored;
    }

    var resolved = key;
    if (resolved == null) {
      // 老数据没有主密钥：只能拿密码派生一次。
      resolved = await compute<Map<String, Object>, Uint8List>(
        _deriveVaultKey,
        {'payload': record.payload, 'password': password},
      );
      // 升级放到后台：封存本身又是一次 21 万轮，等它等于让用户多等一截。
      // 失败也无所谓，下次解锁再升。
      _upgradePatternBundle(target, path, password, Uint8List.fromList(resolved)).ignore();
    }
    resolved.fillRange(0, resolved.length, 0);
    await _refreshCredentialFlags();
    stage = AppStage.ready;
    notifyListeners();
    return true;
  }

  /// 把只有密码的旧封存升级成「密码 + 主密钥」，失败不影响本次解锁。
  Future<void> _upgradePatternBundle(
    String address,
    List<int> path,
    String password,
    Uint8List key,
  ) async {
    try {
      final sealed = await sealBundleWithPattern(path, password, Uint8List.fromList(key));
      await _bioStore.write(key: _patKey(address), value: sealed);
      await _bioStore.delete(key: _pathKey(address));
    } catch (_) {
      // 升级失败不影响本次解锁，下次再试。
    }
  }

  /// 当前会话的签名器（原生优先）。
  ///
  /// 上锁 / 切钱包时 [WalletSigner.dispose] 会让原生把私钥在内存里覆写成 0。
  WalletSigner? _activeSigner;

  void lock() {
    // 上锁 = 私钥不该再留在内存里。原生侧会 fill(0)，兜底实现会清空数组。
    // 这一步必须无条件执行：观察地址 / 多签没有本地私钥，但会话里可能
    // 还挂着上一个钱包的签名器。
    _dropSigner();
    if (_currentRecord == null) return;
    stage = AppStage.locked;
    notifyListeners();
  }

  /// 卸掉当前会话的签名器（原生侧把私钥覆写成 0）。
  ///
  /// 换钱包 / 切多签 / 删钱包 / 转观察地址都必须调用：否则旧钱包的私钥
  /// 还留在原生会话槽里，新钱包任何一个「以为自己在签名」的入口
  /// 都会拿旧密钥签出去 —— 那不是显示错误，是签错人的钱。
  void _dropSigner() {
    _activeSigner?.dispose();
    _activeSigner = null;
  }

  /// 供 dApp 浏览器这类「页面自己发起签名」的入口。
  ///
  /// 语义与内部 [\_signerFrom] 完全相同：密码错就抛异常，助记词不出 isolate。
  Future<WalletSigner> signerForPassword(String password) => _signerFrom(password);

  /// 用密码解 vault → 在一次性 isolate 里派生出 32 字节私钥 → 建立签名器。
  ///
  /// **这一步是「助记词不进主 isolate」的全部机制**：
  /// - 解密与 BIP39/SLIP-0010 派生都在 `compute` 的独立 isolate 里完成；
  /// - isolate 只回传 32 字节私钥，助记词字符串随 isolate 一起销毁；
  /// - 私钥交给原生后，Dart 侧那份立刻被清零。
  ///
  /// 密码错了会在这里抛 [VaultException] —— 与旧实现完全一致，
  /// 因为解密仍然是「这次操作是否被授权」的唯一依据。
  Future<WalletSigner> _signerFrom(String password) async {
    final record = _currentRecord;
    if (record == null) throw const VaultException('error.walletNotFound');
    final key = await compute(deriveKeyFromVault, {
      'payload': record.payload,
      'password': password,
    });
    final signer = await SignerService.fromKey(key, expectAddress: record.address);
    // 注意：这里**不**主动 dispose 上一把。
    //
    // 原生侧只有一个会话槽，`loadKey` 内部已经先 wipe 再写入，所以旧密钥
    // 本来就被覆盖了。主动 dispose 反而会制造竞态：用户在 dApp 里签名时
    // 又点了一次兑换，第二个签名器一建立就把第一个的密钥抹掉，第一个
    // 随后的 signTransaction 直接报 "no key loaded"。
    // 真正的清零点只有一个 —— lock()。
    _activeSigner = signer;
    return signer;
  }

  Future<String> exportMnemonic(String password) async {
    final record = _currentRecord;
    if (record == null) throw const VaultException('error.watchNoMnemonic');
    return compute(_decryptVault, {'payload': record.payload, 'password': password});
  }

  /// 高危操作（删除钱包等）前的支付密码校验。
  Future<bool> verifyPassword(String password) async {
    final record = _currentRecord;
    if (record == null) return false;
    try {
      await compute(_decryptVault, {'payload': record.payload, 'password': password});
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 用户没填名字就用默认序号名；填了但与已有钱包重名，自动补序号，
  /// 不弹错——创建流程里弹错会打断，补个后缀更顺。
  String _resolveName(String? raw) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return suggestWalletName();
    if (!isNameTaken(trimmed)) return trimmed;
    for (var i = 2; i < 10000; i++) {
      final candidate = '$trimmed $i';
      if (!isNameTaken(candidate)) return candidate;
    }
    return suggestWalletName();
  }

  /// 重命名：重名直接抛错，让 UI 提示用户换一个，而不是悄悄改成别的。
  Future<void> renameWallet(String address, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    if (isNameTaken(trimmed, exceptAddress: address)) {
      throw const VaultException('error.duplicateWalletName');
    }
    final updated = <WalletRecord>[];
    for (final record in wallets) {
      if (record.address == address) {
        final renamed = WalletRecord(
          address: record.address,
          name: trimmed,
          createdAt: record.createdAt,
          payload: record.payload,
        );
        await _store.save(renamed);
        updated.add(renamed);
      } else {
        updated.add(record);
      }
    }
    wallets = updated;
    notifyListeners();
  }

  Future<void> watch(String value) async {
    final normalized = value.trim();
    if (!isSuiAddress(normalized)) throw const VaultException('error.invalidSuiAddress');
    final preferences = await SharedPreferences.getInstance();
    // 观察地址没有私钥，但旧钱包的私钥还挂在原生会话里同样不该留。
    _dropSigner();
    watchAddress = normalized;
    currentAddress = normalized;
    activeMultisigAddress = null;
    await preferences.setString('watch_address', normalized);
    await preferences.setString('current_address', normalized);
    await preferences.remove('active_multisig');
    stage = AppStage.ready;
    notifyListeners();
  }

  /// 切换钱包：若已是当前钱包则直接返回（不重复弹密码）。
  Future<void> switchWallet(String address) async {
    if (currentAddress == address) return;
    // 先卸签名器：切完之后任何异步收尾都不该还能用上一个钱包的私钥。
    _dropSigner();
    currentAddress = address;
    final record = _currentRecord;
    // 目标可能是多签地址：多签没有独立密码，这个标记必须跟着切，
    // 否则主页会用「我的钱包」展示一个多签地址，签名入口全部失效。
    final isMultisig = multisigAccounts.any((a) => a.address == address);
    activeMultisigAddress = isMultisig ? address : null;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('current_address', address);
    if (isMultisig) {
      await preferences.setString('active_multisig', address);
    } else {
      await preferences.remove('active_multisig');
    }
    stage = record == null ? AppStage.ready : AppStage.locked;
    notifyListeners();
  }

  Future<void> switchToMultisig(MultisigAccount account) async {
    if (currentAddress == account.address) return;
    // 账户可能已经在别处被删了：切过去只会得到一个永远签不了名的空壳。
    if (!multisigAccounts.any((a) => a.address == account.address)) {
      throw const VaultException('error.msAccountMissing');
    }
    _dropSigner();
    currentAddress = account.address;
    activeMultisigAddress = account.address;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('current_address', account.address);
    await preferences.setString('active_multisig', account.address);
    stage = AppStage.ready; // 多签无独立密码，签名时逐成员验证
    notifyListeners();
  }

  Future<void> refreshMultisig() async {
    multisigAccounts = await MultisigService.instance.list();
    notifyListeners();
  }

  Future<void> removeMultisig(String address) async {
    await MultisigService.instance.remove(address);
    multisigAccounts = await MultisigService.instance.list();
    if (currentAddress == address) {
      _dropSigner();
      final preferences = await SharedPreferences.getInstance();
      await preferences.remove('active_multisig');
      activeMultisigAddress = null;
      currentAddress = wallets.isEmpty ? null : wallets.first.address;
      if (currentAddress == null) {
        await preferences.remove('current_address');
        stage = AppStage.onboarding;
      } else {
        await preferences.setString('current_address', currentAddress!);
        stage = AppStage.locked;
      }
    }
    notifyListeners();
  }

  Future<void> deleteWallet(String address) async {
    if (currentAddress == address) _dropSigner();
    await _store.delete(address);
    // 钱包没了，绑在它地址上的硬件密钥和凭据也不该留着 ——
    // 包括 4.9.3 那两份旧签名槽密文，否则留着的是能解旧密码的残留。
    await _clearAllCredentials(address);
    wallets = await _store.list();
    // 该地址在所有网络下的缓存都要清掉。
    overviewCache.removeWhere((key, _) => key.startsWith('$address@'));
    overviewCacheTime.removeWhere((key, _) => key.startsWith('$address@'));
    _prefs?.remove('overview_cache');
    if (currentAddress == address) {
      currentAddress = wallets.isEmpty ? null : wallets.first.address;
      final preferences = await SharedPreferences.getInstance();
      if (currentAddress == null) {
        await preferences.remove('current_address');
        stage = AppStage.onboarding;
      } else {
        await preferences.setString('current_address', currentAddress!);
        stage = AppStage.locked;
      }
    }
    notifyListeners();
  }

  Future<void> setTheme(ThemeMode value) async {
    themeMode = value;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('theme', value == ThemeMode.light ? 'light' : 'dark');
    notifyListeners();
  }

  Future<void> setNetwork(String value) async {
    if (!{'mainnet', 'testnet', 'devnet'}.contains(value)) return;
    if (network == value) return;
    network = value;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('network', value);
    // 不同网络的余额/交易完全无关，必须清缓存，否则会展示上一网络的数据。
    clearOverviewCache();
    notifyListeners();
  }

  Future<void> setLanguage(String code) async {
    if (!{'zh', 'en'}.contains(code)) return;
    locale = Locale(code);
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString('language', code);
    notifyListeners();
  }

  /// 切换涨跌配色。改动后整棵树会重建（MaterialApp 重新构建 ThemeData）。
  Future<void> setRedUp(bool value) async {
    if (redUp == value) return;
    redUp = value;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool('red_up', value);
    notifyListeners();
  }

  Future<void> setAutoHideRisk(bool value) async {
    autoHideRiskTokens = value;
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool('auto_hide_risk', value);
    notifyListeners();
  }

  bool isTokenHidden(String coinType) {
    // 显式「显示」优先于自动隐藏：否则用户在风险代币页点「显示」，
    // 按钮会立刻失效（移除后又被自动隐藏规则命中），代币永远无法恢复。
    if (shownTokens.contains(coinType)) return false;
    if (hiddenTokens.contains(coinType)) return true;
    return autoHideRiskTokens && TokenRegistry.riskOf(coinType) >= 2;
  }

  /// 全部被手动隐藏的代币（coinType 列表）。
  ///
  /// ⚠️ **不能**从 `overview.balances` 里筛 —— 余额为 0 的代币
  /// （自定义添加的、余额已清零的）同样可以被隐藏。那样它就会
  /// 「从资产列表消失了，隐藏列表里也没有」—— 用户彻底找不到。
  ///
  /// 隐藏集合本身就是唯一真相源。
  List<String> get hiddenCoinTypes => hiddenTokens
      .where((t) => !shownTokens.contains(t))
      .toList(growable: false);

  /// 当前**不可见**的全部代币：手动隐藏的 + 自动隐藏高危且有余额的。
  ///
  /// 用户原话：「我隐藏了代币，那我如何找到我已隐藏的代币？」
  ///
  /// 三个来源都必须收进来，否则用户会遇到「币凭空消失」：
  /// 1. **手动隐藏** —— 包括余额为 0 的（否则彻底找不回）；
  /// 2. **自动隐藏的高危币** —— 冒名主流币也会从资产列表消失，
  ///    用户同样有权知道它去哪了；
  /// 3. 排除**显式显示**过的（用户在风险页点过「显示」就该一直可见）。
  List<String> visibleHiddenTypes(Iterable<TokenBalance> balances) {
    final result = <String>{};
    for (final type in hiddenTokens) {
      result.add(normalizeCoinType(type));
    }
    if (autoHideRiskTokens) {
      for (final balance in balances) {
        final type = normalizeCoinType(balance.coinType);
        if (TokenRegistry.riskOf(type) >= 2) result.add(type);
      }
    }
    result.removeWhere((t) => shownTokens.contains(t));
    return result.toList(growable: false);
  }

  Future<void> setTokenHidden(String coinType, bool hidden) async {
    if (hidden) {
      hiddenTokens.add(normalizeCoinType(coinType));
      shownTokens.remove(normalizeCoinType(coinType));
    } else {
      hiddenTokens.remove(normalizeCoinType(coinType));
      shownTokens.add(normalizeCoinType(coinType));
    }
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList('hidden_tokens', hiddenTokens.toList());
    await preferences.setStringList('shown_tokens', shownTokens.toList());
    // 可见性变了：首页要重建列表，总资产也要按新口径重算。
    tokenVisibilityRevision++;
    notifyListeners();
  }

  /// 把链上执行失败的原因整理成可读文案。
  ///
  /// 链上 abort 的信息藏在 ExecutionError 里，直接 toString 会把整段
  /// 协议结构打印出来，用户看不懂。这里只取 message 与指令序号。
  static String _executionError(TransactionResponse result) {
    final error = result.status.error;
    if (error == null) return AppLocalizations.tOf('error.unknownReason');
    final buffer = StringBuffer(error.message);
    if (error.command != null) {
      buffer.write(AppLocalizations.tOf('error.commandIndex', {'index': '${error.command}'}));
    }
    return buffer.toString();
  }

  SuiGrpcClient _grpcClient() => SuiGrpcClient(SuiGrpcClientOptions(
        baseUrl: switch (network) {
          'testnet' => 'fullnode.testnet.sui.io',
          'devnet' => 'fullnode.devnet.sui.io',
          _ => 'fullnode.mainnet.sui.io',
        },        port: 443,
      ));

  Future<String> sendSui({
    required String recipient,
    required BigInt amountMist,
    required String password,
    String? memo,
  }) =>
      batchSendSui(recipients: [(recipient, amountMist)], password: password, memo: memo);

  /// 批量转账：一笔 PTB 内 splitCoins 多份并分发给多个收款人。
  /// 带留言时在同一个 PTB 附加 mizu::note::note 调用，链上 emit NoteSent 事件。
  Future<String> batchSendSui({
    required List<(String, BigInt)> recipients,
    required String password,
    String? memo,
  }) async {
    if (watchOnly) throw const VaultException('error.watchCannotSend');
    if (isMultisigActive) throw const VaultException('error.msUseMultisigPage');
    if (recipients.isEmpty) throw const VaultException('error.needRecipient');
    for (final (address, amount) in recipients) {
      if (!isSuiAddress(address)) throw const VaultException('error.invalidRecipient');
      if (amount <= BigInt.zero) throw const VaultException('error.amountTooSmall');
    }
    final record = _currentRecord;
    if (record == null) throw const VaultException('error.walletNotFound');
    final signer = await _signerFrom(password);
    final address = signer.address;

    final client = _grpcClient();
    try {
      final tx = Transaction();
      tx.setSender(address);
      final amounts = recipients.map((r) => r.$2).toList();
      final coins = tx.splitCoins(tx.gas, amounts);
      for (var i = 0; i < recipients.length; i++) {
        tx.transferObjects([coins[i]], recipients[i].$1);
      }
      var memoAttached = false;
      if (memo != null && memo.trim().isNotEmpty) {
        memoAttached = await NoteModule.instance.attach(
          tx: tx,
          message: memo.trim(),
          sender: address,
          sign: signer.signTransaction,
          client: client,
          network: network,
        );
      }
      final bytes = await tx.build(BuildOptions(client: client.core));
      final signature = await signer.signTransaction(bytes);
      final result = await client.executeTransaction(
        bytes,
        [signature],
        include: const TransactionIncludeOptions(effects: true),
      );
      // 链上执行失败（余额不足 / abort 等）不会抛异常，只体现在 status 上。
      // 必须检查后再返回 digest，否则失败的交易会被当成成功上报给用户。
      if (!result.status.success) {
        throw VaultException('error.txExecFailed', {'reason': _executionError(result)});
      }
      // 只有「本来要写留言」的那笔才需要记失败原因：
      // 不带留言的转账不该继承上一笔的错误。
      lastNoteError = memo != null && memo.trim().isNotEmpty && !memoAttached
          ? NoteModule.instance.lastError
          : null;
      if (memo != null && memo.trim().isNotEmpty) {
        // 无论链上有没有附上，都先落本地：用户写的字不能因为
        // 发布模块失败就消失。详情页会用「已上链 / 本地备注」区分。
        // 本地写盘失败不能影响交易结果：交易已上链，
        // 备注写不进去只应降级，不能把已成功的交易报成失败。
        try {
          await saveMemo(result.digest, memo.trim());
        } catch (_) {}
      }
      return result.digest;
    } catch (error) {
      throw VaultException('error.txNotOnChain', {'reason': error.toString().split('\n').first});
    }
  }


  /// 执行任意 PTB（域名管理、NFT 转移等）。
  ///
  /// 与转账共用同一条链路：构建 → 签名 → 执行 → **检查 status**。
  /// 链上 abort 不会抛异常，只体现在 `status.success` 上，必须显式判断，
  /// 否则「设置解析地址失败」会被当成成功上报。
  Future<String> executeTransaction(Transaction tx, {required String password}) async {
    if (watchOnly) throw const VaultException('error.watchCannotSend');
    if (isMultisigActive) throw const VaultException('error.msUseMultisigPage');
    final record = _currentRecord;
    if (record == null) throw const VaultException('error.walletNotFound');
    final signer = await _signerFrom(password);
    tx.setSenderIfNotSet(signer.address);
    final client = _grpcClient();
    try {
      final bytes = await tx.build(BuildOptions(client: client.core));
      final signature = await signer.signTransaction(bytes);
      final result = await client.executeTransaction(
        bytes,
        [signature],
        include: const TransactionIncludeOptions(effects: true),
      );
      if (!result.status.success) {
        throw VaultException('error.txExecFailed', {'reason': _executionError(result)});
      }
      return result.digest;
    } catch (error) {
      throw VaultException('error.txNotOnChain', {'reason': error.toString().split('\n').first});
    }
  }

  /// 链上兑换的**模拟报价**结果。
  ///
  /// 直接用节点的 `simulateTransaction` 跑一遍真实 PTB，
  /// 所以展示的到手数量与真正上链的结果一致（不花钱、不上链）。
  SwapSimulation? lastSwapSimulation;

  /// 链上兑换的模拟报价。
  ///
  /// 走的是完整 PTB 模拟：找池子 → 构造 `router::swap` → 节点 dry-run。
  /// 拿不到池子 / 模拟失败都会返回 null（页面降级成网页兑换）。
  Future<SwapSimulation?> simulateSwap({
    required String fromCoinType,
    required String toCoinType,
    required BigInt amountIn,
  }) async {
    final address = this.address;
    if (address == null || amountIn <= BigInt.zero) return null;
    final hops = await _resolveSwapRoute(fromCoinType, toCoinType);
    if (hops == null || hops.isEmpty) return null;

    final client = _grpcClient();
    try {
      final tx = Transaction();
      tx.setSender(address);
      final inputCoin = await _attachInputCoin(tx, fromCoinType, amountIn);
      if (inputCoin == null) return null;

      CetusSwapBuilder.build(
        tx: tx,
        hops: hops,
        inputCoin: inputCoin,
        amountIn: amountIn,
      );
      final result = await client.simulateTransaction(
        tx,
        include: const TransactionIncludeOptions(effects: true, balanceChanges: true),
      );
      if (!result.status.success) return null;

      final output = _balanceDelta(result.balanceChanges, toCoinType);
      if (output == null || output <= BigInt.zero) return null;
      // ⚠️ gas 必须取**净消耗**，不是只有 computationCost。
      //
      // 之前这里只读 `computationCost`（实测 100,000 MIST），
      // 把 `storageCost`（13,474,800）和 `storageRebate`（9,841,016）全丢了，
      // 于是页面显示「手续费 ≈ 0.0012 SUI」，实际上链上要的预算是
      // 3,733,784 MIST（0.0037 SUI）—— 差 3 倍，必然 InsufficientGas。
      //
      // Sui 检查的口径（真网络实测，见 core/gas_estimate.dart 文档头）：
      //   net = computationCost + storageCost − storageRebate
      // 预算必须 ≥ net，差 1 MIST 都会失败。
      final used = result.effects?.gasUsed;
      final computation = BigInt.tryParse(used?.computationCost ?? '0') ?? BigInt.zero;
      final storage = BigInt.tryParse(used?.storageCost ?? '0') ?? BigInt.zero;
      final rebate = BigInt.tryParse(used?.storageRebate ?? '0') ?? BigInt.zero;
      final net = computation + storage - rebate;
      final simulation = SwapSimulation(
        amountOut: output,
        gasMist: net > BigInt.zero ? net : computation,
        poolId: hops.first.pool.id,
        poolLiquidity: hops.first.pool.liquidity,
      );
      lastSwapSimulation = simulation;
      return simulation;
    } catch (_) {
      return null;
    }
  }

  /// 发射台交易的**真实**节点干跑。
  ///
  /// 只有同时满足以下条件才会真正构造 PTB 并调用 `simulateTransaction`：
  /// - 官方 core 包已配置（[LaunchpadPolicy.isConfigured]）；
  /// - 币带有链上 Curve 对象 ID（[LaunchCoin.curveObjectId]）；
  /// - 钱包非观察模式、有地址。
  ///
  /// 任一不满足就返回 null —— 调用方必须把干跑如实标为「未执行」，
  /// **绝不**拿客户端估算值冒充节点模拟结果（那正是旧版「一堆绿勾」的来源）。
  ///
  /// PTB 的 moveCall 参数是与官方 core 包约定的 ABI：
  /// `curve::{buy,sell}<T>(&mut Curve<T>, Coin<SUI>, u64 amount, u64 min_out)`。
  /// core 包未部署时这段不会执行；部署后若 ABI 调整，只需改这一处。
  Future<LaunchSimulation?> simulateLaunchpadTrade({
    required LaunchCoin coin,
    required bool isBuy,
    required BigInt amountInMist,
    required BigInt minAmountOut,
    required int gasBudgetMist,
  }) async {
    if (!LaunchpadPolicy.isConfigured) return null;
    final curveId = coin.curveObjectId;
    if (curveId == null || curveId.isEmpty) return null;
    final sender = address;
    if (sender == null || sender.isEmpty || watchOnly) return null;

    final client = _grpcClient();
    try {
      final tx = Transaction();
      tx.setSender(sender);
      tx.setGasBudget(BigInt.from(gasBudgetMist));

      final target = LaunchpadPolicy.target(
        LaunchpadPolicy.curveModule,
        isBuy ? 'buy' : 'sell',
      );
      final inputCoin = tx.splitCoins(tx.gas, [amountInMist])[0];
      tx.moveCall(
        target,
        typeArguments: [coin.coinType],
        arguments: [
          tx.object(curveId),
          inputCoin,
          tx.pure.u64(amountInMist),
          tx.pure.u64(minAmountOut),
        ],
      );

      return await runLaunchpadDryRun(
        client: client,
        tx: tx,
        declaredTargets: <String>[target],
      );
    } catch (_) {
      return null;
    }
  }

  /// 解析兑换路由：找链上池子 + 返佣对象，定好方向。
  Future<List<CetusRouteHop>?> _resolveSwapRoute(
    String fromCoinType,
    String toCoinType,
  ) async {
    final pool = await CetusPoolRegistry.bestPool(
      fromCoinType,
      toCoinType,
      network: network,
    );
    if (pool == null) return null;
    final partner = await CetusPoolRegistry.bestPartner(network: network);
    if (partner == null) return null;
    return [CetusRouteHop(pool: pool, partner: partner, a2b: _isA2B(pool, fromCoinType))];
  }

  /// 取出输入币并挂到交易上。
  ///
  /// SUI 直接从 gas 拆；其它代币先把同类型 coin 合并再拆（链上余额是分币的）。
  Future<TransactionResult?> _attachInputCoin(
    Transaction tx,
    String fromCoinType,
    BigInt amountIn,
  ) async {
    final normalized = normalizeCoinType(fromCoinType);
    if (normalized == suiCoinType) {
      return tx.splitCoins(tx.gas, [amountIn]);
    }
    final coins = await SuiApi.instance.coinsOf(
      address ?? '',
      normalized,
      network: network,
    );
    if (coins.isEmpty) return null;
    final primary = tx.objectRef(SuiObjectRef(coins.first.digest, coins.first.id, coins.first.version));
    for (final coin in coins.skip(1)) {
      final ref = tx.objectRef(SuiObjectRef(coin.digest, coin.id, coin.version));
      tx.mergeCoins(primary, [ref]);
    }
    return tx.splitCoins(primary, [amountIn]);
  }

  /// 池子的 A 币是不是卖出币（决定 a2b 方向）。
  static bool _isA2B(CetusPool pool, String fromCoinType) {
    String strip(String type) => type
        .toLowerCase()
        .replaceFirst(RegExp(r'^0x'), '')
        .replaceFirst(RegExp(r'^0+'), '');
    return strip(pool.coinA) == strip(fromCoinType);
  }

  /// 从模拟结果的余额变化里取某个币种的净增量。
  static BigInt? _balanceDelta(List<BalanceChange>? changes, String coinType) {
    if (changes == null || changes.isEmpty) return null;
    String strip(String type) => type
        .toLowerCase()
        .replaceFirst(RegExp(r'^0x'), '')
        .replaceFirst(RegExp(r'^0+'), '');
    final target = strip(coinType);
    var total = BigInt.zero;
    var found = false;
    for (final change in changes) {
      if (strip(change.coinType) != target) continue;
      found = true;
      total += BigInt.tryParse(change.amount) ?? BigInt.zero;
    }
    return found ? total : null;
  }

  /// 链上兑换：构造 PTB → 签名 → 上链。
  ///
  /// 之前兑换页只能跳去 Cetus 网页，那等于把核心功能外包了。
  /// 这里直接调 Cetus 的 `router::swap`（多跳路由在同一笔 PTB 里原子完成）。
  ///
  /// [hops] 来自链上枚举到的真实池子（聚合器给的 id 不是链上对象，不能用），
  /// [minAmountOut] 是滑点保护值，会作为 `check_coin_threshold` 的链上参数传下去
  /// —— 这是安全底线，不能省。
  Future<String> executeSwap({
    required String fromCoinType,
    required String toCoinType,
    required BigInt amountIn,
    required BigInt minAmountOut,
    required List<CetusRouteHop> hops,
    required String password,
    BigInt? gasBudget,
    // 优先费 tip（SUI，0~2）。默认 0 = 按链上参考价提交、不加价、零回归。
    // >0 时取链上 referenceGasPrice 换算成 gas_price，真实写进 tx.setGasPrice。
    double tipSui = 0.0,
  }) async {
    if (watchOnly) throw const VaultException('error.watchCannotSend');
    if (isMultisigActive) throw const VaultException('error.msUseMultisigPage');
    if (hops.isEmpty) throw const VaultException('swap.emptyRoute');
    if (amountIn <= BigInt.zero) throw const VaultException('error.amountTooSmall');
    final record = _currentRecord;
    if (record == null) throw const VaultException('error.walletNotFound');
    final signer = await _signerFrom(password);
    final address = signer.address;

    final client = _grpcClient();
    try {
      // gas 预算：按链上同类型交易估算后传入。
      //
      // ⚠️ 不设 gasBudget 的话会用节点默认值（可能高达 0.5 SUI），
      // 链上会先按它**锁定**余额 —— 余额小的用户直接发不出交易。
      //
      // 真网络实测：Cetus swap 的净消耗是 3,733,784 MIST（0.0037 SUI），
      // 预算低于这个数链上直接回 `InsufficientGas`（见 core/gas_estimate.dart）。
      final baseBudget = gasBudget != null && gasBudget > BigInt.zero
          ? gasBudget
          : BigInt.from(GasEstimator.floorMist);

      // ── 优先费 tip（Sui 官方 Tip：抬高 gas_price 换更快打包）──────
      // 默认 tip=0：不加价、不发请求、不 setGasPrice，与改动前逐字节一致。
      // tip>0：取链上 epoch.referenceGasPrice 换算成 gas_price，真实写进交易。
      // 取价失败一律 fail-closed（回落到按参考价提交），绝不编造 gas price。
      BigInt? tipGasPrice;
      final tip = PriorityFee.clampSui(tipSui);
      // tip 折算成 MIST：它不只是"改个单价"，而是**实打实多付这么多**，
      // 所以交易预算必须把这笔钱一起算进去，否则链上直接 InsufficientGas。
      final tipMist = BigInt.from(PriorityFee.mist(tip));
      if (tip > 0) {
        try {
          final stats = await SuiApi.instance.networkStats(network: network);
          final rgp = int.tryParse(stats.gasPrice) ?? 0;
          if (rgp > 0) {
            tipGasPrice = PriorityFee.gasPriceMist(
              rgpMist: rgp,
              tipSui: tip,
              budgetMist: baseBudget,
            );
          }
        } catch (_) {
          // fail-closed：拿不到链上参考价就不加价，按参考价提交。
        }
      }

      // 预算不够就升档重试。
      //
      // 为什么需要：存储费随链上对象数量波动，dry-run 那一刻算出的净消耗
      // 到真正上链时可能已经不够（多写一个对象就多一份存储费）。
      // 与其让用户对着 `InsufficientGas` 干瞪眼，不如自动加预算重试。
      //
      // 升档序列从实测下限起，每次 ×2，最高到 0.05 SUI。
      // 上限不高，是因为预算会**锁定余额** —— 锁太多小额用户就发不出交易了。
      const escalations = <int>[1, 2, 4, 8];
      const maxBudget = 50000000; // 0.05 SUI
      // 预算上限要跟着 tip 走：加价后实际扣费 ≈ 基础成本 + tip，
      // 死守 0.05 SUI 会导致"tip 设 2 SUI → 每笔都 InsufficientGas"。
      final budgetCeiling = BigInt.from(maxBudget) + tipMist;
      Object? lastError;

      for (final factor in escalations) {
        // 基础预算按档位放大，tip 是**额外**的，不被档位系数放大。
        final budget = baseBudget * BigInt.from(factor) + tipMist;
        if (budget > budgetCeiling) break;
        try {
          final tx = Transaction();
          tx.setSender(address);

          final inputCoin = await _attachInputCoin(tx, fromCoinType, amountIn);
          if (inputCoin == null) throw const VaultException('error.noCoinBalance');

          final build = CetusSwapBuilder.build(
            tx: tx,
            hops: hops,
            inputCoin: inputCoin,
            amountIn: amountIn,
            minAmountOut: minAmountOut,
          );
          // 兑换得到的币转回自己名下（滑点保护切出来的那一份也一起转走）。
          final objects = <dynamic>[build.output];
          if (build.guard != null) objects.add(build.guard!);
          tx.transferObjects(objects, address);

          tx.setGasBudget(budget);
          // tip>0 且成功取到链上参考价时才加价；否则让 SDK build 阶段
          // 自动填充链上 RGP（等价于按参考价提交、不加价）。
          if (tipGasPrice != null) tx.setGasPrice(tipGasPrice);

          final bytes = await tx.build(BuildOptions(client: client.core));
          final signature = await signer.signTransaction(bytes);
          final result = await client.executeTransaction(
            bytes,
            [signature],
            include: const TransactionIncludeOptions(effects: true),
          );
          if (result.status.success) return result.digest;

          lastError = _executionError(result);
          // 只有「预算不够」才值得加预算重试；其它错误重试没意义。
          if (!_isInsufficientGas(lastError)) {
            throw VaultException('error.txExecFailed', {'reason': lastError.toString()});
          }
        } on VaultException {
          rethrow;
        } catch (error) {
          lastError = error.toString().split('\n').first;
          if (!_isInsufficientGas(lastError)) rethrow;
        }
      }
      throw VaultException('error.txExecFailed', {
        'reason': lastError?.toString() ?? 'InsufficientGas',
      });
    } catch (error) {
      if (error is VaultException) rethrow;
      throw VaultException('error.txNotOnChain', {'reason': error.toString().split('\n').first});
    }
  }

  /// 判断错误是不是「gas 预算不够」。
  ///
  /// 链上原文：`InsufficientGas`。
  /// 也兼容 `Transaction resolution failed: InsufficientGas` 这种带前缀的写法。
  static bool _isInsufficientGas(Object? error) {
    final text = error?.toString() ?? '';
    return text.contains('InsufficientGas');
  }

  /// 通用代币转账：SUI 直接拆 gas，其他代币先合并本币 coin 对象再拆分。
  /// 带留言时同样附加链上 NoteSent 事件。
  Future<String> sendToken({
    required String coinType,
    required String recipient,
    required BigInt amount,
    required String password,
    String? memo,
  }) async {
    if (watchOnly) throw const VaultException('error.watchCannotSend');
    if (isMultisigActive) throw const VaultException('error.msUseMultisigPage');
    if (!isSuiAddress(recipient)) throw const VaultException('error.invalidRecipient');
    if (amount <= BigInt.zero) throw const VaultException('error.amountTooSmall');
    final record = _currentRecord;
    if (record == null) throw const VaultException('error.walletNotFound');
    final signer = await _signerFrom(password);
    final address = signer.address;

    final client = _grpcClient();
    try {
      final tx = Transaction();
      tx.setSender(address);
      final normalized = normalizeCoinType(coinType);
      if (normalized == suiCoinType) {
        final coins = tx.splitCoins(tx.gas, [amount]);
        tx.transferObjects([coins[0]], recipient);
      } else {
        final coins = await SuiApi.instance.coinsOf(address, normalized, network: network);
        if (coins.isEmpty) throw const VaultException('error.noCoinBalance');
        final primary = tx.objectRef(SuiObjectRef(coins.first.digest, coins.first.id, coins.first.version));
        for (final coin in coins.skip(1)) {
          final ref = tx.objectRef(SuiObjectRef(coin.digest, coin.id, coin.version));
          tx.mergeCoins(primary, [ref]);
        }
        final split = tx.splitCoins(primary, [amount]);
        tx.transferObjects([split[0]], recipient);
      }
      var memoAttached = false;
      if (memo != null && memo.trim().isNotEmpty) {
        memoAttached = await NoteModule.instance.attach(
          tx: tx,
          message: memo.trim(),
          sender: address,
          sign: signer.signTransaction,
          client: client,
          network: network,
        );
      }
      final bytes = await tx.build(BuildOptions(client: client.core));
      final signature = await signer.signTransaction(bytes);
      final result = await client.executeTransaction(
        bytes,
        [signature],
        include: const TransactionIncludeOptions(effects: true),
      );
      // 链上执行失败（余额不足 / abort 等）不会抛异常，只体现在 status 上。
      // 必须检查后再返回 digest，否则失败的交易会被当成成功上报给用户。
      if (!result.status.success) {
        throw VaultException('error.txExecFailed', {'reason': _executionError(result)});
      }
      lastNoteError = memo != null && memo.trim().isNotEmpty && !memoAttached
          ? NoteModule.instance.lastError
          : null;
      if (memo != null && memo.trim().isNotEmpty) {
        // 同上：链上附加失败也要保住本地备注。
        try {
          await saveMemo(result.digest, memo.trim());
        } catch (_) {}
      }
      return result.digest;
    } catch (error) {
      throw VaultException('error.txNotOnChain', {'reason': error.toString().split('\n').first});
    }
  }

  /// 多签转账：用各成员钱包密码逐个解密成员助记词并合成签名。
  Future<String> multisigSendSui({
    required MultisigAccount account,
    required String recipient,
    required BigInt amountMist,
    required Map<String, String> memberPasswords,
    String? memo,
  }) async {
    final mnemonics = <String>[];
    for (final record in wallets) {
      final password = memberPasswords[record.address];
      if (password == null || password.isEmpty) continue;
      if (!account.memberAddresses.contains(record.address)) continue;
      try {
        mnemonics.add(await compute(_decryptVault, {'payload': record.payload, 'password': password}));
      } catch (_) {
        throw VaultException('error.memberPasswordWrong', {'name': record.name});
      }
    }
    if (mnemonics.isEmpty) {
      throw const VaultException('error.unlockOneMember');
    }
    final digest = await MultisigService.instance.sendSui(
      account: account,
      recipient: recipient,
      amountMist: amountMist,
      memberMnemonics: mnemonics,
      network: network,
      memo: memo,
      onMemo: saveMemo,
    );
    // 多签路径的留言同样可能没上链，UI 要能说清楚。
    lastNoteError = memo != null && memo.trim().isNotEmpty
        ? MultisigService.instance.lastNoteError
        : null;
    return digest;
  }

  /// 成员的 Ed25519 公钥（base64），供多签账户重建公钥组。
  /// 必须由助记词真实派生 —— 返回地址会得到错误的公钥组，链上验签必然失败。
  Future<String> memberPublicKey(String address, String password) async {
    final record = wallets.firstWhere(
      (w) => w.address == address,
      orElse: () => throw const VaultException('error.memberMustBeLocal'),
    );
    final mnemonic = await compute(_decryptVault, {'payload': record.payload, 'password': password});
    final account = SuiAccount.fromMnemonics(mnemonic, SignatureScheme.Ed25519);
    return account.keyPair.getPublicKey().toBase64();
  }

  Future<String> memberMnemonic(String address, String password) async {
    final record = wallets.firstWhere(
      (w) => w.address == address,
      orElse: () => throw const VaultException('error.memberWalletNotFound'),
    );
    return compute(_decryptVault, {'payload': record.payload, 'password': password});
  }

  /// 当前钱包的 Ed25519 公钥（hex）。
  /// 需要解密助记词，因此调用方必须已验证支付密码；失败返回 null（不抛异常）。
  Future<String?> currentPublicKeyHex(String password) async {
    final record = _currentRecord;
    if (record == null) return null;
    try {
      final mnemonic = await compute(_decryptVault, {'payload': record.payload, 'password': password});
      final account = SuiAccount.fromMnemonics(mnemonic, SignatureScheme.Ed25519);
      final bytes = account.keyPair.getPublicKey().toRawBytes();
      return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // 可编程合约：发布 / 调用
  // ---------------------------------------------------------------------------

  /// 发布 Move 包。
  ///
  /// [modules] 是 `sui move build --dump-bytecode-as-base64` 里的 base64 模块列表。
  /// 链上执行成功后返回交易 digest，调用方再用 [SuiApi.publishedPackageId]
  /// 拿到新包地址（执行结果里没有直接给出 package id 的稳定字段）。
  Future<String> publishMovePackage({
    required List<String> modules,
    required List<String> dependencies,
    required String password,
    BigInt? gasBudget,
  }) async {
    if (watchOnly) throw const VaultException('error.watchCannotPublish');
    if (isMultisigActive) throw const VaultException('error.msUseMultisigPageAction');
    if (modules.isEmpty) throw const VaultException('error.needBytecode');
    final record = _currentRecord;
    if (record == null) throw const VaultException('error.walletNotFound');
    final signer = await _signerFrom(password);
    final address = signer.address;
    final client = _grpcClient();
    try {
      final tx = Transaction();
      tx.setSender(address);
      tx.publish(modules, dependencies);
      if (gasBudget != null) tx.setGasBudget(gasBudget);
      final bytes = await tx.build(BuildOptions(client: client.core));
      final signature = await signer.signTransaction(bytes);
      final result = await client.executeTransaction(
        bytes,
        [signature],
        include: const TransactionIncludeOptions(effects: true),
      );
      if (!result.status.success) {
        throw VaultException('error.publishFailed', {'reason': _executionError(result)});
      }
      return result.digest;
    } catch (error) {
      throw VaultException('error.packageNotOnChain', {'reason': error.toString().split('\n').first});
    }
  }

  /// 调用任意 Move 入口函数。
  ///
  /// 参数按链上签名自动编码：数字用 pure.u8/u64/u128…，字符串用 `vector<u8>`，
  /// 对象用 `object(id)`（由 SDK 解析成不可变/可变/共享引用）。
  Future<String> callMoveFunction({
    required String packageId,
    required String module,
    required String function,
    required List<MoveCallArg> args,
    required String password,
    List<String> typeArguments = const [],
    BigInt? gasBudget,
  }) async {
    if (watchOnly) throw const VaultException('error.watchCannotCall');
    if (isMultisigActive) throw const VaultException('error.msUseMultisigPageAction');
    if (packageId.trim().isEmpty || module.isEmpty || function.isEmpty) {
      throw const VaultException('error.incompleteTarget');
    }
    final record = _currentRecord;
    if (record == null) throw const VaultException('error.walletNotFound');
    final signer = await _signerFrom(password);
    final address = signer.address;
    final client = _grpcClient();
    try {
      final tx = Transaction();
      tx.setSender(address);
      final encoded = <dynamic>[];
      for (final arg in args) {
        switch (arg.kind) {
          case MoveArgKind.number:
            final value = BigInt.tryParse(arg.value.trim());
            if (value == null) throw const VaultException('error.badNumberArg');
            switch (arg.scalarType) {
              case 'u8':
                encoded.add(tx.pure.u8(value.toInt()));
              case 'u16':
                encoded.add(tx.pure.u16(value.toInt()));
              case 'u32':
                encoded.add(tx.pure.u32(value.toInt()));
              case 'u128':
                encoded.add(tx.pure.u128(value));
              case 'u256':
                encoded.add(tx.pure.u256(value));
              default:
                encoded.add(tx.pure.u64(value));
            }
          case MoveArgKind.boolean:
            encoded.add(tx.pure.boolean(arg.value == 'true' || arg.value == '1'));
          case MoveArgKind.address:
            if (!isSuiAddress(arg.value.trim())) throw const VaultException('error.badAddressArg');
            encoded.add(tx.pure.address(arg.value.trim()));
          case MoveArgKind.bytes:
            encoded.add(tx.pure.vector('u8', utf8.encode(arg.value)));
          case MoveArgKind.object:
            if (!isSuiAddress(arg.value.trim())) throw const VaultException('error.badObjectArg');
            encoded.add(tx.object(arg.value.trim()));
        }
      }
      tx.moveCall(
        '$packageId::$module::$function',
        typeArguments: typeArguments,
        arguments: encoded,
      );
      if (gasBudget != null) tx.setGasBudget(gasBudget);
      final bytes = await tx.build(BuildOptions(client: client.core));
      final signature = await signer.signTransaction(bytes);
      final result = await client.executeTransaction(
        bytes,
        [signature],
        include: const TransactionIncludeOptions(effects: true),
      );
      if (!result.status.success) {
        throw VaultException('error.callFailed', {'reason': _executionError(result)});
      }
      return result.digest;
    } catch (error) {
      throw VaultException('error.callNotOnChain', {'reason': error.toString().split('\n').first});
    }
  }
}
