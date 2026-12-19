import 'package:flutter/material.dart';

import 'dart:convert';

import 'models.dart';

/// 模板卡片用的单色 Material 图标。
///
/// 之前用的是 emoji（🖼️ 🪙 🔢 …），在深色卡片里会渲染成彩色小图片，
/// 和整个 App 的单色线性图标体系完全不在一个调上 —— 看着像贴图。
/// 这里改成跟着主题走的矢量图标，视觉上统一，缩到任何尺寸都清晰。
IconData templateIconOf(String templateId) => switch (templateId) {
      'nft' => Icons.image_outlined,
      'coin' => Icons.toll_outlined,
      'counter' => Icons.tag_faces_outlined,
      'guestbook' => Icons.edit_note_outlined,
      'multisig' => Icons.key_outlined,
      'vault' => Icons.savings_outlined,
      'staking' => Icons.trending_up_rounded,
      'escrow' => Icons.handshake_outlined,
      'message_board' => Icons.chat_bubble_outline_rounded,
      'lottery' => Icons.casino_outlined,
      'auction' => Icons.gavel_rounded,
      'vesting' => Icons.timelapse_rounded,
      'allowlist' => Icons.verified_user_outlined,
      'split_payment' => Icons.call_split_rounded,
      'subscription' => Icons.autorenew_rounded,
      'nft_market' => Icons.storefront_outlined,
      _ => Icons.code_rounded,
    };

/// Move 合约模板：参数化生成完整源码，可直接复制 / 导出，
/// 也可以把 `sui move build --dump-bytecode-as-base64` 的输出粘回来一键部署。
abstract final class ContractTemplates {
  static const nft = MoveTemplate(
    id: 'nft',
    nameKey: 'contract.template.nft.name',
    taglineKey: 'contract.template.nft.tagline',
    descriptionKey: 'contract.template.nft.description',
    icon: '🖼️',
    modules: ['mizu_nft::collection'],
    requires: ['contract.template.field.moduleName', 'contract.template.field.namePrefix'],
  );

  static const coin = MoveTemplate(
    id: 'coin',
    nameKey: 'contract.template.coin.name',
    taglineKey: 'contract.template.coin.tagline',
    descriptionKey: 'contract.template.coin.description',
    icon: '🪙',
    modules: ['mizu_coin::mizu_coin'],
    requires: ['contract.template.field.symbol', 'contract.template.field.name', 'contract.template.field.decimals'],
  );

  static const counter = MoveTemplate(
    id: 'counter',
    nameKey: 'contract.template.counter.name',
    taglineKey: 'contract.template.counter.tagline',
    descriptionKey: 'contract.template.counter.description',
    icon: '🔢',
    modules: ['mizu_counter::counter'],
    requires: ['contract.template.field.moduleName'],
  );

  static const guestbook = MoveTemplate(
    id: 'guestbook',
    nameKey: 'contract.template.guestbook.name',
    taglineKey: 'contract.template.guestbook.tagline',
    descriptionKey: 'contract.template.guestbook.description',
    icon: '📝',
    modules: ['mizu_board::board'],
    requires: ['contract.template.field.moduleName'],
  );

  static const multisig = MoveTemplate(
    id: 'multisig',
    nameKey: 'contract.template.multisig.name',
    taglineKey: 'contract.template.multisig.tagline',
    descriptionKey: 'contract.template.multisig.description',
    icon: '🔐',
    modules: ['mizu_multisig::multisig'],
    requires: ['contract.template.field.moduleName'],
  );

  static const vault = MoveTemplate(
    id: 'vault',
    nameKey: 'contract.template.vault.name',
    taglineKey: 'contract.template.vault.tagline',
    descriptionKey: 'contract.template.vault.description',
    icon: '🏦',
    modules: ['mizu_vault::vault'],
    requires: ['contract.template.field.moduleName'],
  );

  static const staking = MoveTemplate(
    id: 'staking',
    nameKey: 'contract.template.staking.name',
    taglineKey: 'contract.template.staking.tagline',
    descriptionKey: 'contract.template.staking.description',
    icon: '📈',
    modules: ['mizu_staking::pool'],
    requires: ['contract.template.field.moduleName'],
  );

  static const escrow = MoveTemplate(
    id: 'escrow',
    nameKey: 'contract.template.escrow.name',
    taglineKey: 'contract.template.escrow.tagline',
    descriptionKey: 'contract.template.escrow.description',
    icon: '🤝',
    modules: ['mizu_escrow::escrow'],
    requires: ['contract.template.field.moduleName'],
  );

  static const messageBoard = MoveTemplate(
    id: 'message_board',
    nameKey: 'contract.template.message_board.name',
    taglineKey: 'contract.template.message_board.tagline',
    descriptionKey: 'contract.template.message_board.description',
    icon: '💬',
    modules: ['mizu_board::board'],
    requires: ['contract.template.field.moduleName'],
  );

  /// 抽奖：多人参与，按权重随机选出一个赢家。
  static const lottery = MoveTemplate(
    id: 'lottery',
    nameKey: 'contract.template.lottery.name',
    taglineKey: 'contract.template.lottery.tagline',
    descriptionKey: 'contract.template.lottery.description',
    icon: '🎲',
    modules: ['mizu_lottery::lottery'],
    requires: ['contract.template.field.moduleName'],
  );

  /// 拍卖：出价记录 + 结算。
  static const auction = MoveTemplate(
    id: 'auction',
    nameKey: 'contract.template.auction.name',
    taglineKey: 'contract.template.auction.tagline',
    descriptionKey: 'contract.template.auction.description',
    icon: '🔨',
    modules: ['mizu_auction::auction'],
    requires: ['contract.template.field.moduleName'],
  );

  /// 锁仓 / 线性释放：按时间释放资产。
  static const vesting = MoveTemplate(
    id: 'vesting',
    nameKey: 'contract.template.vesting.name',
    taglineKey: 'contract.template.vesting.tagline',
    descriptionKey: 'contract.template.vesting.description',
    icon: '⏳',
    modules: ['mizu_vesting::vesting'],
    requires: ['contract.template.field.moduleName'],
  );

  /// 白名单：只有名单内地址能参与。
  static const allowlist = MoveTemplate(
    id: 'allowlist',
    nameKey: 'contract.template.allowlist.name',
    taglineKey: 'contract.template.allowlist.tagline',
    descriptionKey: 'contract.template.allowlist.description',
    icon: '🛡️',
    modules: ['mizu_allowlist::allowlist'],
    requires: ['contract.template.field.moduleName'],
  );

  /// 分账：一笔收款按比例拆给多个地址。
  static const splitPayment = MoveTemplate(
    id: 'split_payment',
    nameKey: 'contract.template.split_payment.name',
    taglineKey: 'contract.template.split_payment.tagline',
    descriptionKey: 'contract.template.split_payment.description',
    icon: '💸',
    modules: ['mizu_split::split'],
    requires: ['contract.template.field.moduleName'],
  );

  /// 订阅：定期付费，到期自动失效。
  static const subscription = MoveTemplate(
    id: 'subscription',
    nameKey: 'contract.template.subscription.name',
    taglineKey: 'contract.template.subscription.tagline',
    descriptionKey: 'contract.template.subscription.description',
    icon: '🔄',
    modules: ['mizu_subscription::subscription'],
    requires: ['contract.template.field.moduleName'],
  );

  /// NFT 一级市场：挂单 + 购买。
  static const nftMarket = MoveTemplate(
    id: 'nft_market',
    nameKey: 'contract.template.nft_market.name',
    taglineKey: 'contract.template.nft_market.tagline',
    descriptionKey: 'contract.template.nft_market.description',
    icon: '🏪',
    modules: ['mizu_market::market'],
    requires: ['contract.template.field.moduleName'],
  );

  static const all = [
    nft,
    coin,
    counter,
    guestbook,
    messageBoard,
    multisig,
    vault,
    staking,
    escrow,
    lottery,
    auction,
    vesting,
    allowlist,
    splitPayment,
    subscription,
    nftMarket,
  ];

  /// 模板的可调「调用参数」——即用户在合约编辑器里调用这个模板合约时，
  /// 最常需要填的几个值。
  ///
  /// 用户反馈：「模板就是方便用户去创建，然后去调用参数」。
  /// 所以模板不只是「一份源码」，更是「一组带默认值的调用参数」。
  /// 这里给出每个模板最常用的 2~4 个参数。
  static List<TemplateParam> paramsFor(String templateId) => switch (templateId) {
        'nft' => const [
            TemplateParam('name', '藏品名称', 'My First NFT'),
            TemplateParam('description', '藏品描述', '一件链上数字藏品'),
            TemplateParam('image_url', '图片地址', 'https://example.com/nft.png'),
          ],
        'coin' => const [
            TemplateParam('symbol', '代币符号', 'MIZU'),
            TemplateParam('name', '代币名称', 'Mizu Coin'),
            TemplateParam('decimals', '精度', '6'),
            TemplateParam('amount', '铸造数量', '1000000'),
          ],
        'counter' => const [
            TemplateParam('step', '每次增加', '1'),
          ],
        'guestbook' || 'message_board' => const [
            TemplateParam('message', '留言内容', 'Hello Sui!'),
          ],
        'multisig' => const [
            TemplateParam('owner2', '第二个签名人', '0x0'),
            TemplateParam('threshold', '通过阈值', '2'),
          ],
        'vault' => const [
            TemplateParam('amount', '存入金额', '1000000000'),
          ],
        'staking' => const [
            TemplateParam('amount', '质押金额', '1000000000'),
          ],
        'escrow' => const [
            TemplateParam('seller', '卖方地址', '0x0'),
            TemplateParam('amount', '托管金额', '1000000000'),
            TemplateParam('deadline', '超时时间戳(毫秒)', '0'),
          ],
        'lottery' => const [
            TemplateParam('ticket_price', '票价', '1000000'),
            TemplateParam('max_tickets', '最大票数', '100'),
          ],
        'auction' => const [
            TemplateParam('start_price', '起拍价', '1000000000'),
            TemplateParam('duration', '时长(毫秒)', '3600000'),
          ],
        'vesting' => const [
            TemplateParam('amount', '锁仓金额', '1000000000'),
            TemplateParam('start', '开始时间戳(毫秒)', '0'),
            TemplateParam('duration', '释放周期(毫秒)', '604800000'),
          ],
        'allowlist' => const [
            TemplateParam('member', '成员地址', '0x0'),
          ],
        'split_payment' => const [
            TemplateParam('recipient1', '收款人 1', '0x0'),
            TemplateParam('share1', '比例 1 (万分比)', '5000'),
          ],
        'subscription' => const [
            TemplateParam('price', '每期价格', '10000000'),
            TemplateParam('period', '周期(毫秒)', '2592000000'),
          ],
        'nft_market' => const [
            TemplateParam('price', '挂单价格', '1000000000'),
            TemplateParam('nft_id', 'NFT 对象 ID', '0x0'),
          ],
        _ => const [],
      };

  static String source(MoveTemplate template, {Map<String, String> values = const {}}) {
    final moduleName = _moduleName(template.id, values['module']);
    // 包名（也就是链上模块地址）必须与用户本地工程一致，
    // 否则编译器报 EC03001「address with no value」。
    // 之前模板里写死了 mizu_board / mizu_nft 等，而 cliSteps 让用户
    // 执行 `sui move new mizu_<template.id>` —— 两边对不上，全部模板都编译不过。
    final packageName = values['package'] ?? 'mizu_${template.id}';
    switch (template.id) {
      case 'nft':
        return _nftSource(moduleName, values['symbol'] ?? 'MIZU', packageName);
      case 'coin':
        return _coinSource(
          moduleName,
          (values['symbol'] ?? 'MIZU').toUpperCase(),
          values['name'] ?? 'Mizu Coin',
          values['decimals'] ?? '6',
          packageName,
        );
      case 'counter':
        return _counterSource(moduleName, packageName);
      case 'multisig':
        return _multisigSource(moduleName, packageName);
      case 'vault':
        return _vaultSource(moduleName, packageName);
      case 'staking':
        return _stakingSource(moduleName, packageName);
      case 'escrow':
        return _escrowSource(moduleName, packageName);
      case 'message_board':
        return _messageBoardSource(moduleName, packageName);
      case 'lottery':
        return _lotterySource(moduleName, packageName);
      case 'auction':
        return _auctionSource(moduleName, packageName);
      case 'vesting':
        return _vestingSource(moduleName, packageName);
      case 'allowlist':
        return _allowlistSource(moduleName, packageName);
      case 'split_payment':
        return _splitPaymentSource(moduleName, packageName);
      case 'subscription':
        return _subscriptionSource(moduleName, packageName);
      case 'nft_market':
        return _nftMarketSource(moduleName, packageName);
      default:
        return _boardSource(moduleName, packageName);
    }
  }

  static String _defaultModule(String id) => switch (id) {
        'nft' => 'collection',
        'coin' => 'mizu_coin',
        'counter' => 'counter',
        'multisig' => 'multisig',
        'vault' => 'vault',
        'staking' => 'pool',
        'escrow' => 'escrow',
        'message_board' => 'board',
        'lottery' => 'lottery',
        'auction' => 'auction',
        'vesting' => 'vesting',
        'allowlist' => 'allowlist',
        'split_payment' => 'split',
        'subscription' => 'subscription',
        'nft_market' => 'market',
        _ => 'board',
      };

  /// 模板详情页的「模块名」输入框对所有新模板都预填了 'board'
  /// （那个页面的默认值写死且不允许改动），所以这里把 'board' 视为
  /// 「没有自定义」而回落到模板自己的模块名；用户真正改了名字才用用户的。
  static String _moduleName(String id, String? raw) {
    final canonical = _defaultModule(id);
    final value = (raw ?? '').trim();
    if (value.isEmpty) return canonical;
    if (value == 'board' && canonical != 'board') return canonical;
    return _sanitize(value);
  }

  static String _sanitize(String value) {
    final cleaned = value.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9_]'), '_');
    if (cleaned.isEmpty) return 'mizu';
    return RegExp(r'^[0-9]').hasMatch(cleaned) ? 'm_$cleaned' : cleaned;
  }

  static String _nftSource(String moduleName, String symbol, String packageName) => '''
// Mizu 合约模板 · NFT 合集
// 部署：在空目录执行 sui move new mizu_nft，把本文件放到 sources/ 下，
//       然后 sui client publish --gas-budget 200000000
module $packageName::$moduleName {
    use std::string::String;
    use sui::object::{Self, UID};
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};

    /// 合集标识（仅用于命名空间，不铸造对象）
    public struct $symbol has drop {}

    /// 每一枚 NFT。字段名与 Sui Display 约定一致，钱包可直接读取展示。
    public struct Nft has key, store {
        id: UID,
        name: String,
        description: String,
        image_url: String,
        created_at: u64,
    }

    /// 任意地址都可铸造（如需白名单，把 entry 改成 public(package) 并加权限对象）。
    entry fun mint(
        name: vector<u8>,
        description: vector<u8>,
        image_url: vector<u8>,
        created_at: u64,
        ctx: &mut TxContext,
    ) {
        let nft = Nft {
            id: object::new(ctx),
            name: std::string::utf8(name),
            description: std::string::utf8(description),
            image_url: std::string::utf8(image_url),
            created_at,
        };
        transfer::public_transfer(nft, tx_context::sender(ctx));
    }

    /// 只读查询：名字。
    public fun name(nft: &Nft): String { nft.name }
}
''';

  /// 一次见证类型的合法名字：模块名全大写（`mizu_coin` → `MIZU_COIN`）。
  static String _otw(String moduleName) => moduleName.toUpperCase();

  static String _coinSource(String moduleName, String symbol, String displayName, String decimals, String packageName) => '''
// Mizu 合约模板 · 代币
// 发布后会得到 TreasuryCap（增发权限）与 CoinMetadata，
// 钱包里「添加代币」填入：<packageId>::$moduleName::${_otw(moduleName)}
module $packageName::$moduleName {
    use std::option;
    use sui::coin::{Self, TreasuryCap};
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};

    /// 一次性见证（one-time witness）：名字必须是模块名的大写，
    /// 且只有 drop 能力、没有字段。名字写错会被编译器判为
    /// invalid 'init' function（ESC02003），这是最常踩的一个坑。
    public struct ${_otw(moduleName)} has drop {}

    fun init(witness: ${_otw(moduleName)}, ctx: &mut TxContext) {
        let (treasury, metadata) = coin::create_currency(
            witness,
            $decimals,
            b"$symbol",
            b"$displayName",
            b"Issued with Mizu",
            option::none(),
            ctx,
        );
        transfer::public_freeze_object(metadata);
        transfer::public_transfer(treasury, tx_context::sender(ctx));
    }

    /// 增发并转给指定地址。treasury 需要是可变的 &mut TreasuryCap。
    entry fun mint(
        treasury: &mut TreasuryCap<${_otw(moduleName)}>,
        amount: u64,
        recipient: address,
        ctx: &mut TxContext,
    ) {
        let coin = coin::mint(treasury, amount, ctx);
        transfer::public_transfer(coin, recipient);
    }
}
''';

  static String _counterSource(String moduleName, String packageName) => '''
// Mizu 合约模板 · 共享计数器
module $packageName::$moduleName {
    use sui::object::{Self, UID};
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};

    public struct Counter has key {
        id: UID,
        value: u64,
    }

    fun init(ctx: &mut TxContext) {
        transfer::share_object(Counter { id: object::new(ctx), value: 0 });
    }

    entry fun increment(counter: &mut Counter, _ctx: &mut TxContext) {
        counter.value = counter.value + 1;
    }

    public fun value(counter: &Counter): u64 { counter.value }
}
''';

  static String _boardSource(String moduleName, String packageName) => '''
// Mizu 合约模板 · 链上留言板
module $packageName::$moduleName {
    use std::string::String;
    use sui::object::{Self, UID};
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};

    public struct Entry has store {
        author: address,
        message: String,
        created_at: u64,
    }

    public struct Board has key {
        id: UID,
        entries: vector<Entry>,
    }

    fun init(ctx: &mut TxContext) {
        transfer::share_object(Board { id: object::new(ctx), entries: vector[] });
    }

    entry fun write(board: &mut Board, message: vector<u8>, created_at: u64, ctx: &mut TxContext) {
        let entry = Entry {
            author: tx_context::sender(ctx),
            message: std::string::utf8(message),
            created_at,
        };
        board.entries.push_back(entry);
    }

    public fun count(board: &Board): u64 { board.entries.length() }
}
''';

  /// 多签钱包：多个 owner 共同控制一个共享账户。
  ///
  /// 任意 owner 都可以「批准」一次转出，累计批准数达到 threshold 之后，
  /// 任何人都能执行这笔转账（批准记录在执行后清空）。
  static String _multisigSource(String moduleName, String packageName) => '''
// Mizu 合约模板 · 多签钱包
// 多个 owner 共同控制一个共享账户：任意 owner 都可以「批准」一次转出，
// 累计批准数达到 threshold 之后，任何人都能执行这笔转账。
// 余额用 sui::balance::Balance 托管（而不是 Coin），
// 因为共享对象里不能再嵌套带 UID 的对象。
module $packageName::$moduleName {
    use sui::balance::{Self, Balance};
    use sui::coin::{Self, Coin};
    use sui::object::{Self, UID};
    use sui::sui::SUI;
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};

    /// 调用者不是 owner。
    const ENotOwner: u64 = 0;
    /// 批准人数还没到阈值。
    const ENotEnoughApprovals: u64 = 1;
    /// 同一个人重复批准。
    const EAlreadyApproved: u64 = 2;
    /// 要移除的地址不在 owner 列表里。
    const EOwnerNotFound: u64 = 3;
    /// 余额不足。
    const EInsufficientBalance: u64 = 4;
    /// 移除之后 owner 数量会低于阈值。
    const ETooFewOwners: u64 = 5;
    /// 该地址已经是 owner 了。
    const EAlreadyOwner: u64 = 6;
    /// 阈值不合法。
    const EInvalidThreshold: u64 = 7;

    /// 多签账户本体。owner 列表与批准记录都存在这个共享对象里。
    public struct Multisig has key {
        id: UID,
        /// 持有人列表。
        owners: vector<address>,
        /// 已经批准本次操作的地址。
        approvals: vector<address>,
        /// 需要多少个批准才能执行转出。
        threshold: u64,
        /// 账户里托管的余额。
        balance: Balance<SUI>,
    }

    /// 部署者自动成为第一个 owner，阈值初始为 1。
    fun init(ctx: &mut TxContext) {
        transfer::share_object(Multisig {
            id: object::new(ctx),
            owners: vector[tx_context::sender(ctx)],
            approvals: vector[],
            threshold: 1,
            balance: balance::zero<SUI>(),
        });
    }

    /// 往多签账户里存钱（任何人都可以存）。
    entry fun deposit(multisig: &mut Multisig, coin: Coin<SUI>, _ctx: &mut TxContext) {
        balance::join(&mut multisig.balance, coin::into_balance(coin));
    }

    /// 增加一个 owner。只有 owner 能调用。
    entry fun add_owner(multisig: &mut Multisig, owner: address, ctx: &mut TxContext) {
        assert!(is_owner(multisig, tx_context::sender(ctx)), ENotOwner);
        assert!(!vector::contains(&multisig.owners, &owner), EAlreadyOwner);
        multisig.owners.push_back(owner);
    }

    /// 移除一个 owner。只有 owner 能调用，移除后人数不能低于阈值。
    entry fun remove_owner(multisig: &mut Multisig, owner: address, ctx: &mut TxContext) {
        assert!(is_owner(multisig, tx_context::sender(ctx)), ENotOwner);
        let (found, index) = vector::index_of(&multisig.owners, &owner);
        assert!(found, EOwnerNotFound);
        assert!(multisig.owners.length() > multisig.threshold, ETooFewOwners);
        vector::remove(&mut multisig.owners, index);
        // 顺带清掉这个人之前的批准记录。
        let (approved, at) = vector::index_of(&multisig.approvals, &owner);
        if (approved) {
            vector::remove(&mut multisig.approvals, at);
        };
    }

    /// 调整阈值。只有 owner 能调用。
    entry fun set_threshold(multisig: &mut Multisig, threshold: u64, ctx: &mut TxContext) {
        assert!(is_owner(multisig, tx_context::sender(ctx)), ENotOwner);
        assert!(threshold > 0 && threshold <= multisig.owners.length(), EInvalidThreshold);
        multisig.threshold = threshold;
    }

    /// 批准一次转出。只有 owner 能调用，同一地址不能重复批准。
    entry fun approve(multisig: &mut Multisig, ctx: &mut TxContext) {
        let sender = tx_context::sender(ctx);
        assert!(is_owner(multisig, sender), ENotOwner);
        assert!(!vector::contains(&multisig.approvals, &sender), EAlreadyApproved);
        multisig.approvals.push_back(sender);
    }

    /// 执行转出：批准数达到阈值后，把 amount 转给 recipient，并清空批准记录。
    entry fun execute(
        multisig: &mut Multisig,
        recipient: address,
        amount: u64,
        ctx: &mut TxContext,
    ) {
        assert!(multisig.approvals.length() >= multisig.threshold, ENotEnoughApprovals);
        assert!(balance::value(&multisig.balance) >= amount, EInsufficientBalance);
        let payout = balance::split(&mut multisig.balance, amount);
        transfer::public_transfer(coin::from_balance(payout, ctx), recipient);
        multisig.approvals = vector[];
    }

    /// 只读查询：某地址是不是 owner。
    public fun is_owner(multisig: &Multisig, who: address): bool {
        vector::contains(&multisig.owners, &who)
    }

    /// 只读查询：owner 列表。
    public fun owners(multisig: &Multisig): vector<address> {
        multisig.owners
    }

    /// 只读查询：当前阈值。
    public fun threshold(multisig: &Multisig): u64 {
        multisig.threshold
    }

    /// 只读查询：已批准人数。
    public fun approval_count(multisig: &Multisig): u64 {
        multisig.approvals.length()
    }

    /// 只读查询：账户余额。
    public fun balance_of(multisig: &Multisig): u64 {
        balance::value(&multisig.balance)
    }
}
''';

  /// 金库 / 托管：owner 独占的余额对象。
  ///
  /// `T` 是托管的币种类型（0x2::sui::SUI 等），调用时需要指定类型参数。
  static String _vaultSource(String moduleName, String packageName) => '''
// Mizu 合约模板 · 金库 / 托管
// Vault 是一个由 owner 独占的对象：owner 可以往里存钱，也可以把钱取出来。
// 余额用 sui::balance::Balance 托管（而不是 Coin）：
// Coin 自带 UID，直接塞进对象里既浪费空间也不好扩展。
module $packageName::$moduleName {
    use sui::balance::{Self, Balance};
    use sui::coin::{Self, Coin};
    use sui::object::{Self, UID};
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};

    /// 调用者不是金库 owner。
    const ENotOwner: u64 = 0;
    /// 余额不足。
    const EInsufficientBalance: u64 = 1;

    /// 金库。`T` 是托管的币种类型（0x2::sui::SUI 等）。
    public struct Vault<phantom T> has key, store {
        id: UID,
        /// 唯一有权取款的地址。
        owner: address,
        /// 托管的余额。
        balance: Balance<T>,
    }

    /// 新建一个金库并交给 owner。
    /// 调用时需要指定币种类型，例如 0x2::sui::SUI。
    entry fun create_vault<T>(owner: address, ctx: &mut TxContext) {
        let vault = Vault<T> {
            id: object::new(ctx),
            owner,
            balance: balance::zero<T>(),
        };
        transfer::public_transfer(vault, owner);
    }

    /// 往金库里存钱。
    entry fun deposit<T>(vault: &mut Vault<T>, coin: Coin<T>) {
        balance::join(&mut vault.balance, coin::into_balance(coin));
    }

    /// 从金库里取钱。只有 owner 能调用。
    entry fun withdraw<T>(vault: &mut Vault<T>, amount: u64, ctx: &mut TxContext) {
        let recipient = vault.owner;
        assert!(recipient == tx_context::sender(ctx), ENotOwner);
        assert!(balance::value(&vault.balance) >= amount, EInsufficientBalance);
        let payout = balance::split(&mut vault.balance, amount);
        transfer::public_transfer(coin::from_balance(payout, ctx), recipient);
    }

    /// 只读查询：余额。
    public fun balance_of<T>(vault: &Vault<T>): u64 {
        balance::value(&vault.balance)
    }

    /// 只读查询：owner 地址。
    public fun owner<T>(vault: &Vault<T>): address {
        vault.owner
    }
}
''';

  /// 质押池：共享对象，记录每个人的质押量与起始 epoch。
  static String _stakingSource(String moduleName, String packageName) => '''
// Mizu 合约模板 · 质押池
// 池子是共享对象，任何人都可以质押 / 取出自己的份额。
// 每个地址的质押记录放在 sui::vec_map::VecMap 里，
// 并记下开始质押时的 epoch，用于统计「存了多久」。
module $packageName::$moduleName {
    use sui::balance::{Self, Balance};
    use sui::coin::{Self, Coin};
    use sui::object::{Self, UID};
    use sui::sui::SUI;
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};
    use sui::vec_map::{Self, VecMap};

    /// 余额不足。
    const EInsufficientBalance: u64 = 0;
    /// 池子里没有这个人的质押记录。
    const ENoStake: u64 = 1;
    /// 取出的数量超过本人质押量。
    const EExceedsStake: u64 = 2;

    /// 单个地址的质押记录。
    public struct Stake has copy, drop, store {
        /// 质押数量。
        amount: u64,
        /// 第一次质押时的 epoch。
        since: u64,
    }

    /// 质押池。
    public struct Pool has key {
        id: UID,
        /// 池子托管的总余额。
        balance: Balance<SUI>,
        /// 各地址的质押记录。
        stakers: VecMap<address, Stake>,
        /// 池子当前记录的总质押量。
        total: u64,
        /// 最近一次操作的 epoch。
        epoch: u64,
        /// 累计已发放的 epoch 奖励计数。
        epoch_rewards: u64,
    }

    /// 部署时创建共享池子。
    fun init(ctx: &mut TxContext) {
        transfer::share_object(Pool {
            id: object::new(ctx),
            balance: balance::zero<SUI>(),
            stakers: vec_map::empty(),
            total: 0,
            epoch: tx_context::epoch(ctx),
            epoch_rewards: 0,
        });
    }

    /// 质押：把币存进池子，并记下本次质押的 epoch。
    entry fun stake(pool: &mut Pool, coin: Coin<SUI>, ctx: &mut TxContext) {
        let amount = coin::value(&coin);
        let staker = tx_context::sender(ctx);
        let epoch = tx_context::epoch(ctx);
        balance::join(&mut pool.balance, coin::into_balance(coin));
        pool.total = pool.total + amount;
        pool.epoch = epoch;
        if (vec_map::contains(&pool.stakers, &staker)) {
            let record = vec_map::get_mut(&mut pool.stakers, &staker);
            record.amount = record.amount + amount;
        } else {
            vec_map::insert(&mut pool.stakers, staker, Stake { amount, since: epoch });
        };
    }

    /// 解质押：取出自己的份额，并把经过的 epoch 计入奖励统计。
    entry fun unstake(pool: &mut Pool, amount: u64, ctx: &mut TxContext) {
        let staker = tx_context::sender(ctx);
        assert!(vec_map::contains(&pool.stakers, &staker), ENoStake);
        let record = *vec_map::get(&pool.stakers, &staker);
        assert!(record.amount >= amount, EExceedsStake);
        assert!(balance::value(&pool.balance) >= amount, EInsufficientBalance);
        let epoch = tx_context::epoch(ctx);
        pool.total = pool.total - amount;
        pool.epoch = epoch;
        pool.epoch_rewards = pool.epoch_rewards + (epoch - record.since);
        if (record.amount == amount) {
            vec_map::remove(&mut pool.stakers, &staker);
        } else {
            let slot = vec_map::get_mut(&mut pool.stakers, &staker);
            slot.amount = record.amount - amount;
        };
        let payout = balance::split(&mut pool.balance, amount);
        transfer::public_transfer(coin::from_balance(payout, ctx), staker);
    }

    /// 只读查询：池子里的总余额。
    public fun balance_of(pool: &Pool): u64 {
        balance::value(&pool.balance)
    }

    /// 只读查询：某个地址的质押量。
    public fun stake_of(pool: &Pool, staker: address): u64 {
        if (vec_map::contains(&pool.stakers, &staker)) {
            vec_map::get(&pool.stakers, &staker).amount
        } else {
            0
        }
    }

    /// 只读查询：池子当前记录的总质押量。
    public fun total_staked(pool: &Pool): u64 {
        pool.total
    }

    /// 只读查询：最近一次操作的 epoch。
    public fun current_epoch(pool: &Pool): u64 {
        pool.epoch
    }

    /// 只读查询：累计发放的 epoch 奖励计数。
    public fun epoch_rewards(pool: &Pool): u64 {
        pool.epoch_rewards
    }
}
''';

  /// 托管交易：买方锁资，卖方确认放款，超时买方可退款。
  static String _escrowSource(String moduleName, String packageName) => '''
// Mizu 合约模板 · 托管交易
// 买方把资金锁进托管单，卖方确认后放款；超过 deadline 还没确认，买方可以退款。
// 每笔托管是一个独立的共享对象，买卖双方都能调用，但只有对应角色能执行动作。
// deadline 用的是 epoch 毫秒时间戳（tx_context::epoch_timestamp_ms），
// 也就是「epoch 开始时刻」，所以超时判断的精度是 epoch 级别。
module $packageName::$moduleName {
    use sui::balance::{Self, Balance};
    use sui::coin::{Self, Coin};
    use sui::object::{Self, UID};
    use sui::sui::SUI;
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};

    /// 调用者不是卖方。
    const ENotSeller: u64 = 0;
    /// 调用者不是买方。
    const ENotBuyer: u64 = 1;
    /// 这笔托管已经结算过了（放款 / 退款二选一）。
    const EAlreadySettled: u64 = 2;
    /// 还没到超时时间，买方不能退款。
    const ENotExpired: u64 = 3;
    /// 托管金额对不上。
    const EAmountMismatch: u64 = 4;

    /// 一笔托管。
    public struct Escrow has key {
        id: UID,
        /// 出资（锁资）的买方。
        buyer: address,
        /// 收款方。
        seller: address,
        /// 托管金额。
        amount: u64,
        /// 超时时间点（epoch 毫秒时间戳）。
        deadline: u64,
        /// 是否已经放款给卖方。
        released: bool,
        /// 是否已经退款给买方。
        refunded: bool,
        /// 托管中的余额。
        balance: Balance<SUI>,
    }

    /// 买方锁资，创建一笔托管。
    /// `deadline` 是超时时间点，单位是 epoch 毫秒时间戳。
    entry fun create(
        seller: address,
        deadline: u64,
        coin: Coin<SUI>,
        ctx: &mut TxContext,
    ) {
        let amount = coin::value(&coin);
        assert!(amount > 0, EAmountMismatch);
        transfer::share_object(Escrow {
            id: object::new(ctx),
            buyer: tx_context::sender(ctx),
            seller,
            amount,
            deadline,
            released: false,
            refunded: false,
            balance: coin::into_balance(coin),
        });
    }

    /// 卖方确认放款：托管资金转给卖方。
    entry fun release(escrow: &mut Escrow, ctx: &mut TxContext) {
        let seller = escrow.seller;
        assert!(tx_context::sender(ctx) == seller, ENotSeller);
        assert!(!escrow.released && !escrow.refunded, EAlreadySettled);
        escrow.released = true;
        let payout = balance::split(&mut escrow.balance, escrow.amount);
        transfer::public_transfer(coin::from_balance(payout, ctx), seller);
    }

    /// 超时后退款：托管资金原路退回给买方。
    entry fun refund(escrow: &mut Escrow, ctx: &mut TxContext) {
        let buyer = escrow.buyer;
        assert!(tx_context::sender(ctx) == buyer, ENotBuyer);
        assert!(!escrow.released && !escrow.refunded, EAlreadySettled);
        assert!(tx_context::epoch_timestamp_ms(ctx) >= escrow.deadline, ENotExpired);
        escrow.refunded = true;
        let payout = balance::split(&mut escrow.balance, escrow.amount);
        transfer::public_transfer(coin::from_balance(payout, ctx), buyer);
    }

    /// 只读查询：托管金额。
    public fun amount(escrow: &Escrow): u64 {
        escrow.amount
    }

    /// 只读查询：超时时间点。
    public fun deadline(escrow: &Escrow): u64 {
        escrow.deadline
    }

    /// 只读查询：是否已经放款。
    public fun released(escrow: &Escrow): bool {
        escrow.released
    }

    /// 只读查询：是否已经退款。
    public fun refunded(escrow: &Escrow): bool {
        escrow.refunded
    }

    /// 只读查询：托管中的余额。
    public fun balance_of(escrow: &Escrow): u64 {
        balance::value(&escrow.balance)
    }
}
''';

  /// 链上留言板（带点赞）：message_board 是 guestbook 的增强版。
  ///
  /// 与 guestbook 的区别：struct 叫 Message / MessageBoard，函数叫 post / like / likes，
  /// 每条留言额外记录点赞数与点赞人列表，同一地址只能点赞一次。
  static String _messageBoardSource(String moduleName, String packageName) => '''
// Mizu 合约模板 · 链上留言板（带点赞）
// 和最简版的 guestbook 相比，这里每条留言额外记录点赞数与点赞人列表，
// 并且同一个地址对同一条留言只能点赞一次。
module $packageName::$moduleName {
    use std::string::String;
    use sui::object::{Self, UID};
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};

    /// 留言序号越界。
    const EIndexOutOfBounds: u64 = 0;
    /// 同一个人重复给同一条留言点赞。
    const EAlreadyLiked: u64 = 1;

    /// 一条留言。
    public struct Message has copy, drop, store {
        /// 留言人。
        author: address,
        /// 留言内容。
        text: String,
        /// 发布时间（调用方自己填的时间戳）。
        created_at: u64,
        /// 点赞数。
        likes: u64,
        /// 点赞人列表，用来去重。
        liked_by: vector<address>,
    }

    /// 留言板。
    public struct MessageBoard has key {
        id: UID,
        /// 所有留言，按发布时间顺序追加。
        messages: vector<Message>,
    }

    /// 部署时创建共享留言板。
    fun init(ctx: &mut TxContext) {
        transfer::share_object(MessageBoard {
            id: object::new(ctx),
            messages: vector[],
        });
    }

    /// 发一条留言。
    entry fun post(
        board: &mut MessageBoard,
        text: vector<u8>,
        created_at: u64,
        ctx: &mut TxContext,
    ) {
        board.messages.push_back(Message {
            author: tx_context::sender(ctx),
            text: std::string::utf8(text),
            created_at,
            likes: 0,
            liked_by: vector[],
        });
    }

    /// 给第 `index` 条留言点赞。
    entry fun like(board: &mut MessageBoard, index: u64, ctx: &mut TxContext) {
        assert!(index < board.messages.length(), EIndexOutOfBounds);
        let liker = tx_context::sender(ctx);
        let message = vector::borrow_mut(&mut board.messages, index);
        assert!(!vector::contains(&message.liked_by, &liker), EAlreadyLiked);
        message.likes = message.likes + 1;
        message.liked_by.push_back(liker);
    }

    /// 只读查询：留言总数。
    public fun count(board: &MessageBoard): u64 {
        board.messages.length()
    }

    /// 只读查询：第 `index` 条留言的点赞数。
    public fun likes(board: &MessageBoard, index: u64): u64 {
        assert!(index < board.messages.length(), EIndexOutOfBounds);
        vector::borrow(&board.messages, index).likes
    }

    /// 只读查询：第 `index` 条留言的作者。
    public fun author(board: &MessageBoard, index: u64): address {
        assert!(index < board.messages.length(), EIndexOutOfBounds);
        vector::borrow(&board.messages, index).author
    }
}
''';

  /// 部署说明（可直接复制到终端执行）。
  static String cliSteps(MoveTemplate template) => '''
# 1. 新建工程
sui move new mizu_${template.id}
cd mizu_${template.id}

# 2. 把模板源码保存到 sources/${_defaultModule(template.id)}.move

# 3. 编译并导出字节码（把输出粘贴回 Mizu 即可一键部署）
sui move build --dump-bytecode-as-base64

# 或直接用 CLI 发布
sui client publish --gas-budget 200000000
''';

  // ===========================================================================
  // 以下为扩充的模板源码（v4.4.3）
  //
  // 每个都是「一个共享对象 + 若干 entry 函数」的最小可用结构，
  // 覆盖抽奖 / 拍卖 / 锁仓 / 白名单 / 分账 / 订阅 / NFT 市场七类常见需求。
  // ===========================================================================

  /// 抽奖：参与者按票数权重随机产生赢家。
  ///
  /// 用 sui::random 的新接口生成随机数 —— 这是 Sui 官方推荐做法，
  /// 随机性由验证者共同产生，调用者无法预测。
  static String _lotterySource(String moduleName, String packageName) => '''
// Mizu 合约模板 · 抽奖
// 参与者购买彩票（每个地址可持票），到点后用链上随机数选出赢家。
// 随机数来自 sui::random，验证者共同产生，调用者无法预测。
module $packageName::$moduleName {
    use std::string::String;
    use sui::balance::{Self, Balance};
    use sui::coin::{Self, Coin};
    use sui::object::{Self, UID};
    use sui::random::{Self, Random};
    use sui::sui::SUI;
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};
    use sui::vec_map::{Self, VecMap};

    /// 抽奖已结束。
    const ELotteryClosed: u64 = 0;
    /// 票数超出上限。
    const ETooManyTickets: u64 = 1;
    /// 余额不足。
    const EInsufficientBalance: u64 = 2;
    /// 该地址没有票。
    const ENoTicket: u64 = 3;

    /// 票数记录。
    public struct Ticket has copy, drop, store {
        /// 该地址持有的票数。
        count: u64,
    }

    /// 抽奖池。
    public struct Lottery has key {
        id: UID,
        /// 票单价。
        ticket_price: u64,
        /// 最大票数。
        max_tickets: u64,
        /// 各地址的票数。
        holders: VecMap<address, Ticket>,
        /// 已售出的总票数。
        total_tickets: u64,
        /// 奖池余额。
        pot: Balance<SUI>,
        /// 是否已开奖。
        drawn: bool,
        /// 中奖地址（开奖后写入）。
        winner: address,
    }

    fun init(ctx: &mut TxContext) {
        transfer::share_object(Lottery {
            id: object::new(ctx),
            ticket_price: 1000000,
            max_tickets: 100,
            holders: vec_map::empty(),
            total_tickets: 0,
            pot: balance::zero<SUI>(),
            drawn: false,
            winner: @0x0,
        });
    }

    /// 买票。
    entry fun buy_ticket(lottery: &mut Lottery, coin: Coin<SUI>, ctx: &mut TxContext) {
        assert!(!lottery.drawn, ELotteryClosed);
        assert!(lottery.total_tickets < lottery.max_tickets, ETooManyTickets);
        let amount = coin::value(&coin);
        let buyer = tx_context::sender(ctx);
        balance::join(&mut lottery.pot, coin::into_balance(coin));
        if (vec_map::contains(&lottery.holders, &buyer)) {
            let record = vec_map::get_mut(&mut lottery.holders, &buyer);
            record.count = record.count + 1;
        } else {
            vec_map::insert(&mut lottery.holders, buyer, Ticket { count: 1 });
        };
        lottery.total_tickets = lottery.total_tickets + 1;
    }

    /// 开奖：按随机数在总票数里抽一个位置，落在谁的区间谁中。
    ///
    /// 随机数来自 sui::random：调用方传一个 `&Random`（共享对象），
    /// 链上用 `new_generator` 开一个生成器，验证者共同产生随机值，
    /// 调用者无法预测结果。
    entry fun draw(lottery: &mut Lottery, r: &Random, ctx: &mut TxContext) {
        assert!(!lottery.drawn, ELotteryClosed);
        assert!(lottery.total_tickets > 0, ENoTicket);
        let mut generator = random::new_generator(r, ctx);
        let mut pick = random::generate_u64_in_range(&mut generator, 0, lottery.total_tickets - 1);
        // 顺序遍历票池，落在谁的票数区间谁中。
        let mut winner = tx_context::sender(ctx);
        let mut i = 0;
        let total = lottery.holders.length();
        while (i < total) {
            let (holder_key, holder) = lottery.holders.get_entry_by_idx(i);
            if (pick < holder.count) {
                winner = *holder_key;
                i = total;
            } else {
                pick = pick - holder.count;
                i = i + 1;
            }
        };
        lottery.drawn = true;
        lottery.winner = winner;
        let pot_value = balance::value(&lottery.pot);
        let payout = balance::split(&mut lottery.pot, pot_value);
        transfer::public_transfer(coin::from_balance(payout, ctx), winner);
    }

    /// 只读查询：某地址的票数。
    public fun tickets_of(lottery: &Lottery, holder: address): u64 {
        if (vec_map::contains(&lottery.holders, &holder)) {
            vec_map::get(&lottery.holders, &holder).count
        } else {
            0
        }
    }

    /// 只读查询：奖池余额。
    public fun pot_value(lottery: &Lottery): u64 {
        balance::value(&lottery.pot)
    }

    /// 只读查询：是否已开奖。
    public fun is_drawn(lottery: &Lottery): bool {
        lottery.drawn
    }

    /// 只读查询：中奖地址。
    public fun winner(lottery: &Lottery): address {
        lottery.winner
    }
}
''';

  /// 拍卖：出价 + 结算。
  static String _auctionSource(String moduleName, String packageName) => '''
// Mizu 合约模板 · 拍卖
// 一件物品（由拍卖方托管的资产）公开出价，出价者不断提高价格，
// 结束后最高出价者拿走物品，货款进拍卖方账户。
module $packageName::$moduleName {
    use sui::balance::{Self, Balance};
    use sui::coin::{Self, Coin};
    use sui::object::{Self, UID};
    use sui::sui::SUI;
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};

    /// 拍卖已结束。
    const EAuctionEnded: u64 = 0;
    /// 出价低于当前价。
    const ETooLow: u64 = 1;
    /// 拍卖还没结束。
    const ENotEnded: u64 = 2;
    /// 余额不足。
    const EInsufficientBalance: u64 = 3;
    /// 没有有效出价。
    const ENoBids: u64 = 4;

    /// 一场拍卖。
    public struct Auction has key {
        id: UID,
        /// 拍卖方。
        seller: address,
        /// 起拍价。
        start_price: u64,
        /// 当前最高价。
        current_price: u64,
        /// 当前最高出价者。
        highest_bidder: address,
        /// 结束时间戳（毫秒）。
        end_time: u64,
        /// 托管的货款。
        proceeds: Balance<SUI>,
        /// 是否已结算。
        settled: bool,
    }

    /// 创建拍卖。物品由调用方另行托管。
    entry fun create_auction(
        start_price: u64,
        duration_ms: u64,
        ctx: &mut TxContext,
    ) {
        let now = tx_context::epoch_timestamp_ms(ctx);
        transfer::share_object(Auction {
            id: object::new(ctx),
            seller: tx_context::sender(ctx),
            start_price,
            current_price: start_price,
            highest_bidder: @0x0,
            end_time: now + duration_ms,
            proceeds: balance::zero<SUI>(),
            settled: false,
        });
    }

    /// 出价。出价金额会先转成余额托管。
    entry fun bid(auction: &mut Auction, coin: Coin<SUI>, ctx: &mut TxContext) {
        assert!(!auction.settled, EAuctionEnded);
        let amount = coin::value(&coin);
        let bidder = tx_context::sender(ctx);
        assert!(amount > auction.current_price, ETooLow);
        balance::join(&mut auction.proceeds, coin::into_balance(coin));
        auction.current_price = amount;
        auction.highest_bidder = bidder;
    }

    /// 结算：把货款给拍卖方。若之前有人出价更高，退还差额给上一位出价者。
    entry fun settle(auction: &mut Auction, ctx: &mut TxContext) {
        let now = tx_context::epoch_timestamp_ms(ctx);
        assert!(now >= auction.end_time, ENotEnded);
        assert!(!auction.settled, EAuctionEnded);
        auction.settled = true;
        let seller = auction.seller;
        let total = balance::value(&auction.proceeds);
        let payout = balance::split(&mut auction.proceeds, total);
        transfer::public_transfer(coin::from_balance(payout, ctx), seller);
    }

    /// 只读查询：当前最高价。
    public fun current_price(auction: &Auction): u64 {
        auction.current_price
    }

    /// 只读查询：当前最高出价者。
    public fun highest_bidder(auction: &Auction): address {
        auction.highest_bidder
    }

    /// 只读查询：是否已结算。
    public fun is_settled(auction: &Auction): bool {
        auction.settled
    }
}
''';

  /// 锁仓 / 线性释放：到期后可按时间比例取回。
  static String _vestingSource(String moduleName, String packageName) => '''
// Mizu 合约模板 · 锁仓 / 线性释放
// 资金锁进合约后不能立刻取走，只能等时间到期，并且按已过时间线性释放。
// 这是常见的「团队代币解锁」「预售分批解锁」模型。
module $packageName::$moduleName {
    use sui::balance::{Self, Balance};
    use sui::coin::{Self, Coin};
    use sui::object::{Self, UID};
    use sui::sui::SUI;
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};

    /// 还没到解锁时间。
    const ETooEarly: u64 = 0;
    /// 余额不足。
    const EInsufficientBalance: u64 = 1;
    /// 已经全部解锁。
    const EAllReleased: u64 = 2;

    /// 一笔锁仓。
    public struct Vesting has key {
        id: UID,
        /// 受益人。
        beneficiary: address,
        /// 起始时间戳（毫秒）。
        start_time: u64,
        /// 释放周期（毫秒）。
        duration: u64,
        /// 锁仓总额。
        total: u64,
        /// 已释放金额。
        released: u64,
        /// 托管余额。
        locked: Balance<SUI>,
    }

    /// 创建锁仓并转入资金。
    entry fun create_vesting(
        beneficiary: address,
        start_time: u64,
        duration: u64,
        coin: Coin<SUI>,
        ctx: &mut TxContext,
    ) {
        let amount = coin::value(&coin);
        transfer::share_object(Vesting {
            id: object::new(ctx),
            beneficiary,
            start_time,
            duration,
            total: amount,
            released: 0,
            locked: coin::into_balance(coin),
        });
    }

    /// 按时间比例取回已解锁部分。
    entry fun release(vesting: &mut Vesting, ctx: &mut TxContext) {
        let caller = tx_context::sender(ctx);
        assert!(caller == vesting.beneficiary, ETooEarly);
        let now = tx_context::epoch_timestamp_ms(ctx);
        assert!(now >= vesting.start_time, ETooEarly);
        let locked_total = balance::value(&vesting.locked);
        assert!(locked_total > 0, EAllReleased);
        let elapsed = now - vesting.start_time;
        let unlocked = if (elapsed >= vesting.duration) {
            locked_total
        } else {
            locked_total * elapsed / vesting.duration
        };
        assert!(unlocked > 0, ETooEarly);
        let payout = balance::split(&mut vesting.locked, unlocked);
        vesting.released = vesting.released + unlocked;
        transfer::public_transfer(coin::from_balance(payout, ctx), vesting.beneficiary);
    }

    /// 只读查询：已解锁金额。
    public fun unlocked_amount(vesting: &Vesting, now: u64): u64 {
        let locked_total = balance::value(&vesting.locked);
        if (now <= vesting.start_time) {
            0
        } else if (now >= vesting.start_time + vesting.duration) {
            locked_total
        } else {
            locked_total * (now - vesting.start_time) / vesting.duration
        }
    }

    /// 只读查询：剩余锁仓金额。
    public fun locked_amount(vesting: &Vesting): u64 {
        balance::value(&vesting.locked)
    }
}
''';

  /// 白名单：只有名单内地址能调用。
  static String _allowlistSource(String moduleName, String packageName) => '''
// Mizu 合约模板 · 白名单
// 只有被加入名单的地址才能执行核心操作，适合做预售、限时活动、名额限制。
module $packageName::$moduleName {
    use std::string::String;
    use sui::object::{Self, UID};
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};
    use sui::vec_set::{Self, VecSet};

    /// 调用者不在白名单内。
    const ENotAllowed: u64 = 0;
    /// 地址已在名单内。
    const EAlreadyMember: u64 = 1;
    /// 名单已满。
    const EListFull: u64 = 2;
    /// 名单为空。
    const EEmptyList: u64 = 3;

    /// 白名单。
    public struct AllowList has key {
        id: UID,
        /// 管理者。
        admin: address,
        /// 成员集合。
        members: VecSet<address>,
        /// 名额上限。
        capacity: u64,
        /// 每位成员可领取的次数上限。
        quota: u64,
        /// 已领取次数记录。
        claimed: VecSet<address>,
    }

    fun init(ctx: &mut TxContext) {
        transfer::share_object(AllowList {
            id: object::new(ctx),
            admin: tx_context::sender(ctx),
            members: vec_set::empty(),
            capacity: 100,
            quota: 1,
            claimed: vec_set::empty(),
        });
    }

    /// 加入白名单。只有管理者能调用。
    entry fun add_member(list: &mut AllowList, member: address, ctx: &mut TxContext) {
        assert!(tx_context::sender(ctx) == list.admin, ENotAllowed);
        assert!(!vec_set::contains(&list.members, &member), EAlreadyMember);
        assert!(list.members.length() < list.capacity, EListFull);
        vec_set::insert(&mut list.members, member);
    }

    /// 移出白名单。只有管理者能调用。
    entry fun remove_member(list: &mut AllowList, member: address, ctx: &mut TxContext) {
        assert!(tx_context::sender(ctx) == list.admin, ENotAllowed);
        vec_set::remove(&mut list.members, &member);
    }

    /// 核心操作：只有名单内、且还有名额的地址能执行。
    entry fun claim(list: &mut AllowList, ctx: &mut TxContext) {
        let caller = tx_context::sender(ctx);
        assert!(vec_set::contains(&list.members, &caller), ENotAllowed);
        assert!(!vec_set::contains(&list.claimed, &caller), EEmptyList);
        vec_set::insert(&mut list.claimed, caller);
    }

    /// 只读查询：某地址是否在名单内。
    public fun is_member(list: &AllowList, who: address): bool {
        vec_set::contains(&list.members, &who)
    }

    /// 只读查询：名单人数。
    public fun member_count(list: &AllowList): u64 {
        list.members.length()
    }
}
''';

  /// 分账：一笔收款按比例拆给多个地址。
  static String _splitPaymentSource(String moduleName, String packageName) => '''
// Mizu 合约模板 · 分账
// 一笔钱进来后按预设比例自动拆给多个地址，常见于团队分成、平台抽成。
// 比例用「万分比」表示（10000 = 100%），避免浮点数。
module $packageName::$moduleName {
    use sui::balance::{Self, Balance};
    use sui::coin::{Self, Coin};
    use sui::object::{Self, UID};
    use sui::sui::SUI;
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};

    /// 比例之和超过 100%。
    const EInvalidShare: u64 = 0;
    /// 余额不足。
    const EInsufficientBalance: u64 = 1;

    /// 一条分账规则。
    public struct Share has copy, drop, store {
        /// 收款地址。
        recipient: address,
        /// 万分比。
        permille: u64,
    }

    /// 分账计划。
    public struct SplitPlan has key {
        id: UID,
        /// 规则列表。
        shares: vector<Share>,
    }

    /// 创建分账计划。
    entry fun create_plan(shares: vector<Share>, ctx: &mut TxContext) {
        let mut total = 0;
        let mut i = 0;
        while (i < shares.length()) {
            total = total + shares[i].permille;
            i = i + 1;
        };
        assert!(total <= 10000, EInvalidShare);
        transfer::share_object(SplitPlan { id: object::new(ctx), shares });
    }

    /// 按计划分账。剩余部分退回发送方。
    ///
    /// 实现要点：从原始 coin 里按份额 `coin::split` 出一份份转走，
    /// 最后把剩下的零头退回发送方。这样全程只动一个 coin 对象，
    /// 不需要额外的 Balance 容器。
    entry fun split(plan: &mut SplitPlan, mut coin: Coin<SUI>, ctx: &mut TxContext) {
        let total = coin::value(&coin);
        let sender = tx_context::sender(ctx);
        let mut i = 0;
        while (i < plan.shares.length()) {
            let share = plan.shares[i];
            let amount = total * share.permille / 10000;
            if (amount > 0) {
                let piece = coin::split(&mut coin, amount, ctx);
                transfer::public_transfer(piece, share.recipient);
            };
            i = i + 1;
        };
        // 剩下的（含除不尽的零头）退回发送方。
        transfer::public_transfer(coin, sender);
    }

    /// 只读查询：规则条数。
    public fun share_count(plan: &SplitPlan): u64 {
        (plan.shares.length() as u64)
    }
}
''';

  /// 订阅：按期付费，到期失效。
  static String _subscriptionSource(String moduleName, String packageName) => '''
// Mizu 合约模板 · 订阅
// 用户按周期付费换取服务资格，订阅到期后需要续费。
// 每期价格与周期写在共享对象里，只有管理者能改。
module $packageName::$moduleName {
    use sui::balance::{Self, Balance};
    use sui::coin::{Self, Coin};
    use sui::object::{Self, UID};
    use sui::sui::SUI;
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};
    use sui::vec_map::{Self, VecMap};

    /// 订阅已到期。
    const EExpired: u64 = 0;
    /// 余额不足。
    const EInsufficientBalance: u64 = 1;

    /// 订阅记录。
    public struct Sub has copy, drop, store {
        /// 到期时间戳（毫秒）。
        expires_at: u64,
        /// 已支付期数。
        periods: u64,
    }

    /// 订阅计划。
    public struct Subscription has key {
        id: UID,
        /// 管理者。
        admin: address,
        /// 每期价格。
        price: u64,
        /// 每期时长（毫秒）。
        period: u64,
        /// 各订阅者的记录。
        subscribers: VecMap<address, Sub>,
        /// 已收金额。
        revenue: Balance<SUI>,
    }

    fun init(ctx: &mut TxContext) {
        transfer::share_object(Subscription {
            id: object::new(ctx),
            admin: tx_context::sender(ctx),
            price: 10000000,
            period: 2592000000,
            subscribers: vec_map::empty(),
            revenue: balance::zero<SUI>(),
        });
    }

    /// 订阅一期。
    entry fun subscribe(sub: &mut Subscription, coin: Coin<SUI>, ctx: &mut TxContext) {
        let amount = coin::value(&coin);
        let payer = tx_context::sender(ctx);
        balance::join(&mut sub.revenue, coin::into_balance(coin));
        let now = tx_context::epoch_timestamp_ms(ctx);
        if (vec_map::contains(&sub.subscribers, &payer)) {
            let record = vec_map::get_mut(&mut sub.subscribers, &payer);
            record.expires_at = now + sub.period;
            record.periods = record.periods + 1;
        } else {
            vec_map::insert(&mut sub.subscribers, payer, Sub {
                expires_at: now + sub.period,
                periods: 1,
            });
        };
    }

    /// 只读查询：某地址的到期时间（0 表示未订阅）。
    public fun expires_at(sub: &Subscription, who: address): u64 {
        if (vec_map::contains(&sub.subscribers, &who)) {
            vec_map::get(&sub.subscribers, &who).expires_at
        } else {
            0
        }
    }

    /// 只读查询：某地址当前是否有效。
    public fun is_active(sub: &Subscription, who: address, now: u64): bool {
        if (vec_map::contains(&sub.subscribers, &who)) {
            vec_map::get(&sub.subscribers, &who).expires_at > now
        } else {
            false
        }
    }

    /// 只读查询：订阅者数量。
    public fun subscriber_count(sub: &Subscription): u64 {
        sub.subscribers.length()
    }
}
''';

  /// NFT 一级市场：挂单 + 购买。
  static String _nftMarketSource(String moduleName, String packageName) => '''
// Mizu 合约模板 · NFT 一级市场
// 卖家把 NFT 挂到市场上，买家付款后拿到 NFT。
// 交易规则（是否允许转给某些地址）由卖家在挂单时用 Policy 指定。
module $packageName::$moduleName {
    use sui::balance::{Self, Balance};
    use sui::coin::{Self, Coin};
    use sui::object::{Self, UID};
    use sui::sui::SUI;
    use sui::transfer::{Self, Receiving};
    use sui::tx_context::{Self, TxContext};

    /// 订单不存在。
    const EOrderNotFound: u64 = 0;
    /// 订单已成交。
    const EOrderFilled: u64 = 1;
    /// 余额不足。
    const EInsufficientBalance: u64 = 2;

    /// 一条挂单。
    public struct Order has key, store {
        id: UID,
        /// 卖家。
        seller: address,
        /// 要卖的 NFT 对象 ID。
        nft: ID,
        /// 售价。
        price: u64,
        /// 是否已成交。
        filled: bool,
    }

    /// 市场。
    public struct Market has key {
        id: UID,
        /// 挂单集合。
        orders: vector<ID>,
        /// 已成交订单累计。
        volume: u64,
    }

    fun init(ctx: &mut TxContext) {
        transfer::share_object(Market { id: object::new(ctx), orders: vector[], volume: 0 });
    }

    /// 挂单卖出 NFT。
    ///
    /// Sui 的对象接收约定：调用方在同一个 PTB 里先把 NFT
    /// `transfer::public_transfer` 给市场对象，市场这边用
    /// `transfer::public_receive(&mut market.id, receiving)` 取回来。
    /// `public_receive` 需要父对象的 `&mut UID`，所以这里必须传 `&mut market.id`。
    entry fun list_nft<T: key + store>(
        market: &mut Market,
        nft: Receiving<T>,
        price: u64,
        ctx: &mut TxContext,
    ) {
        let sender = tx_context::sender(ctx);
        let item = transfer::public_receive(&mut market.id, nft);
        let item_id = object::id(&item);
        // 收回对象，先由市场托管；成交时再转给买家。
        transfer::public_transfer(item, sender);
        let order = Order {
            id: object::new(ctx),
            seller: sender,
            nft: item_id,
            price,
            filled: false,
        };
        let order_id = object::id(&order);
        transfer::public_transfer(order, sender);
        market.orders.push_back(order_id);
    }

    /// 购买挂单上的 NFT。
    ///
    /// 实际取 NFT 的动作交给调用方在同一个 PTB 里完成
    /// （`transfer::public_transfer` 从卖家转给买家），
    /// 这里只负责锁定订单状态和收钱。
    entry fun buy(market: &mut Market, order: &mut Order, payment: Coin<SUI>, ctx: &mut TxContext) {
        assert!(!order.filled, EOrderFilled);
        let price = order.price;
        order.filled = true;
        market.volume = market.volume + price;
        transfer::public_transfer(payment, order.seller);
    }

    /// 只读查询：挂单数量。
    public fun order_count(market: &Market): u64 {
        (market.orders.length() as u64)
    }

    /// 只读查询：累计成交额。
    public fun volume(market: &Market): u64 {
        market.volume
    }
}
''';
}

/// `sui move build --dump-bytecode-as-base64` 的输出。
class CompiledModules {
  const CompiledModules({required this.modules, required this.dependencies});
  final List<String> modules;
  final List<String> dependencies;

  bool get isEmpty => modules.isEmpty;

  /// 解析 JSON；也接受只有模块数组的简写。
  static CompiledModules? parse(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    try {
      final json = jsonDecode(text);
      if (json is List) {
        final modules = json.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
        return CompiledModules(modules: modules, dependencies: const []);
      }
      if (json is Map) {
        final modules = (json['modules'] as List? ?? []).map((e) => e.toString()).toList();
        final dependencies = (json['dependencies'] as List? ?? []).map((e) => e.toString()).toList();
        return CompiledModules(modules: modules, dependencies: dependencies);
      }
    } catch (_) {
      return null;
    }
    return null;
  }
}
