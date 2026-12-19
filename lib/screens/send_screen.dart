import '../widgets/sheets.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/currency.dart';
import '../core/models.dart';
import '../core/price_service.dart';
import '../core/sui_address.dart';
import '../core/sui_api.dart';
import '../core/suins.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/sign_auth.dart';
import 'detail_screen.dart';

/// 一行收款人。地址框里既可以直接填 0x 地址，也可以填 `alice.sui`。
///
/// 域名解析是**客户端**完成的：签名交易时只会用到 [resolvedAddress]，
/// 用户输入的域名永远不参与构造交易，只用来展示与复核。
class _RecipientEntry {
  final address = TextEditingController();
  final amount = TextEditingController();

  /// SuiNS 解析出的地址。null 表示这不是域名，或者还没解析成功。
  String? resolvedAddress;

  /// 规范化后的域名（`alice.sui`），用于确认页与错误提示。
  String? resolvedDomain;

  /// 最近一次解析结果，UI 据此显示「解析中 / 已解析 / 查不到」。
  SuiNameResult? nameResult;
  bool resolving = false;

  /// 防抖计时器：边打字边请求会打爆节点。
  Timer? debounce;

  /// 竞态序号：只有最后一次输入的解析结果才允许写回。
  int seq = 0;

  /// 真正用于转账的地址：域名走解析结果，否则走原始输入。
  String? get effectiveAddress {
    final raw = address.text.trim();
    final direct = normalizeSuiAddress(raw);
    if (direct != null) return direct;
    return resolvedAddress;
  }

  void dispose() {
    debounce?.cancel();
    address.dispose();
    amount.dispose();
  }
}

class SendScreen extends StatefulWidget {
  const SendScreen({
    super.key,
    required this.controller,
    required this.balances,
    this.initialCoinType,
    this.initialRecipient,
  });
  final WalletController controller;
  final List<TokenBalance> balances;

  /// 扫码得到的收款地址，直接填进第一个输入框，省掉手工复制粘贴。
  final String? initialRecipient;

  /// 从资产详情页进入时预选的币种。
  final String? initialCoinType;
  @override
  State<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends State<SendScreen> {
  final List<_RecipientEntry> entries = [_RecipientEntry()];
  final memo = TextEditingController();
  bool batch = false;
  bool busy = false;

  /// 正在做「签名前域名复核」。与 [busy] 分开，避免按钮提前显示「签名中」。
  bool _checkingName = false;
  String? error;
  String? digest;
  bool _sendFailed = false;
  List<(String, BigInt)>? _lastAttempt;
  String selectedCoinType = suiCoinType;
  final Set<String> knownAddresses = {};

  /// 金额输入单位：链上数量 / 法币金额。
  bool fiatMode = false;

  static final estimatedGas = BigInt.from(3000000);

  TokenBalance get _selectedBalance {
    for (final b in widget.balances) {
      if (normalizeCoinType(b.coinType) == normalizeCoinType(selectedCoinType)) return b;
    }
    return TokenBalance(coinType: selectedCoinType, rawBalance: '0');
  }

  TokenMeta get _selectedMeta => TokenRegistry.metaOf(selectedCoinType) ?? TokenMeta(symbol: displaySymbol(selectedCoinType));

  int get _decimals => coinDecimals(selectedCoinType);
  BigInt get _perUnit => BigInt.from(10).pow(_decimals);
  bool get _isSui => normalizeCoinType(selectedCoinType) == suiCoinType;

  Map<String, PriceQuote> _quotes = const {};

  /// 当前代币的美元单价（拿不到返回 null，法币相关 UI 自动降级）。
  double? get _unitUsd => _quotes[normalizeCoinType(selectedCoinType)]?.usd;

  /// 当前代币的法币单价（已按设置里的法币换算）。
  double? get _unitLocal {
    final usd = _unitUsd;
    if (usd == null || usd <= 0) return null;
    return Money.convert(usd);
  }

  @override
  void initState() {
    super.initState();
    if (widget.initialCoinType != null) {
      selectedCoinType = widget.initialCoinType!;
    }
    if (widget.initialRecipient != null && widget.initialRecipient!.isNotEmpty) {
      entries.first.address.text = widget.initialRecipient!;
      // 扫码/外部唤起拿到的可能就是 `alice.sui`，进页面先解一次。
      if (SuiNs.looksLikeName(widget.initialRecipient!)) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _resolveEntry(entries.first));
      }
    }
    _loadPrice();
    // 已交互过的地址视为“熟地址”，首次转账给陌生地址时提示风险
    SuiApi.instance.transactions(address: widget.controller.address, network: widget.controller.network, count: 30).then((page) {
      for (final item in page.items) {
        if (item.sender != null && item.sender != widget.controller.address) {
          knownAddresses.add(item.sender!);
        }
      }
    }).catchError((_) {});
  }

  /// 行情用来显示「≈ 法币」，拿不到就不显示，不影响转账本身。
  void _loadPrice() {
    PriceService.fetchAll(extra: [(selectedCoinType, _selectedMeta.symbol)]).then((quotes) {
      if (!mounted) return;
      setState(() => _quotes = quotes);
    }).catchError((_) {});
  }

  /// 解析金额为最小单位整数（BigInt）。
  /// 小数位超过该代币精度时直接判为无效 —— 静默截断会篡改用户填写的金额。
  BigInt? _parseAmount(String value) {
    final input = value.trim();
    if (!RegExp(r'^\d+(\.\d+)?$').hasMatch(input)) return null;
    final parts = input.split('.');
    if (parts.length > 1 && parts[1].length > _decimals) return null;
    final whole = BigInt.parse(parts[0]) * _perUnit;
    final fraction = parts.length == 1 ? '' : parts[1].padRight(_decimals, '0');
    return whole + BigInt.parse(fraction.isEmpty ? '0' : fraction);
  }

  /// 按当前单位解析某一行的金额；法币模式先按单价折回链上数量。
  BigInt? _parseEntryAmount(_RecipientEntry entry) {
    if (!fiatMode) return _parseAmount(entry.amount.text);
    final local = double.tryParse(entry.amount.text.trim());
    final unit = _unitLocal;
    if (local == null || local <= 0 || unit == null) return null;
    final raw = (local / unit * math.pow(10, _decimals)).round();
    if (raw <= 0) return null;
    return BigInt.from(raw);
  }

  /// 供输入框下方展示：法币模式下折算成币数量。
  String? _entryCoinHint(_RecipientEntry entry) {
    if (!fiatMode) return null;
    final raw = _parseEntryAmount(entry);
    if (raw == null) return null;
    return '≈ ${formatMist(raw.toString(), coinType: selectedCoinType)} ${_selectedMeta.symbol}';
  }

  double? _entryFiatValue(_RecipientEntry entry) {
    final raw = _parseEntryAmount(entry);
    final unit = _unitUsd;
    if (raw == null || unit == null) return null;
    return mistToDouble(raw.toString(), coinType: selectedCoinType) * unit;
  }

  /// 当前所有行的合计（链上最小单位），非法输入按 0 计。
  BigInt get _totalRaw => entries.fold<BigInt>(
        BigInt.zero,
        (sum, entry) => sum + (_parseEntryAmount(entry) ?? BigInt.zero),
      );

  Future<void> _pickToken() async {
    final selected = await showLiquidSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          children: [
            Text(context.tr('swap.selectToken'), style: sheetContext.text.titleLarge?.copyWith(fontWeight: FontWeight.w900)),
            const SizedBox(height: 14),
            for (final b in widget.balances)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: TokenAvatar(symbol: displaySymbol(b.coinType), iconUrl: TokenRegistry.metaOf(b.coinType)?.iconUrl, coinType: b.coinType, size: 40),
                title: Text(displaySymbol(b.coinType), style: const TextStyle(fontWeight: FontWeight.w800)),
                subtitle: Text(b.formatted, style: TextStyle(fontSize: 12, color: sheetContext.colors.onSurfaceVariant)),
                trailing: normalizeCoinType(b.coinType) == normalizeCoinType(selectedCoinType)
                    ? Icon(Icons.check_circle_rounded, color: context.tone.success)
                    : null,
                onTap: () => Navigator.pop(sheetContext, b.coinType),
              ),
          ],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    setState(() {
      selectedCoinType = selected;
      // 非 SUI 代币不支持批量（批量走单笔 gas 拆分，仅 SUI）。
      // 必须同时清掉多余的收款人：否则确认弹窗会按 N 个收款人展示总额，
      // 但实际只发第一个，用户以为全部已发出 —— 资金安全事故。
      if (normalizeCoinType(selected) != suiCoinType) {
        batch = false;
        fiatMode = false;
        while (entries.length > 1) {
          entries.removeLast().dispose();
        }
      }
      for (final e in entries) {
        e.amount.clear();
      }
      error = null;
    });
    _loadPrice();
  }

  /// 切换输入单位时把已填数字一起换算，避免用户重新输一遍。
  void _setUnit(bool toFiat) {
    if (fiatMode == toFiat) return;
    final unit = _unitLocal;
    if (toFiat && (unit == null || unit <= 0)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('send.noPriceFiatInput'))),
      );
      return;
    }
    setState(() {
      for (final entry in entries) {
        final value = double.tryParse(entry.amount.text.trim());
        if (value == null || value <= 0) continue;
        entry.amount.text = toFiat
            ? (value * unit!).toStringAsFixed(Money.currency.decimals)
            : _trimNumber(value / unit!, _decimals);
        entry.amount.selection = TextSelection.collapsed(offset: entry.amount.text.length);
      }
      fiatMode = toFiat;
      error = null;
    });
  }

  static String _trimNumber(double value, int decimals) {
    if (value <= 0) return '';
    final text = value.toStringAsFixed(decimals.clamp(0, 9));
    return text.contains('.') ? text.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '') : text;
  }

  /// 可发送上限：SUI 要预留 gas，其他币种直接取余额。
  BigInt _maxSendable() {
    final available = BigInt.tryParse(_selectedBalance.rawBalance) ?? BigInt.zero;
    if (!_isSui) return available;
    final left = available - estimatedGas;
    return left.isNegative ? BigInt.zero : left;
  }

  void _fillMax(int index) {
    final max = _maxSendable();
    if (max <= BigInt.zero) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(_isSui ? context.tr('send.insufficientGas') : context.tr('send.insufficient'))),
      );
      return;
    }
    final unit = _unitLocal;
    if (fiatMode && unit == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(context.tr('send.noPriceFiatFill'))),
      );
      return;
    }
    final coinAmount = mistToDouble(max.toString(), coinType: selectedCoinType);
    setState(() {
      entries[index].amount.text = fiatMode
          ? (coinAmount * unit!).toStringAsFixed(Money.currency.decimals)
          : formatMist(max.toString(), coinType: selectedCoinType).replaceAll(',', '');
      entries[index].amount.selection = TextSelection.collapsed(offset: entries[index].amount.text.length);
      error = null;
    });
  }

  // ===========================================================================
  // SuiNS：`alice.sui` → 0x 地址
  //
  // 解析只发生在客户端。交易体里写进去的永远是解析后的地址，
  // 用户输入的域名字符串不会进入任何 PTB —— 域名服务挂了也转不走钱，
  // 只是解析不出来而已。
  // ===========================================================================

  /// 输入框每次变化：作废旧结果，域名则起一个 420ms 防抖。
  void _onAddressChanged(_RecipientEntry entry) {
    entry.debounce?.cancel();
    entry.seq++;
    final text = entry.address.text.trim();
    final alreadyAddress = normalizeSuiAddress(text) != null;
    setState(() {
      entry.resolvedAddress = null;
      entry.resolvedDomain = null;
      entry.nameResult = null;
      entry.resolving = false;
      error = null;
    });
    if (alreadyAddress || !SuiNs.looksLikeName(text)) return;
    final token = entry.seq;
    entry.debounce = Timer(const Duration(milliseconds: 420), () => _resolveEntry(entry, seq: token));
  }

  /// 真正打请求。[seq] 用来丢弃过期结果（用户改得快时会有多个在飞）。
  Future<void> _resolveEntry(_RecipientEntry entry, {int? seq}) async {
    final token = seq ?? ++entry.seq;
    final text = entry.address.text.trim();
    if (normalizeSuiAddress(text) != null || !SuiNs.looksLikeName(text)) return;
    if (mounted) {
      setState(() {
        entry.resolving = true;
        entry.nameResult = null;
        entry.resolvedAddress = null;
        entry.resolvedDomain = null;
      });
    }
    final result = await SuiNs.resolve(text, network: widget.controller.network);
    if (!mounted || entry.seq != token) return;
    setState(() {
      entry.resolving = false;
      entry.nameResult = result;
      entry.resolvedAddress = result.isOk ? result.address : null;
      entry.resolvedDomain = result.isOk ? result.domain : null;
    });
  }

  /// 地址即时校验：只在有确定结论时提示，解析中不飘红。
  String? _addressError(_RecipientEntry entry) {
    final text = entry.address.text.trim();
    if (text.isEmpty) return null;
    if (normalizeSuiAddress(text) != null) return null;
    if (SuiNs.looksLikeName(text)) {
      if (entry.resolving) return null;
      final result = entry.nameResult;
      if (result == null) return null;
      switch (result.status) {
        case SuiNameStatus.ok:
          return null;
        case SuiNameStatus.notFound:
          return context.trArgs('send.nameNotFound', {'name': text.toLowerCase()});
        case SuiNameStatus.expired:
          return context.tr('send.nameExpired');
        case SuiNameStatus.noAddress:
          return context.tr('send.nameNoAddress');
        case SuiNameStatus.unsupported:
          return context.tr('send.nameSubUnsupported');
        case SuiNameStatus.network:
          return context.tr('send.nameNetwork');
        case SuiNameStatus.invalid:
          return context.tr('send.nameInvalid');
      }
    }
    // 只有长度够了才报格式错误，避免刚敲两个字符就飘红
    if (text.length < 10) return null;
    return context.tr('send.invalidAddress');
  }

  /// 输入框下方的解析状态行：解析中 / 已解析到哪个地址。
  String? _addressHelper(_RecipientEntry entry) {
    final text = entry.address.text.trim();
    if (normalizeSuiAddress(text) != null) return null;
    if (entry.resolving) {
      return context.trArgs('send.nameResolving', {'name': text.toLowerCase()});
    }
    final result = entry.nameResult;
    if (result != null && result.isOk) {
      return '${result.domain} → ${shortSuiAddress(result.address, head: 8, tail: 6)}';
    }
    // 只敲了 `alice` 这种：提醒补后缀，而不是等到点发送才报「地址格式不正确」。
    if (!text.startsWith('0x') && !text.contains('.') && text.length >= 3) {
      return context.tr('send.nameNeedSuffix');
    }
    return null;
  }

  /// 解析成功时 helper 用绿色，其余保持默认灰度。
  bool _addressHelperResolved(_RecipientEntry entry) =>
      entry.nameResult?.isOk == true && !entry.resolving;

  List<(String, BigInt)>? _collect() {
    final result = <(String, BigInt)>[];
    final seen = <String>{};
    // 非 SUI 代币只支持单笔收款人：底层 sendToken 只会发第一个收款人。
    if (entries.length > 1 && !_isSui) {
      setState(() => error = context.tr('send.multiSuiOnly'));
      return null;
    }
    if (fiatMode && _unitLocal == null) {
      setState(() => error = context.tr('send.noPriceSwitchHint'));
      return null;
    }
    for (final entry in entries) {
      final address = entry.effectiveAddress;
      if (address == null) {
        if (SuiNs.looksLikeName(entry.address.text)) {
          // 防抖还没触发时 nameResult 仍是 null：这是「正在解析」，
          // 不能说成「链上没有这个域名」——用户会以为名字失效了。
          final pending = entry.resolving || entry.nameResult == null;
          setState(() => error = pending
              ? context.trArgs('send.nameResolving', {'name': entry.address.text.trim().toLowerCase()})
              : _addressError(entry) ?? context.trArgs('send.nameNotFound', {'name': entry.address.text.trim().toLowerCase()}));
        } else {
          setState(() => error = context.tr('send.invalidAddress'));
        }
        return null;
      }
      final amount = _parseEntryAmount(entry);
      if (amount == null || amount <= BigInt.zero) {
        setState(() => error = context.tr('send.invalidAmount'));
        return null;
      }
      if (!seen.add(address)) {
        setState(() => error = context.tr('send.duplicateAddress'));
        return null;
      }
      result.add((address, amount));
    }
    final total = result.fold<BigInt>(BigInt.zero, (sum, item) => sum + item.$2);
    final available = BigInt.tryParse(_selectedBalance.rawBalance) ?? BigInt.zero;
    final needed = _isSui ? total + estimatedGas : total;
    if (needed > available) {
      setState(() => error = _isSui && total <= available
          ? context.trArgs('send.insufficientReserve', {
              'gas': formatMist(estimatedGas.toString()),
            })
          : context.tr('send.insufficient'));
      return null;
    }
    return result;
  }

  /// 签名前复核域名指向。
  ///
  /// SuiNS 的名字可以在任意时刻改指向，用户从「看到 alice.sui」到「按下确认」
  /// 之间可能隔着几分钟。这里强制跳过缓存重查一次：地址变了就中止并摊开新地址，
  /// 而不是让用户把钱转给一个他没核对过的账户。
  Future<bool> _revalidateNames() async {
    for (final entry in entries) {
      if (entry.resolvedDomain == null) continue;
      final fresh = await SuiNs.resolve(
        entry.address.text,
        network: widget.controller.network,
        forceRefresh: true,
      );
      if (!mounted) return false;
      if (fresh.isOk && fresh.address == entry.resolvedAddress) continue;
      setState(() {
        entry.nameResult = fresh;
        entry.resolvedAddress = fresh.isOk ? fresh.address : null;
        entry.resolvedDomain = fresh.isOk ? fresh.domain : null;
        error = fresh.isOk
            ? context.trArgs('send.nameChanged', {'name': entry.address.text.trim().toLowerCase()})
            : context.tr('send.nameExpired');
      });
      return false;
    }
    return true;
  }

  Future<void> review() async {
    if (busy || _checkingName) return;
    if (entries.any((entry) => entry.resolvedDomain != null)) {
      setState(() => _checkingName = true);
      final ok = await _revalidateNames();
      if (!mounted) return;
      setState(() => _checkingName = false);
      if (!ok) return;
    }
    if (!mounted) return;
    _sendFailed = false;
    _lastAttempt = null;
    final collected = _collect();
    if (collected == null) return;
    setState(() => error = null);
    final total = collected.fold<BigInt>(BigInt.zero, (sum, item) => sum + item.$2);
    final newAddresses = collected.where((item) => !knownAddresses.contains(item.$1)).toList();
    final symbol = _selectedMeta.symbol;
    final totalCoin = formatMist(total.toString(), coinType: selectedCoinType);
    final totalFiat = mistToDouble(total.toString(), coinType: selectedCoinType) * (_unitUsd ?? 0);

    final confirmed = await showLiquidSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheetContext) => Padding(
        padding: EdgeInsets.fromLTRB(22, 0, 22, MediaQuery.of(sheetContext).viewInsets.bottom + 24),
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(context.tr('send.confirm'), style: sheetContext.text.headlineSmall?.copyWith(fontWeight: FontWeight.w900)),
              const SizedBox(height: 8),
              Text(context.tr('send.reviewSub'), style: TextStyle(color: sheetContext.colors.onSurfaceVariant, height: 1.45)),
              const SizedBox(height: 18),
              GlassCard(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                child: Column(
                  children: [
                    for (var i = 0; i < collected.length; i++) ...[
                      if (i > 0) const Divider(),
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    collected.length > 1 ? context.tr('send.recipientN').replaceAll('{n}', '${i + 1}') : context.tr('send.recipientLabel'),
                                    style: TextStyle(fontSize: 11, color: sheetContext.colors.onSurfaceVariant),
                                  ),
                                  const SizedBox(height: 3),
                                  if (i < entries.length && entries[i].resolvedDomain != null) ...[
                                    // 域名和地址都摊开：签名前用户必须能看见「名字最终指向谁」。
                                    Text(
                                      entries[i].resolvedDomain!,
                                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      shortAddress(collected[i].$1, head: 12, tail: 10),
                                      style: TextStyle(fontFamily: 'monospace', fontSize: 11.5, color: sheetContext.colors.onSurfaceVariant),
                                    ),
                                  ] else
                                    Text(shortAddress(collected[i].$1, head: 10, tail: 8), style: const TextStyle(fontFamily: 'monospace', fontSize: 13, fontWeight: FontWeight.w700)),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${formatMist(collected[i].$2.toString(), coinType: selectedCoinType)} $symbol',
                              style: context.money(13.5),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const Divider(),
                    DetailRow(label: context.tr('send.totalAmount'), value: '$totalCoin $symbol'),
                    if (_unitUsd != null && _unitUsd! > 0)
                      DetailRow(label: context.tr('send.approxValue'), value: Money.format(totalFiat)),
                    const Divider(),
                    DetailRow(label: context.tr('send.networkLabel'), value: 'Sui ${widget.controller.network}'),
                    DetailRow(
                      label: context.tr('send.fee'),
                      value: '≈ ${formatMist(estimatedGas.toString())} SUI',
                    ),
                    if (_isSui) ...[
                      const Divider(),
                      DetailRow(
                        label: context.tr('send.totalDebit'),
                        value: '${formatMist((total + estimatedGas).toString(), coinType: suiCoinType)} SUI',
                        valueColor: context.tone.text,
                      ),
                    ],
                    if (memo.text.trim().isNotEmpty) ...[
                      const Divider(),
                      DetailRow(label: context.tr('send.memo'), value: memo.text.trim()),
                    ],
                  ],
                ),
              ),
              if (newAddresses.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: context.tone.warning.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.warning_amber_rounded, size: 18, color: context.tone.warning),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${context.tr('send.newAddress')} (${newAddresses.length})',
                          style: TextStyle(fontSize: 12, height: 1.45, color: context.tone.warning),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 18),
              FilledButton.icon(
                onPressed: () => Navigator.pop(sheetContext, true),
                icon: const Icon(Icons.verified_user_outlined),
                label: Text(context.tr('send.confirmSign')),
                style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 56)),
              ),
              const SizedBox(height: 8),
              Center(child: TextButton(onPressed: () => Navigator.pop(sheetContext, false), child: Text(sheetContext.tr('common.cancel')))),
            ],
          ),
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    // 应用内安全键盘输入密码（不经系统输入法）
    final password = await SignAuth.ask(
      context,
      widget.controller,
      title: context.tr('send.passwordHint'),
      subtitle: context.tr('kb.subtitle'),
      confirmLabel: context.tr('send.confirmSign'),
    );
    if (password == null || password.isEmpty || !mounted) return;

    await _submit(collected, password);
  }

  /// 提交交易：失败保留表单与参数，用户可以直接重试。
  Future<void> _submit(List<(String, BigInt)> collected, String password) async {
    setState(() {
      busy = true;
      error = null;
      _sendFailed = false;
      _lastAttempt = collected;
    });
    try {
      final memoText = memo.text.trim();
      final result = _isSui
          ? await widget.controller.batchSendSui(recipients: collected, password: password, memo: memoText.isEmpty ? null : memoText)
          : await widget.controller.sendToken(
              coinType: selectedCoinType,
              recipient: collected.first.$1,
              amount: collected.first.$2,
              password: password,
              memo: memoText.isEmpty ? null : memoText,
            );
      await widget.controller.saveMemo(result, memo.text);
      if (!mounted) return;
      setState(() => digest = result);
      HapticFeedback.mediumImpact();
    } catch (exception) {
      if (!mounted) return;
      setState(() {
        error = exception.toString();
        _sendFailed = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('send.failed')),
          action: SnackBarAction(label: context.tr('common.retry'), onPressed: _retryLast),
        ),
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// 失败后重试：参数沿用上一次，但必须重新验一次密码。
  Future<void> _retryLast() async {
    final last = _lastAttempt;
    if (last == null || busy) return;
    await _retrySign(last);
  }

  /// 重试需要重新验密码，避免把密码留在内存里。
  Future<void> _retrySign(List<(String, BigInt)> collected) async {
    if (busy) return;
    final password = await SignAuth.ask(
      context,
      widget.controller,
      title: context.tr('send.passwordHint'),
      subtitle: context.tr('kb.subtitle'),
      confirmLabel: context.tr('send.confirmSign'),
    );
    if (password == null || password.isEmpty || !mounted) return;
    await _submit(collected, password);
  }

  /// 粘贴：支持 0x 地址、`alice.sui`、以及 `sui:0x…?amount=1` 支付链接。
  Future<void> _pasteAddress(int index) async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    var text = data?.text?.trim() ?? '';
    if (text.isEmpty) return;
    // 支付链接形如 `sui:0xabc?amount=1.5`（也见过 `sui://0xabc`）。
    final lower = text.toLowerCase();
    if (lower.startsWith('sui:')) {
      text = text.substring(4);
      final query = text.indexOf('?');
      if (query >= 0) text = text.substring(0, query);
      if (text.startsWith('//')) text = text.substring(2);
      text = text.trim();
    }
    final direct = normalizeSuiAddress(text);
    final named = direct == null && SuiNs.normalize(text) != null;
    if (direct == null && !named) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(context.tr('send.invalidAddress'))));
      }
      return;
    }
    final entry = entries[index];
    entry.address.text = text;
    _onAddressChanged(entry);
  }

  @override
  void dispose() {
    for (final entry in entries) {
      entry.dispose();
    }
    memo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: AppBar(title: Text(context.tr('send.title'))),
        body: AppBackground(
          child: SafeArea(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
              child: digest != null ? _success() : _form(),
            ),
          ),
        ),
      );

  Widget _form() => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _tokenCard(),
          const SizedBox(height: 14),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(value: false, label: Text(context.tr('send.single')), icon: const Icon(Icons.person_outline_rounded)),
              ButtonSegment(
                value: true,
                label: Text(context.tr('send.multi')),
                icon: const Icon(Icons.groups_outlined),
                enabled: _isSui,
              ),
            ],
            selected: {batch},
            onSelectionChanged: (value) => setState(() {
              batch = value.first;
              if (batch) fiatMode = false;
              error = null;
            }),
          ),
          if (batch) ...[
            const SizedBox(height: 8),
            Text(context.tr('send.batchHint'), style: TextStyle(fontSize: 12, color: context.tone.textSoft)),
          ] else ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Text(context.tr('common.amountUnit'), style: TextStyle(fontSize: 12, color: context.tone.textSoft)),
                const Spacer(),
                _unitChip(context.tr('send.unitCoin'), !fiatMode, () => _setUnit(false)),
                const SizedBox(width: 8),
                _unitChip(context.tr('send.unitFiat'), fiatMode, () => _setUnit(true)),
              ],
            ),
          ],
          const SizedBox(height: 14),
          // 明确告诉用户「收款人可以是域名」。只写在 placeholder 里不够——
          // 用户反馈「搞得好像只能通过地址转账」。
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.alternate_email_rounded, size: 13, color: context.tone.textFaint),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    context.tr('send.nameSupport'),
                    style: TextStyle(fontSize: 11, height: 1.45, color: context.tone.textFaint),
                  ),
                ),
              ],
            ),
          ),
          for (var i = 0; i < entries.length; i++) _entryCard(i),
          if (batch)
            Center(
              child: TextButton.icon(
                onPressed: entries.length >= 20
                    ? null
                    : () => setState(() => entries.add(_RecipientEntry())),
                icon: const Icon(Icons.add_rounded),
                label: Text(context.tr('send.addRecipient')),
                style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
              ),
            ),
          const SizedBox(height: 12),
          _gasSummary(),
          const SizedBox(height: 12),
          TextField(
            controller: memo,
            maxLength: 120,
            decoration: InputDecoration(
              hintText: context.tr('send.memoHint'),
              prefixIcon: const Icon(Icons.sticky_note_2_outlined),
              helperText: context.tr('send.memoDesc'),
            ),
          ),
          if (error != null) ...[
            const SizedBox(height: 8),
            _errorCard(),
          ],
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: (busy || _checkingName) ? null : review,
            icon: busy
                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.north_east_rounded),
            label: Text(busy ? context.tr('send.signing') : context.tr('send.preview')),
            style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 56)),
          ),
          if (busy) ...[
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: const LinearProgressIndicator(minHeight: 3),
            ),
            const SizedBox(height: 8),
            Center(
              child: Text(
                context.tr('send.signing'),
                style: TextStyle(fontSize: 11.5, color: context.tone.textSoft),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Center(child: Text('Sui ${widget.controller.network} · Ed25519 · PTB', style: TextStyle(fontSize: 11, color: context.tone.textFaint))),
        ],
      );

  Widget _tokenCard() {
    final tone = context.tone;
    final balance = _selectedBalance;
    return GlassCard(
      elevated: true,
      radius: AppRadius.lg,
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      onTap: _pickToken,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 52),
        child: Row(
          children: [
            TokenAvatar(symbol: _selectedMeta.symbol, iconUrl: _selectedMeta.iconUrl, size: 34),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(_selectedMeta.symbol, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  const SizedBox(height: 2),
                  Text(
                    '${context.tr('send.available')} ${balance.formatted}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: tone.textFaint),
                  ),
                ],
              ),
            ),
            Icon(Icons.keyboard_arrow_down_rounded, color: tone.textSoft),
          ],
        ),
      ),
    );
  }

  Widget _errorCard() {
    final tone = context.tone;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: BoxDecoration(
        color: tone.danger.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline_rounded, size: 16, color: tone.danger),
          const SizedBox(width: 8),
          Expanded(
            child: Text(error!, style: TextStyle(fontSize: 12, height: 1.45, color: tone.danger)),
          ),
          // 只有「签名/上链失败」才给重试：地址填错重试没有意义。
          if (_sendFailed && !busy)
            TextButton(
              onPressed: _retryLast,
              style: TextButton.styleFrom(minimumSize: const Size(52, 40), padding: const EdgeInsets.symmetric(horizontal: 8)),
              child: Text(context.tr('common.retry')),
            ),
        ],
      ),
    );
  }

  /// gas 与合计：数字右对齐，用户一眼能算出「这笔一共扣多少」。
  Widget _gasSummary() {
    final total = _totalRaw;
    final gasText = formatMist(estimatedGas.toString());
    final suiUsd = _quotes[suiCoinType]?.usd;
    final gasFiat = suiUsd == null || suiUsd <= 0
        ? null
        : Money.format(mistToDouble(estimatedGas.toString(), coinType: suiCoinType) * suiUsd);
    return GlassCard(
      radius: AppRadius.md,
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
      child: Column(
        children: [
          _feeRow(context.tr('send.networkLabel'), 'Sui ${widget.controller.network}'),
          const Divider(height: 1),
          _feeRow(
            context.tr('send.gasEstimate'),
            gasFiat == null ? '≈ $gasText SUI' : '≈ $gasText SUI · $gasFiat',
          ),
          if (_isSui && total > BigInt.zero) ...[
            const Divider(height: 1),
            _feeRow(
              context.tr('send.totalDebit'),
              '${formatMist((total + estimatedGas).toString(), coinType: suiCoinType)} SUI',
              strong: true,
            ),
          ],
          if (!_isSui) ...[
            const Divider(height: 1),
            _feeRow(context.tr('send.gasNoteLabel'), context.tr('send.gasPaidBySui'), muted: true),
          ],
        ],
      ),
    );
  }

  Widget _feeRow(String label, String value, {bool strong = false, bool muted = false}) {
    final tone = context.tone;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 11),
      child: Row(
        children: [
          SizedBox(
            width: 76,
            child: Text(label, style: TextStyle(fontSize: 12, color: tone.textFaint)),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: muted
                  ? TextStyle(fontSize: 12, color: tone.textSoft)
                  : TextStyle(
                      fontSize: strong ? 13.5 : 12.5,
                      fontWeight: strong ? FontWeight.w800 : FontWeight.w600,
                      color: strong ? tone.text : tone.textSoft,
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _unitChip(String label, bool selected, VoidCallback onTap) {
    final tone = context.tone;
    return Pressable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.pill),
      child: Container(
        constraints: const BoxConstraints(minHeight: 44, minWidth: 44),
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: selected ? tone.accent.withValues(alpha: 0.14) : tone.surfaceAlt,
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            color: selected ? tone.accent : tone.textSoft,
          ),
        ),
      ),
    );
  }

  Widget _entryCard(int index) {
    final entry = entries[index];
    final tone = context.tone;
    final single = !batch && entries.length == 1;
    // 法币模式看折算币量，币量模式看法币估值 —— 两个方向都给参考。
    final fiatValue = _entryFiatValue(entry);
    final helper = fiatMode
        ? _entryCoinHint(entry)
        : (fiatValue == null || fiatValue <= 0 ? null : '≈ ${Money.format(fiatValue)}');
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: GlassCard(
        radius: AppRadius.lg,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (batch)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Text(
                      context.tr('send.recipientN').replaceAll('{n}', '${index + 1}'),
                      style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
                    ),
                    const Spacer(),
                    if (entries.length > 1)
                      SizedBox(
                        width: 44,
                        height: 44,
                        child: IconButton(
                          padding: EdgeInsets.zero,
                          visualDensity: VisualDensity.compact,
                          onPressed: () => setState(() => entries.removeAt(index).dispose()),
                          icon: const Icon(Icons.close_rounded, size: 18),
                        ),
                      ),
                  ],
                ),
              ),
            TextField(
              controller: entry.address,
              autocorrect: false,
              style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
              onChanged: (_) => _onAddressChanged(entry),
              decoration: InputDecoration(
                hintText: context.tr('send.addressHint'),
                prefixIcon: const Icon(Icons.person_outline_rounded),
                errorText: _addressError(entry),
                errorStyle: const TextStyle(fontSize: 11),
                helperText: _addressHelper(entry),
                helperStyle: TextStyle(
                  fontSize: 11,
                  color: _addressHelperResolved(entry) ? tone.success : tone.textFaint,
                ),
                suffixIcon: entry.resolving
                    ? const SizedBox(
                        width: 44,
                        height: 44,
                        child: Center(
                          child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                        ),
                      )
                    : IconButton(
                        tooltip: context.tr('send.paste'),
                        icon: const Icon(Icons.content_paste_rounded, size: 19),
                        onPressed: () => _pasteAddress(index),
                      ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: entry.amount,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              style: context.money(18),
              onChanged: (_) => setState(() => error = null),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
              decoration: InputDecoration(
                hintText: '0.00',
                hintStyle: context.money(18, color: tone.textFaint),
                prefixIcon: Icon(_isSui ? Icons.water_drop_outlined : Icons.circle_outlined),
                suffixText: fiatMode ? Money.currency.code : _selectedMeta.symbol,
                suffixStyle: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: tone.textSoft),
                helperText: helper,
                helperStyle: TextStyle(fontSize: 11, color: tone.textFaint),
              ),
            ),
            if (single) ...[
              const SizedBox(height: 2),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${context.tr('send.available')} ${_selectedBalance.formatted} ${_selectedMeta.symbol}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11.5, color: tone.textFaint),
                    ),
                  ),
                  TextButton(
                    onPressed: () => _fillMax(index),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(56, 44),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: Text(context.tr('send.max')),
                  ),
                ],
              ),
              if (fiatMode && _unitLocal == null)
                Text(context.tr('send.noPriceFiatInput'), style: TextStyle(fontSize: 11, color: tone.danger)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _success() => Column(
        children: [
          const SizedBox(height: 50),
          Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(color: context.tone.success.withValues(alpha: 0.12), shape: BoxShape.circle),
            child: Icon(Icons.check_rounded, size: 48, color: context.tone.success),
          ),
          const SizedBox(height: 24),
          Text(context.tr('send.submitted'), style: context.text.headlineMedium?.copyWith(fontWeight: FontWeight.w900)),
          const SizedBox(height: 10),
          Text(context.tr('send.submittedSub'), textAlign: TextAlign.center, style: TextStyle(color: context.tone.textSoft, height: 1.5)),
          const SizedBox(height: 24),
          GlassCard(child: SelectableText(digest!, textAlign: TextAlign.center, style: const TextStyle(fontFamily: 'monospace', height: 1.5))),
          if (widget.controller.lastNoteError != null) ...[
            const SizedBox(height: 12),
            // 留言没上去必须当场说清楚：钱已经转了，但这句话只在
            // 本机。让用户以为链上能看到，比直接报错更糟。
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: context.tone.warning.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: context.tone.warning.withValues(alpha: 0.35)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.priority_high_rounded, size: 18, color: context.tone.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      context.trArgs('send.memoNotOnChain', {'reason': widget.controller.lastNoteError!}),
                      style: TextStyle(fontSize: 12, height: 1.5, color: context.tone.warning),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 22),
          FilledButton(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DetailScreen(controller: widget.controller, kind: DetailKind.transaction, value: digest!))),
            style: FilledButton.styleFrom(minimumSize: const Size(double.infinity, 56)),
            child: Text(context.tr('send.viewOnChain')),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: () => Navigator.pop(context, true),
            style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 56)),
            child: Text(context.tr('send.done')),
          ),
        ],
      );
}
