import 'package:flutter/material.dart';

import 'models.dart';

/// 链上对象类型识别与「人话」解释。
///
/// 背景：用户反馈「什么对象我也完全不懂，还有 nft，你没有去官网好好阅读吗？」
///
/// Sui 上**没有 ERC-721 那种独立的 NFT 合约**。协议层根本不区分 NFT 和普通对象：
/// **NFT 就是一个对象**。所谓「NFT 集合」只是社区约定的一种数据布局 ——
/// 一个 `Collection` 对象持有一组子对象 ID，每个子对象（Item）有自己的名字、
/// 描述和图片。
///
/// 所以要让用户看懂，不能只丢一堆 type 字符串，必须回答三个问题：
/// 1. 这**是什么东西**？（代币余额 / 数字藏品 / 合约代码 / 账号）
/// 2. 谁**拥有**它？（你 / 公共 / 刻死了不可改）
/// 3. 它**能干什么**？（一句话说明）
class ObjectKind {
  const ObjectKind({
    required this.id,
    required this.label,
    required this.explain,
    required this.icon,
    required this.accent,
  });

  /// 机器可判定的类别。
  final String id;

  /// 界面上显示的中文/英文短名（如「数字藏品」）。
  final String label;

  /// 一句话人话解释：这个对象是什么、能干什么。
  final String explain;

  final IconData icon;
  final Color accent;

  bool get isNft => id == 'nft';
  bool get isCollection => id == 'collection';
  bool get isCoin => id == 'coin' || id == 'sui';
  bool get isPackage => id == 'package';
}

/// 对象归属类别。
enum ObjectOwnership {
  /// 只有你一个人能用（你的私人物品）。
  owned,

  /// 公共对象：谁都能用，但要排队避免冲突（公共合约的数据）。
  shared,

  /// 刻在石头上：永久只读，不能改也不能转。
  immutable,

  /// 被别的对象包着（动态字段等）。
  wrapped,
}

/// 识别结果打包。
class ObjectInsight {
  const ObjectInsight({
    required this.kind,
    required this.ownership,
    required this.typeLabel,
  });

  final ObjectKind kind;
  final ObjectOwnership ownership;

  /// 类型的结构化短名，如 `coin::Coin<SUI>` → `Coin<SUI>`。
  final String typeLabel;
}

/// 从链上对象的 type 字符串 + 内容 + owner 推断它是什么。
///
/// 判定顺序很重要 —— 先看**内容特征**（有没有图片/名字），再看**类型前缀**，
/// 最后兜底。反过来会把大量 NFT 误判成普通对象。
ObjectInsight identifyObject(ChainObject object, {String? ownerTypeName}) {
  final type = object.type ?? '';
  final contents = object.contents ?? const {};
  final fields = contents['fields'] is Map ? contents['fields'] as Map : const {};

  final name = _firstString(contents, fields, const ['name', 'title']);
  final image = _firstString(contents, fields, const ['image_url', 'image', 'url', 'thumbnail_url']);
  final description = _firstString(contents, fields, const ['description']);

  // ---- 1. 归属 ----
  // 优先用 ownerType（AddressOwner / Shared / Immutable / Wrapped），
  // 它是链上最准确的归属标记；缺失时才退回 owner 地址文本。
  final ownership = _ownershipOf(ownerTypeName ?? object.ownerType, object.owner);

  // ---- 2. 种类 ----
  //
  // ⚠️ 关键：链上返回的 type 是**完整 64 位零填充地址**，
  //    例如 `0x0000...0002::coin::Coin<0x0000...0002::sui::SUI>`，
  //    **不是** `0x2::coin::Coin<0x2::sui::SUI>`。
  //    之前用 startsWith('0x2::') 判断，结果一条都匹配不上，
  //    所有 0x2 系统对象全部掉进兜底分支 —— 连 SUI 余额都被
  //    hasPublicTransfer 判成「数字藏品」。必须先归一化地址。
  final norm = normalizeType(type);

  ObjectKind kind;

  // SUI 原生币
  //
  // ⚠️ SUI 在链上的类型是**泛型形式** `0x2::coin::Coin<0x2::sui::SUI>`，
  //    不是 `0x2::sui::SUI` —— 所以必须看泛型参数里有没有 `::sui::SUI`。
  if (norm.contains('::sui::SUI')) {
    kind = _kinds['sui']!;
  } else if (norm.startsWith('0x2::coin::CoinMetadata')) {
    kind = _kinds['coin']!;
  } else if (norm.startsWith('0x2::coin::Coin')) {
    kind = _kinds['coin']!;
  } else if (norm.startsWith('0x2::token::Token')) {
    kind = _kinds['token']!;
  } else if (norm.startsWith('0x2::package::') || norm.startsWith('0x2::move_package::')) {
    kind = _kinds['package']!;
  } else if (norm.startsWith('0x2::account::')) {
    kind = _kinds['account']!;
  } else if (norm.startsWith('0x2::display::')) {
    kind = _kinds['display']!;
  } else if (norm.startsWith('0x2::kiosk::')) {
    kind = _kinds['kiosk']!;
  } else if (norm.startsWith('0x2::')) {
    // 0x2 是系统框架：余额、动态字段、策略等。
    kind = _kinds['system']!;
  } else if (norm.startsWith('0x1::')) {
    kind = _kinds['system']!;
  } else {
    // 集合判定：内容里有 items / nfts / owned 之类的向量字段。
    final isCollection = fields.keys.any(
      (k) => const ['items', 'nfts', 'owned', 'collection_id'].contains(k),
    );
    // NFT 判定：必须有**可展示的元数据**（名字 + 图片）。
    //
    // ⚠️ 之前还有一条 `hasPublicTransfer == true` 就算 NFT —— 这条太宽：
    //    SUI 余额、绝大多数 Coin 都是 publicTransfer 的，
    //    加上上一条的地址归一化 bug，结果 SUI 余额被显示成「数字藏品」。
    //    现在只认「有名字 + 有图片」或类型名里明确带 Nft/Item。
    final hasMetadata = name != null && image != null;
    final typeSaysNft =
        norm.contains('::nft::') || norm.contains('Nft') || norm.contains('NFT');
    final looksNft = hasMetadata || typeSaysNft;

    if (looksNft && isCollection) {
      kind = _kinds['collection']!;
    } else if (looksNft) {
      kind = _kinds['nft']!;
    } else if (isCollection) {
      kind = _kinds['collection']!;
    } else {
      kind = _kinds['generic']!;
    }
  }

  // 描述兜底：NFT 但没有描述时给一句通用说明。
  if (kind.id == 'nft' && description == null) {
    kind = ObjectKind(
      id: kind.id,
      label: kind.label,
      explain: '一件链上数字藏品，可以转给别人，也可以在支持的市场里交易。',
      icon: kind.icon,
      accent: kind.accent,
    );
  }

  return ObjectInsight(
    kind: kind,
    ownership: ownership,
    typeLabel: shortTypeLabel(type),
  );
}

ObjectOwnership _ownershipOf(String? ownerTypeName, String? ownerAddress) {
  final text = (ownerTypeName ?? ownerAddress ?? '').toLowerCase();
  if (text.contains('shared')) return ObjectOwnership.shared;
  if (text.contains('immutable')) return ObjectOwnership.immutable;
  if (text.contains('wrapped')) return ObjectOwnership.wrapped;
  return ObjectOwnership.owned;
}

String? _firstString(Map contents, Map fields, List<String> keys) {
  for (final key in keys) {
    final value = contents[key] ?? fields[key];
    if (value is String && value.isNotEmpty) return value;
  }
  return null;
}

/// 把链上 type 字符串里的**完整零填充地址**归一化成短地址。
///
/// 链上（以及 Sui JSON-RPC / GraphQL）返回的类型长这样：
/// ```
/// 0x0000000000000000000000000000000000000000000000000000000000000002::coin::Coin<0x...::sui::SUI>
/// ```
/// 而我们判断类型时习惯用 `0x2::coin::Coin` —— 直接比字符串永远不相等。
///
/// 归一化规则：
/// - `0x` + 64 位十六进制 → 去掉前导零，保留至少 1 位（`0x0` 表示全零地址）
/// - `0x0000...0001` → `0x1`
/// - 泛型参数里的地址同样处理
String normalizeType(String type) {
  if (type.isEmpty) return type;
  return type.replaceAllMapped(_addressPattern, (m) {
    final hex = m.group(1) ?? '';
    final trimmed = hex.replaceFirst(RegExp(r'^0+(?=.)'), '');
    return '0x$trimmed';
  });
}

/// 匹配 `0x` 后跟一串十六进制（至少 1 位）。
final RegExp _addressPattern = RegExp(r'0x([0-9a-fA-F]{1,64})');

/// `0x2::coin::Coin<0x2::sui::SUI>` → `Coin<SUI>`
String shortTypeLabel(String type) {
  if (type.isEmpty) return 'Move Object';
  final norm = normalizeType(type);
  final generic = norm.split('<').first;
  final parts = generic.split('::');
  if (parts.length < 2) return norm;
  final struct = parts.last;
  if (!norm.contains('<')) return struct;
  final inner = norm.substring(norm.indexOf('<') + 1, norm.lastIndexOf('>'));
  final innerParts = inner.split('::');
  final innerName = innerParts.isEmpty ? inner : innerParts.last;
  return '$struct<$innerName>';
}

/// 归属的人话说明。
String ownershipExplain(ObjectOwnership ownership) {
  switch (ownership) {
    case ObjectOwnership.owned:
      return '这是你名下的私有物品，只有你的钱包能动用它。';
    case ObjectOwnership.shared:
      return '这是一个公共对象，任何人都可以拿它发起交易，但链上会排队避免冲突。';
    case ObjectOwnership.immutable:
      return '这是刻死在链上的不可变对象，谁都不能修改或转移它。';
    case ObjectOwnership.wrapped:
      return '这个对象被另一个对象包着，要通过它的父对象才能访问。';
  }
}

String ownershipLabel(ObjectOwnership ownership) {
  switch (ownership) {
    case ObjectOwnership.owned:
      return '我的资产';
    case ObjectOwnership.shared:
      return '公共对象';
    case ObjectOwnership.immutable:
      return '不可修改';
    case ObjectOwnership.wrapped:
      return '被包裹';
  }
}

/// 各种对象类型的展示配置。
///
/// 颜色取品牌主色的深浅变体，保证在同一 App 里不打架。
final Map<String, ObjectKind> _kinds = {
  'sui': ObjectKind(
    id: 'sui',
    label: 'SUI 余额',
    explain: 'Sui 网络的原生代币余额，付 gas 费和转账都用它。',
    icon: Icons.water_drop_rounded,
    accent: const Color(0xFF4DA3FF),
  ),
  'coin': ObjectKind(
    id: 'coin',
    label: '代币余额',
    explain: '某种代币在你钱包里的余额。币本身是链上的一个对象，转账时它会被转走。',
    icon: Icons.payments_outlined,
    accent: const Color(0xFF34D399),
  ),
  'token': ObjectKind(
    id: 'token',
    label: '闭环代币',
    explain: '由发行方托管的代币，可以被发行方冻结或拒绝转给某些地址。',
    icon: Icons.account_balance_wallet_outlined,
    accent: const Color(0xFF34D399),
  ),
  'nft': ObjectKind(
    id: 'nft',
    label: '数字藏品',
    explain: '一件链上数字藏品。在 Sui 上 NFT 就是一个对象，可以转给别人，也能在支持的市场里交易。',
    icon: Icons.auto_awesome_outlined,
    accent: const Color(0xFFFFB020),
  ),
  'collection': ObjectKind(
    id: 'collection',
    label: '藏品合集',
    explain: '一个 NFT 合集本身，里面装着若干件藏品（每个藏品都是独立的对象）。',
    icon: Icons.collections_bookmark_outlined,
    accent: const Color(0xFFFFB020),
  ),
  'package': ObjectKind(
    id: 'package',
    label: '合约代码',
    explain: '发布到链上的 Move 合约包，一箱可以被调用的函数工具。发布后不可修改，只能升级。',
    icon: Icons.inventory_2_outlined,
    accent: const Color(0xFFA78BFA),
  ),
  'account': ObjectKind(
    id: 'account',
    label: '账号对象',
    explain: '代表一个链上账号的对象，通常由多签或程序控制。',
    icon: Icons.badge_outlined,
    accent: const Color(0xFFA78BFA),
  ),
  'display': ObjectKind(
    id: 'display',
    label: '展示模板',
    explain: '链上模板，规定这类对象在钱包和市场里长什么样（名字、图片、链接怎么渲染）。',
    icon: Icons.dashboard_customize_outlined,
    accent: const Color(0xFF64748B),
  ),
  'kiosk': ObjectKind(
    id: 'kiosk',
    label: 'NFT 货架',
    explain: 'Sui 的 NFT 交易货架，一个包可以挂多件藏品并统一设置交易规则。',
    icon: Icons.storefront_outlined,
    accent: const Color(0xFFFFB020),
  ),
  'system': ObjectKind(
    id: 'system',
    label: '系统对象',
    explain: 'Sui 协议自己用的对象（比如余额、动态字段、交易规则），一般不需要你操心。',
    icon: Icons.settings_suggest_outlined,
    accent: const Color(0xFF64748B),
  ),
  'generic': ObjectKind(
    id: 'generic',
    label: '链上对象',
    explain: '链上的一份数据。有唯一编号、版本和归属，由某个合约定义它的字段。',
    icon: Icons.category_outlined,
    accent: const Color(0xFF94A3B8),
  ),
};
