import 'package:flutter/material.dart';

import 'models.dart';
import 'object_kinds.dart';

/// 交易类型分类。
///
/// 参考 OKX 区块浏览器：不同类型的交易展示**不同的重点字段**。
/// 一笔转账和一次合约发布，用同一套字段列表展示，用户当然看不懂。
///
/// 这里把 Sui 的交易分成 9 类，并给每类配：
/// - 中文名 / 图标 / 配色
/// - 一句话「这笔交易做了什么」
/// - 该类型要额外突出的信息
enum TxCategory {
  /// 转账（SUI / 代币）
  transfer,

  /// NFT / 藏品转移
  nftTransfer,

  /// 合约调用（Move Call）
  moveCall,

  /// 铸造 NFT
  mint,

  /// 发布合约
  publish,

  /// 升级合约
  upgrade,

  /// 挖矿质押
  staking,

  /// 链上兑swap
  swap,

  /// 系统交易（epoch 切换等）
  system,
}

/// 分类结果。
class TxInsight {
  const TxInsight({
    required this.category,
    required this.title,
    required this.summary,
    required this.icon,
    required this.accent,
    required this.highlights,
  });

  final TxCategory category;

  /// 类型中文名（如「代币转账」）。
  final String title;

  /// 一句话结论：这笔交易做了什么。
  final String summary;

  final IconData icon;
  final Color accent;

  /// 该类型专属要突出的信息（键值对，键已本地化）。
  final List<(String, String)> highlights;
}

/// 根据交易内容判定类型并生成人话结论。
///
/// 判定优先级：**内容特征 > 函数名关键词**。
/// 例如一笔交易同时含 mint 调用和 transfer，判成 mint（那才是它的主语）。
TxInsight classifyTransaction(TransactionDetail tx) {
  final kind = tx.kind;
  final calls = tx.moveCalls;
  final functionNames = calls.map((c) => c.function.toLowerCase()).toList();
  final moduleNames = calls.map((c) => c.module.toLowerCase()).toList();
  final objectTypes = tx.objectChanges.map((c) => (c.type ?? '').toLowerCase());
  final createdTypes = tx.objectChanges.where((c) => c.created).map((c) => (c.type ?? '').toLowerCase());

  bool hasFn(String needle) => functionNames.any((f) => f.contains(needle));
  bool hasModule(String needle) => moduleNames.any((m) => m.contains(needle));

  // ---- 1. 系统交易 ----
  if (kind != 'ProgrammableTransaction') {
    return TxInsight(
      category: TxCategory.system,
      title: '系统交易',
      summary: '这不是用户发起的交易，而是网络自己产生的记录（Epoch 切换、随机数更新等）。',
      icon: Icons.settings_suggest_outlined,
      accent: const Color(0xFF94A3B8),
      highlights: const [],
    );
  }

  // ---- 2. 发布 / 升级合约 ----
  if (tx.objectChanges.any((c) => c.isPackage && c.created)) {
    return TxInsight(
      category: TxCategory.publish,
      title: '发布合约',
      summary: '有人把一份 Move 合约代码发布到了链上，之后任何人都可以调用它。',
      icon: Icons.inventory_2_outlined,
      accent: const Color(0xFFA78BFA),
      highlights: _packageHighlights(tx),
    );
  }
  if (hasFn('upgrade') || hasModule('upgrade')) {
    return TxInsight(
      category: TxCategory.upgrade,
      title: '升级合约',
      summary: '这份合约发布了新版本，之后的调用会走新代码。',
      icon: Icons.upgrade_rounded,
      accent: const Color(0xFFA78BFA),
      highlights: _callHighlights(tx),
    );
  }

  // ---- 3. 铸造 NFT ----
  if (hasFn('mint') || hasModule('mint')) {
    final nftCreated = createdTypes.any((t) => t.contains('nft') || t.contains('item'));
    return TxInsight(
      category: TxCategory.mint,
      title: nftCreated ? '铸造数字藏品' : '铸造代币',
      summary: nftCreated
          ? '新铸了一件数字藏品（NFT），它现在是链上的一个独立对象。'
          : '新铸了一批代币，铸出来的是链上的币对象。',
      icon: Icons.auto_awesome_outlined,
      accent: const Color(0xFFFFB020),
      highlights: _createdHighlights(tx),
    );
  }

  // ---- 4. 兑换 / 质押 ----
  if (hasFn('swap') || hasModule('swap')) {
    return TxInsight(
      category: TxCategory.swap,
      title: '链上兑换',
      summary: '在链上把一种代币换成了另一种，全程没有离开这个钱包。',
      icon: Icons.swap_horiz_rounded,
      accent: const Color(0xFF22D3EE),
      highlights: _transferHighlights(tx),
    );
  }
  if (hasFn('stake') || hasFn('deposit') || hasModule('staking')) {
    return TxInsight(
      category: TxCategory.staking,
      title: '质押 / 存币',
      summary: '把代币存进网络合约生息或参与验证，钱还在你名下。',
      icon: Icons.savings_outlined,
      accent: const Color(0xFF34D399),
      highlights: _transferHighlights(tx),
    );
  }

  // ---- 5. NFT 转移 ----
  // 用 objectTypes 全量判断（不只是非 created 的），
  // 因为有的 NFT 是随合集一起被 mutate 的。
  final movedNft = tx.objectChanges.any(
    (c) => (c.type ?? '').toLowerCase().contains('nft') || objectTypes.contains('item'),
  );
  if (movedNft) {
    return TxInsight(
      category: TxCategory.nftTransfer,
      title: '转移数字藏品',
      summary: '把一件数字藏品（NFT）转给了别人。',
      icon: Icons.auto_awesome_motion_outlined,
      accent: const Color(0xFFFFB020),
      highlights: _transferHighlights(tx),
    );
  }

  // ---- 6. 合约调用（通用） ----
  if (calls.isNotEmpty) {
    return TxInsight(
      category: TxCategory.moveCall,
      title: '调用合约',
      summary: '调用了链上某个合约的函数，一共 ${calls.length} 次调用。',
      icon: Icons.bolt_rounded,
      accent: const Color(0xFF4DA3FF),
      highlights: _callHighlights(tx),
    );
  }

  // ---- 7. 转账（默认） ----
  //
  // ⚠️ 链上 coinType 是**完整零填充地址**（0x0000...0002::sui::SUI），
  //    直接 contains('0x2::sui::SUI') 永远为 false —— 必须先归一化。
  final isSuiOnly = tx.changes.isNotEmpty &&
      tx.changes.every((c) => normalizeType(c.coinType).contains('0x2::sui::SUI'));
  return TxInsight(
    category: TxCategory.transfer,
    title: isSuiOnly ? 'SUI 转账' : '代币转账',
    summary: '把代币转给了另一个地址。',
    icon: Icons.north_east_rounded,
    accent: const Color(0xFF34D399),
    highlights: _transferHighlights(tx),
  );
}

/// 合约类交易要突出的：调用了哪个包的哪个函数。
List<(String, String)> _callHighlights(TransactionDetail tx) {
  final out = <(String, String)>[];
  for (final call in tx.moveCalls.take(4)) {
    out.add((call.module, '${call.module} :: ${call.function}'));
  }
  return out;
}

/// 转账类要突出的：给了谁。
///
/// ⚠️ 这里必须**按净额正负**区分发送方 / 接收方。
///
/// 之前无条件把所有 `tokenTransfers` 都标成「对象 / 接收方」，
/// 但 `tokenTransfers` 是 balanceChanges 里**每一个地址**的净额，
/// 包含**发送方自己**（净额为负）。
///
/// 结果就是用户看到的画面：
/// ```
/// 对象 / 接收方   0x243b98…（这其实是发送方自己）
/// 对象 / 接收方   0x45a5f8…（这才是接收方）
/// ```
/// 两行标签一模一样，而且第一行还是自己的地址 ——
/// 用户完全看不懂钱到底给了谁（「我向别人转账，怎么这样显示」）。
///
/// 现在按净额区分：负数是转出方，正数是接收方。
List<(String, String)> _transferHighlights(TransactionDetail tx) {
  final out = <(String, String)>[];
  final sender = tx.sender?.toLowerCase();
  for (final change in tx.tokenTransfers.take(4)) {
    final isSender = sender != null && change.owner.toLowerCase() == sender;
    if (isSender || change.amount.isNegative) {
      // 转出方：净值为负，或者就是发送方本人。
      out.add(('对象 / 发送方', change.owner));
    } else {
      out.add(('对象 / 接收方', change.owner));
    }
  }
  return out;
}

/// 铸造类要突出的：新建了什么对象。
List<(String, String)> _createdHighlights(TransactionDetail tx) {
  final out = <(String, String)>[];
  for (final change in tx.objectChanges.where((c) => c.created).take(4)) {
    out.add(('新对象', change.typeName));
  }
  return out;
}

/// 发布类要突出的：新包 ID 与模块数。
List<(String, String)> _packageHighlights(TransactionDetail tx) {
  final out = <(String, String)>[];
  for (final change in tx.objectChanges.where((c) => c.created).take(3)) {
    out.add(('新合约包', change.address));
    if (change.modules.isNotEmpty) {
      out.add(('模块数', '${change.modules.length}'));
    }
  }
  return out;
}
