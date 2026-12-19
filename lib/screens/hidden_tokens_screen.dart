import 'package:flutter/material.dart';

import '../core/models.dart';
import '../l10n/app_localizations.dart';
import '../state/wallet_controller.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';

/// 隐藏代币管理：查看被隐藏（手动/风险自动）的代币，可恢复显示。
///
/// ⚠️ **列表主体必须是隐藏集合本身，不能是 `balances` 的子集。**
///
/// 用户原话：「我隐藏了代币，那我如何找到我已隐藏的代币？」
///
/// 旧实现从 `balances`（链上有余额的代币）里筛出隐藏项，于是两个致命问题：
/// 1. **余额为 0 的隐藏代币彻底消失** —— 它不在 balances 里，隐藏列表里也没有，
///    用户再也找不回来；
/// 2. 隐藏数量统计同样基于 balances，余额为 0 时数量是 0，
///    首页那个「查看已隐藏代币」入口会直接不渲染。
///
/// 现在以 `controller.hiddenCoinTypes` 为准，balances 只用来显示余额。
class HiddenTokensScreen extends StatelessWidget {
  const HiddenTokensScreen({super.key, required this.controller, required this.balances});
  final WalletController controller;
  final List<TokenBalance> balances;

  @override
  Widget build(BuildContext context) {
    // 必须监听 controller：点击「显示」后 controller 会 notifyListeners，
    // 不重建的话代币仍留在隐藏列表、开关会弹回原值，用户以为按钮失效。
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        // balances 快照 → coinType 索引，仅用于显示余额。
        final balanceOf = <String, TokenBalance>{
          for (final b in balances) normalizeCoinType(b.coinType): b,
        };
        // 隐藏列表的主体：手动隐藏的 + 自动隐藏高危的（见
        // `WalletController.visibleHiddenTypes` 的说明）。
        final hidden = controller
            .visibleHiddenTypes(balances)
            .map((type) {
              return balanceOf[normalizeCoinType(type)] ??
                  TokenBalance(coinType: type, rawBalance: '0');
            })
            .toList();

        return Scaffold(
          appBar: AppBar(title: Text(context.tr('token.hidden'))),
          body: AppBackground(
            child: SafeArea(
              child: hidden.isEmpty
                  ? MessageView(
                      icon: Icons.visibility_outlined,
                      title: context.tr('token.hiddenEmpty'),
                      message: context.tr('token.autoHideSub'),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(20),
                      itemCount: hidden.length + 2,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (context, index) {
                        // 末尾：自动隐藏开关。
                        if (index == hidden.length + 1) {
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: GlassCard(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                              child: SwitchListTile(
                                contentPadding: EdgeInsets.zero,
                                title: Text(context.tr('token.autoHide'), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                                subtitle: Text(context.tr('token.autoHideSub'), style: const TextStyle(fontSize: 12)),
                                value: controller.autoHideRiskTokens,
                                onChanged: (value) => controller.setAutoHideRisk(value),
                              ),
                            ),
                          );
                        }
                        // 开头：说明这一页是干什么的。
                        if (index == 0) {
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 2),
                            child: Text(
                              context.tr('token.hiddenListHint'),
                              style: AppType.micro.copyWith(
                                color: context.tone.textFaint,
                                height: 1.5,
                              ),
                            ),
                          );
                        }
                        final token = hidden[index - 1];
                        // ⚠️ 风险要分三级显示。
                        //
                        // 旧实现只有两种：risky(2) → 冒名文案，**其余一律**「未经验证」。
                        // 于是官方认证的 SUI 被写成「该代币未经验证，合约为发行方未知，
                        // 请谨慎交互」—— 用户看到自己最信任的主币被标成未知合约，
                        // 这是彻头彻尾的误导。
                        final risk = token.risk;
                        final risky = risk == 2;
                        final official = risk == 0;
                        final symbol = token.meta?.symbol ?? token.symbol;
                        return GlassCard(
                          radius: 18,
                          padding: const EdgeInsets.all(15),
                          child: Row(
                            children: [
                              TokenAvatar(
                                symbol: symbol,
                                iconUrl: token.meta?.iconUrl,
                                coinType: token.coinType,
                                size: 42,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(symbol, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w800)),
                                        ),
                                        const SizedBox(width: 6),
                                        if (official)
                                          Icon(Icons.verified_rounded, size: 15, color: context.tone.success)
                                        else if (risky)
                                          Icon(Icons.gpp_bad_outlined, size: 15, color: context.tone.danger)
                                        else
                                          Icon(Icons.error_outline_rounded, size: 15, color: context.tone.warning),
                                      ],
                                    ),
                                    const SizedBox(height: 3),
                                    // 余额为 0 的隐藏代币也必须显示出来 ——
                                    // 它不在 balances 里，不代表它不存在。
                                    Text(
                                      token.formatted,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppType.micro.copyWith(
                                        color: context.tone.textSoft,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      official
                                          ? context.tr('token.riskOfficial')
                                          : (risky
                                              ? context.tr('token.riskImpersonate')
                                              : context.tr('token.riskUnknown')),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        height: 1.4,
                                        color: official
                                            ? context.tone.success
                                            : (risky ? context.tone.danger : context.colors.onSurfaceVariant),
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    // coinType 尾巴：同名代币不止一个（冒名币很常见），
                                    // 光看 symbol 分不清是哪一个。
                                    Text(
                                      _shortType(token.coinType),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: AppType.micro.copyWith(
                                        color: context.tone.textFaint,
                                        fontFamily: 'monospace',
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 10),
                              TextButton(
                                onPressed: () => controller.setTokenHidden(token.coinType, false),
                                child: Text(context.tr('token.show')),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ),
        );
      },
    );
  }

  /// coinType 的短形式：`0x1234…::usdc::USDC`。
  static String _shortType(String coinType) {
    final normalized = normalizeCoinType(coinType);
    final parts = normalized.split('::');
    final tail = parts.length >= 2 ? parts.sublist(parts.length - 2).join('::') : normalized;
    final head = parts.isEmpty ? '' : parts.first;
    final shortHead = head.length <= 10 ? head : '${head.substring(0, 8)}…';
    return '$shortHead::$tail';
  }
}
