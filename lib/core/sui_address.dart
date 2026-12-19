/// Sui 地址与 Move 类型标签的规范化。
///
/// ## 官方依据（2026-11-04 逐条核对）
///
/// - https://docs.sui.io/guides/developer/getting-started/get-address
///   「Every Sui address is a unique **32-byte** identifier and appears in
///   hexadecimal encoding with a **0x prefix**」
/// - https://docs.sui.io/references/sui-api/sui-graphql/reference/types/objects/address
///   「The Address' identifier, a 32-byte number represented as a
///   **64-character hex string**, with a lead "0x"」
/// - https://www.docs.sui.io/develop/testing-debugging/common-errors
///   「Sui addresses must ... Start with 0x and only contain hexadecimal
///   characters ... is 64 hex digits long」
/// - 生产节点 `graphql.mainnet.sui.io` 实测：
///   `object(address: "0x2")` 返回
///   `0x0000000000000000000000000000000000000000000000000000000000000002`
///   —— 服务端一律**左补零到 64 位**；短写 `0x2` 只是输入别名。
///
/// ## 为什么必须有这个文件
///
/// 之前把「本地拼的 `0x2::...`」和「链上返回的
/// `0x0000...0002::...`」直接做字符串相等比较，两者**永远不相等**，
/// 于是双源核对会把所有真币全部丢弃。所有地址 / 类型比较必须先规范化。
library;

/// Sui 地址的 hex 位数（32 字节 × 2）。
const int kSuiAddressHexLength = 64;

/// 匹配类型标签里的地址段（含泛型参数里的地址）。
final RegExp _suiAddressToken = RegExp(r'0[xX][0-9a-fA-F]{1,64}');

/// 把地址规范成 `0x` + 64 位小写 hex；非法输入返回 null。
///
/// 接受 `0x2`、`0X2`、`0x00…02`、大写等所有合法写法。
String? normalizeSuiAddress(String? input) {
  if (input == null) return null;
  final raw = input.trim();
  if (!raw.startsWith('0x') && !raw.startsWith('0X')) return null;
  final hex = raw.substring(2);
  if (hex.isEmpty || hex.length > kSuiAddressHexLength) return null;
  if (!RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex)) return null;
  return '0x${hex.toLowerCase().padLeft(kSuiAddressHexLength, '0')}';
}

/// 是否是可规范化的合法 Sui 地址（允许短写）。
bool isValidSuiAddress(String? input) => normalizeSuiAddress(input) != null;

/// 两个地址是否指向同一链上实体（忽略大小写 / 补零 / 短写差异）。
bool sameSuiAddress(String? a, String? b) {
  final na = normalizeSuiAddress(a);
  final nb = normalizeSuiAddress(b);
  return na != null && na == nb;
}

/// 规范化 Move 类型标签 / 事件类型里的**每一个**地址段。
///
/// `0x2::coin::Coin<0x2::sui::SUI>` → 两段地址都补成 64 位。
/// 这是把「本地 Pin 的 officialEventType」与「链上 contents.type.repr」
/// 拉到同一口径比较的关键一步。
String normalizeMoveType(String type) => type.replaceAllMapped(
      _suiAddressToken,
      (m) => normalizeSuiAddress(m.group(0)) ?? m.group(0)!,
    );

/// 短地址显示，用于列表与键值行，避免 66 字符串撑破布局。
String shortSuiAddress(String? value, {int head = 6, int tail = 4}) {
  if (value == null || value.isEmpty) return '—';
  if (value.length <= head + tail + 3) return value;
  return '${value.substring(0, head)}…${value.substring(value.length - tail)}';
}
