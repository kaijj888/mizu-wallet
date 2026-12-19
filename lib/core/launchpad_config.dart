/// 发射台官方 core 包配置。
///
/// ## 为什么从 `const ''` 改成可配置（这一轮「写真实的」核心）
///
/// 旧代码把 `officialPackageId = ''` 写成编译期常量，`isConfigured` 恒为 false，
/// 于是 `OnChainLaunchpadRepository` 整条链上路径**永远是死代码**：
/// 无论官方 core 包是否部署、用户填什么，都只会返回空列表。
/// 那不是「安全」，是「根本没接」。
///
/// 现在改成运行时可配置 + 持久化：
/// - 默认仍是空 → **fail-closed 不变**，未配置时一笔真实交易都签不出去；
/// - 只有写入**格式合法**（32 字节 64 位 hex，见 [sui_address.dart]）的
///   Package ID 与 Registry ID 才会放行 —— 防止误填 / 注入把索引污染；
/// - 链上路径因此真正可达：配置后 `OnChainLaunchpadRepository` 立即生效。
///
/// ## 安全边界
///
/// 配置的是**官方 original ID**，不是任意包。写入前必须人工核对部署产物；
/// 客户端不提供「随便填个包就能交易」的入口，避免有人把 fork 包塞进来。
/// 所有准入仍以链上 Registry 对象 + `typeOrigins/linkage.originalId` 为准。
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'sui_address.dart';

class LaunchpadConfig {
  LaunchpadConfig._();

  static final LaunchpadConfig instance = LaunchpadConfig._();

  static const String _keyPackage = 'launchpad.official.packageId.v1';
  static const String _keyRegistry = 'launchpad.official.registryId.v1';
  static const String _keyNetwork = 'launchpad.official.network.v1';
  static const String _keyLineage = 'launchpad.official.lineage.v1';
  static const String _keyProbeOk = 'launchpad.official.probeOk.v1';
  static const String _keyProbeError = 'launchpad.official.probeError.v1';

  String _packageId = '';
  String _registryId = '';
  String _network = 'mainnet';

  /// 上一次**链上探测**的结论。null = 从没探过。
  bool? _probeOk;
  String? _probeError;

  /// 官方 core 包的**血缘地址集合**（含 original ID 与已解析出的升级包地址）。
  ///
  /// ## 为什么必须有这个集合
  ///
  /// Sui 的包一旦升级，`MovePackage.address` 会变成**新地址**，但：
  /// - `linkage[].originalId` 仍是首次发布的包 ID；
  /// - 旧类型的 type tag 里仍是 original ID；
  /// - 新类型的 type tag 用升级后的新地址。
  ///
  /// 所以「官方包」从来不是一个地址，而是**一条血缘链**。
  /// 只认 `officialPackageId` 单个地址的话，官方包第一次升级，
  /// 所有真币的事件地址、coinType 包段、packageId 全部对不上 → 被误杀。
  /// （误杀合法资产和放行假币一样是缺陷。）
  ///
  /// 这里只允许写入**链上核对过血缘**的地址（见
  /// `OnChainLaunchpadRepository._resolveOfficialUpgrades`），
  /// 客户端不接受用户手填血缘，保持 fail-closed。
  final Set<String> _lineage = <String>{};

  /// 官方 core 包的 **original ID**（已规范化为 0x + 64 位小写 hex）。
  String get packageId => _packageId;

  /// 官方 Registry 对象 ID（已规范化）。
  String get registryId => _registryId;

  String get network => _network;

  /// 官方血缘地址集合（不可变视图）。original ID 恒在其中。
  Set<String> get lineage => Set.unmodifiable(_lineage);

  /// 上一次链上探测是否通过（null = 没探过）。
  bool? get probeOk => _probeOk;

  /// 上一次链上探测的失败原因。
  String? get probeError => _probeError;

  /// 记录链上探测结论（供 UI 如实展示「配了但链上验证没过」）。
  Future<void> setProbeResult({required bool ok, String? error}) async {
    _probeOk = ok;
    _probeError = ok ? null : error;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_keyProbeOk, ok);
      await prefs.setString(_keyProbeError, error ?? '');
    } catch (_) {
      // 落盘失败不影响当前会话展示。
    }
  }

  bool get isConfigured => _packageId.isNotEmpty && _registryId.isNotEmpty;

  /// 从本地读取上次配置。未配置过则保持 fail-closed。
  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawPkg = prefs.getString(_keyPackage) ?? '';
      final rawReg = prefs.getString(_keyRegistry) ?? '';
      final net = prefs.getString(_keyNetwork) ?? 'mainnet';
      // 读入时同样做规范化，避免历史脏数据（短写 / 大写 / 非法串）绕过校验。
      _packageId = normalizeSuiAddress(rawPkg) ?? '';
      _registryId = normalizeSuiAddress(rawReg) ?? '';
      _network = _validNetwork(net);
      _lineage
        ..clear()
        ..addAll(_decodeLineage(prefs.getString(_keyLineage)));
      _probeOk = prefs.getBool(_keyProbeOk);
      final pe = prefs.getString(_keyProbeError) ?? '';
      _probeError = pe.isEmpty ? null : pe;
    } catch (_) {
      // 读失败 = 未配置，保持最保守状态。
      _packageId = '';
      _registryId = '';
      _network = 'mainnet';
      _lineage.clear();
      _probeOk = null;
      _probeError = null;
    }
  }

  /// 写入官方配置。**格式不合法一律拒绝**（返回 false）。
  Future<bool> save({
    required String packageId,
    required String registryId,
    String network = 'mainnet',
  }) async {
    final pkg = normalizeSuiAddress(packageId);
    final reg = normalizeSuiAddress(registryId);
    if (pkg == null || reg == null) return false;
    // Package ID 不能是 0x0 / 系统包地址（0x1..0xf），那些不可能是自建 core 包。
    if (_isSystemAddress(pkg) || _isSystemAddress(reg)) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyPackage, pkg);
      await prefs.setString(_keyRegistry, reg);
      await prefs.setString(_keyNetwork, _validNetwork(network));
      // 换包 = 换血缘。旧包的升级链必须清空，否则旧地址会被误认成官方。
      await prefs.remove(_keyLineage);
    } catch (_) {
      // 落盘失败也要让当前会话生效，但不能伪装成已持久化。
    }
    _packageId = pkg;
    _registryId = reg;
    _network = _validNetwork(network);
    _lineage
      ..clear()
      ..add(pkg);
    // 换了包，之前那次的探测结论就作废了，必须重新探。
    _probeOk = null;
    _probeError = null;
    return true;
  }

  /// 追加官方血缘地址（由链上血缘核对得出，不接受用户手填）。
  ///
  /// 返回是否有新地址被写入。
  Future<bool> addLineage(Iterable<String> addresses) async {
    if (!isConfigured) return false;
    final fresh = <String>{};
    for (final a in addresses) {
      final n = normalizeSuiAddress(a);
      if (n == null) continue;
      if (_isSystemAddress(n)) continue;
      fresh.add(n);
    }
    if (fresh.isEmpty) return false;
    final before = _lineage.length;
    _lineage.addAll(fresh);
    if (_lineage.length == before) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyLineage, jsonEncode(_lineage.toList()));
    } catch (_) {
      // 落盘失败：当前会话仍生效（内存里已在 _lineage），但下次冷启动要重查链上。
    }
    return true;
  }

  Future<void> clear() async {
    _packageId = '';
    _registryId = '';
    _network = 'mainnet';
    _lineage.clear();
    _probeOk = null;
    _probeError = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_keyPackage);
      await prefs.remove(_keyRegistry);
      await prefs.remove(_keyNetwork);
      await prefs.remove(_keyLineage);
      await prefs.remove(_keyProbeOk);
      await prefs.remove(_keyProbeError);
    } catch (_) {}
  }

  /// 测试注入点：只给单元/组件测试用，不落盘。
  void configureForTest({
    String packageId = '',
    String registryId = '',
    String network = 'mainnet',
    Iterable<String> lineage = const [],
  }) {
    _packageId = normalizeSuiAddress(packageId) ?? '';
    _registryId = normalizeSuiAddress(registryId) ?? '';
    _network = _validNetwork(network);
    _lineage
      ..clear()
      ..addAll(lineage.map((e) => normalizeSuiAddress(e)).whereType<String>());
    if (_packageId.isNotEmpty) _lineage.add(_packageId);
  }

  static Set<String> _decodeLineage(String? raw) {
    if (raw == null || raw.isEmpty) return const <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <String>{};
      final out = <String>{};
      for (final e in decoded) {
        final n = normalizeSuiAddress(e is String ? e : null);
        if (n != null) out.add(n);
      }
      return out;
    } catch (_) {
      return const <String>{};
    }
  }

  static bool _isSystemAddress(String normalized) {
    final hex = normalized.substring(2).replaceFirst(RegExp(r'^0+'), '');
    return hex.isEmpty || hex.length <= 1;
  }

  static String _validNetwork(String value) => const ['mainnet', 'testnet', 'devnet'].contains(value) ? value : 'mainnet';
}
