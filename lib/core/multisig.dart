import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sui_dart/grpc/sui_grpc_client.dart';
import 'package:sui_dart/sui.dart';

import '../l10n/app_localizations.dart';
import 'models.dart';
import 'note_module.dart';
import 'secure_wallet.dart';

/// 设备内多签账户：由本机若干成员钱包的 Ed25519 公钥按 k-of-n 合成。
/// 多签账户本身不持有独立私钥——签名时向各成员钱包收集分签名后合成上链。
class MultisigAccount {
  const MultisigAccount({
    required this.address,
    required this.name,
    required this.threshold,
    required this.memberAddresses,
    required this.createdAt,
    this.memberWeights = const [],
    this.memberPubkeys = const [],
  });

  final String address;
  final String name;
  final int threshold;
  final List<String> memberAddresses;
  final String createdAt;

  /// 每个成员的权重（与 memberAddresses 一一对应，缺省全为 1）。
  /// 参考 Tron 多签的权限权重模型：累计权重 ≥ 阈值即可执行。
  final List<int> memberWeights;

  /// 每个成员的 Ed25519 公钥（base64），用于上链时重建完整 MultiSig 公钥组。
  final List<String> memberPubkeys;

  int weightOf(String memberAddress) {
    final index = memberAddresses.indexOf(memberAddress);
    if (index < 0 || index >= memberWeights.length) return 1;
    return memberWeights[index];
  }

  String? pubkeyOf(String memberAddress) {
    final index = memberAddresses.indexOf(memberAddress);
    if (index < 0 || index >= memberPubkeys.length) return null;
    return memberPubkeys[index];
  }

  Map<String, dynamic> toJson() => {
        'address': address,
        'name': name,
        'threshold': threshold,
        'members': memberAddresses,
        'createdAt': createdAt,
        'weights': memberWeights,
        'pubkeys': memberPubkeys,
      };

  factory MultisigAccount.fromJson(Map<String, dynamic> json) => MultisigAccount(
        address: json['address'] as String,
        name: json['name'] as String? ?? AppLocalizations.tOf('wallet.multisigName'),
        threshold: asInt(json['threshold'], 1),
        memberAddresses: ((json['members'] as List?) ?? []).cast<String>(),
        createdAt: json['createdAt'] as String? ?? '',
        memberWeights: ((json['weights'] as List?) ?? []).map((w) => asInt(w, 1)).toList(),
        memberPubkeys: ((json['pubkeys'] as List?) ?? []).cast<String>(),
      );
}

class MultisigService {
  MultisigService._();
  static final instance = MultisigService._();
  static const _key = 'mizu_multisig_accounts_v1';

  /// 最近一次多签转账里链上留言失败的原因（null = 成功/没写）。
  String? lastNoteError;

  Future<List<MultisigAccount>> list() async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getStringList(_key) ?? [];
    return raw
        .map((item) => MultisigAccount.fromJson(jsonDecode(item) as Map<String, dynamic>))
        .toList();
  }

  Future<void> _saveAll(List<MultisigAccount> accounts) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setStringList(
      _key,
      accounts.map((a) => jsonEncode(a.toJson())).toList(),
    );
  }

  /// 由成员助记词（或仅公钥）派生多签地址。
  /// [memberWeights] 与 [memberMnemonics] 一一对应（缺省全为 1）。
  Future<MultisigAccount> create({
    required String name,
    required List<String> memberMnemonics,
    required int threshold,
    List<int> memberWeights = const [],
  }) async {
    if (memberMnemonics.length < 2) {
      throw const VaultException('error.msNeedTwoMembers');
    }
    // 链上上限就是 10 个签名位；超过会由底层抛 ArgumentError（英文原文），
    // 在这之前拦住，给一句能看懂的话。
    if (memberMnemonics.length > 10) {
      throw const VaultException('error.msTooManyMembers');
    }
    final resolvedWeights = List<int>.generate(
      memberMnemonics.length,
      (index) => index < memberWeights.length ? memberWeights[index] : 1,
    );
    final totalWeight = resolvedWeights.fold(0, (sum, w) => sum + w);
    if (threshold < 1 || threshold > totalWeight) {
      throw VaultException('error.msThresholdRange', {'total': '$totalWeight'});
    }
    final accounts = memberMnemonics.map((mnemonic) {
      return SuiAccount.fromMnemonics(mnemonic, SignatureScheme.Ed25519);
    }).toList();
    final weights = resolvedWeights;
    if (weights.any((w) => w < 1 || w > 15)) {
      throw const VaultException('error.msMemberWeightRange');
    }
    final keys = [
      for (var index = 0; index < accounts.length; index++)
        PublicKeyWeight(weights[index], accounts[index].keyPair.getPublicKey()),
    ];
    final multiKey = MultiSigPublicKey.fromPublicKeys(threshold: threshold, publicKeys: keys);
    final address = multiKey.toSuiAddress();
    final memberAddresses = accounts.map((a) => a.getAddress()).toList();
    // 同一个私钥出现两次时，签名位图会让它各算一次权重 ——
    // 「2-of-2」实际上一个人就能签完，多签的意义直接消失。这里必须拦住。
    if (memberAddresses.toSet().length != memberAddresses.length) {
      throw const VaultException('error.msDuplicateMember');
    }
    final account = MultisigAccount(
      address: address,
      name: name,
      threshold: threshold,
      memberAddresses: memberAddresses,
      createdAt: DateTime.now().toIso8601String(),
      memberWeights: weights,
      memberPubkeys: accounts.map((a) => a.keyPair.getPublicKey().toBase64()).toList(),
    );
    final saved = await list();
    saved.removeWhere((a) => a.address == address);
    saved.add(account);
    await _saveAll(saved);
    return account;
  }

  Future<void> remove(String address) async {
    final accounts = await list();
    accounts.removeWhere((a) => a.address == address);
    await _saveAll(accounts);
  }

  /// 多签转账：按成员顺序收集分签名，凑齐阈值后合成并上链。
  /// [memberMnemonics] 必须覆盖达到阈值所需的最少成员。
  /// 带留言时在同一个 PTB 附加 mizu::note::note 调用（用第一个签名者发布/调用）。
  Future<String> sendSui({
    required MultisigAccount account,
    required String recipient,
    required BigInt amountMist,
    required List<String> memberMnemonics,
    required String network,
    String? memo,
    Future<void> Function(String digest, String memo)? onMemo,
  }) async {
    if (!isSuiAddress(recipient)) throw const VaultException('error.msInvalidRecipient');
    if (amountMist <= BigInt.zero) throw const VaultException('error.msAmountTooSmall');
    if (memberMnemonics.isEmpty) {
      throw const VaultException('error.msNeedSignature');
    }
    final signers = memberMnemonics
        .map((m) => SuiAccount.fromMnemonics(m, SignatureScheme.Ed25519))
        .toList();

    // 校验签名者确为多签成员
    final memberSet = account.memberAddresses.toSet();
    for (final signer in signers) {
      if (!memberSet.contains(signer.getAddress())) {
        throw VaultException('error.msNotMember', {'address': shortAddress(signer.getAddress())});
      }
    }

    // 重建完整 MultiSig 公钥组（地址由全部成员+权重派生，缺一不可）。
    // 旧版本账户没有存公钥时无法重建（地址必然对不上），明确拒绝而不是静默算错。
    final fullConfig = account.memberPubkeys.length == account.memberAddresses.length &&
        account.memberWeights.length == account.memberAddresses.length;
    if (!fullConfig) {
      throw const VaultException('error.msLegacyAccount');
    }
    final totalWeight = account.memberWeights.fold<int>(0, (sum, w) => sum + w);
    // 存储被改坏的账户不能拿去签名：阈值 0 会让「没签过」也满足条件，
    // 阈值超过总权重则永远凑不齐，两种都应该直接拒绝而不是链上碰运气。
    if (account.threshold < 1 || account.threshold > totalWeight) {
      throw VaultException('error.msThresholdRange', {'total': '$totalWeight'});
    }
    final keys = <PublicKeyWeight>[];
    for (var index = 0; index < account.memberAddresses.length; index++) {
      keys.add(PublicKeyWeight(account.memberWeights[index], Ed25519PublicKey.fromString(account.memberPubkeys[index])));
    }
    final multiKey = MultiSigPublicKey.fromPublicKeys(
      threshold: account.threshold,
      publicKeys: keys,
    );
    // 派生地址必须与账户地址一致，防止成员名单被篡改
    if (multiKey.toSuiAddress() != account.address) {
      throw const VaultException('error.msMemberMismatch');
    }


    final client = SuiGrpcClient(SuiGrpcClientOptions(
      baseUrl: switch (network) {
        'testnet' => 'fullnode.testnet.sui.io',
        'devnet' => 'fullnode.devnet.sui.io',
        _ => 'fullnode.mainnet.sui.io',
      },
      port: 443,
    ));
    try {
      // 按成员顺序贪心挑选签名者，直到累计权重达到阈值（权重模型，非数量模型）。
      // 必须早于构建交易：留言发布那一步要用「真正参与本次签名的人」去付 gas。
      final signerByAddress = {for (final s in signers) s.getAddress(): s};
      final chosen = <SuiAccount>[];
      var accumulated = 0;
      for (var index = 0; index < account.memberAddresses.length && accumulated < account.threshold; index++) {
        final member = account.memberAddresses[index];
        final signer = signerByAddress[member];
        if (signer == null) continue;
        chosen.add(signer);
        accumulated += account.memberWeights[index];
      }
      if (accumulated < account.threshold) {
        throw VaultException(
          'error.msWeightInsufficient',
          {'need': '${account.threshold}', 'have': '$accumulated'},
        );
      }
      final tx = Transaction();
      tx.setSender(account.address);
      // splitCoins 返回的是「coin 数组」，transferObjects 需要单个 coin：
      // 必须取 coin[0]（NestedResult），否则链上参数是整个数组，交易必然失败。
      final coin = tx.splitCoins(tx.gas, [amountMist]);
      tx.transferObjects([coin[0]], recipient);
      var memoAttached = false;
      if (memo != null && memo.trim().isNotEmpty) {
        memoAttached = await NoteModule.instance.attach(
          tx: tx,
          message: memo.trim(),
          // 发布 note 包是**另一笔单独的交易**，由某个成员自付 gas。
          // 必须用真正参与本次签名的人（chosen），而不是「用户先输入的那一个」：
          // 后者可能不在阈值集合里，甚至余额不足，白白让留言失败。
          sender: chosen.first.getAddress(),
          sign: (bytes) async => chosen.first.keyPair.signTransactionBlock(bytes).signature,
          client: client,
          network: network,
        );
        lastNoteError = memoAttached ? null : NoteModule.instance.lastError;
      } else {
        lastNoteError = null;
      }
      final bytes = await tx.build(BuildOptions(client: client.core));
      final partials = chosen
          .map((s) => s.keyPair.signTransactionBlock(bytes).signature)
          .toList();
      final combined = multiKey.combinePartialSignatures(partials);
      final result = await client.executeTransaction(
        bytes,
        [combined],
        include: const TransactionIncludeOptions(effects: true),
      );
      // 链上执行失败不会抛异常，必须检查 status，否则失败的交易会被
      // 当成成功返回 digest，用户以为多签已付款。
      if (!result.status.success) {
        final error = result.status.error;
        throw VaultException('error.msExecFailed', {'reason': error?.message ?? AppLocalizations.tOf('error.unknownReason')});
      }
      // 留言走统一的持久化通道，避免与 wallet_controller 的备注不一致。
      // 链上附加失败也要存：钱已经付了，用户写的字不该消失，
      // 详情页会用「已上链 / 本地备注」把真相标出来。
      if (memo != null && memo.trim().isNotEmpty) {
        // 交易已经上链，本地备注写不进去只能降级，不能把成功报成失败。
        try {
          await onMemo?.call(result.digest, memo.trim());
        } catch (_) {}
      }
      return result.digest;
    } on VaultException {
      // 已经翻成用户可读原因的，别再套一层「没有上链」。
      rethrow;
    } catch (error) {
      throw VaultException('error.msNotOnChain', {'reason': error.toString().split('\n').first});
    }
  }
}
