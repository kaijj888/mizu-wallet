/// 发射台报价：基于币的**链上状态量**算联合曲线，Gas 走真实估算器。
///
/// ## 修正了什么
///
/// 旧 `_makeQuote` 用「现价反推虚拟储备」—— 用 price 算储备、再用储备算 price，
/// 循环论证出来的报价和顶部现价自相矛盾；Gas 写死 `0.0050 SUI`，
/// 滑点写死 `5.0%`，卖出金额还有量纲错误（把人类单位当最小单位传进曲线）。
///
/// 现在：
/// - 储备由 `raisedMist / curveSellable / graduationMist / progress` 推出，
///   全部是链上 Curve 对象的真实投影量；
/// - 手续费取币的 `creatorFeeBps`（曲线费另计），滑点取用户配置；
/// - 卖出的 `tokenInRaw` 按 decimals 换算成**最小单位**；
/// - Gas 预算由 `GasEstimator` 扫链上同类型交易净消耗给出，失败才回落实测下限。
library;

import 'launchpad_models.dart';
import 'launchpad_policy.dart';
import 'launchpad_pricing.dart';
import 'launchpad_protocol.dart';

/// 曲线储备快照。真实链上应由 Curve 对象直接读出；未接入 core 包时
/// 从币的状态投影计算，并如实标注为「离线曲线估算」。
class CurveReserves {
  const CurveReserves({
    required this.virtualSuiMist,
    required this.virtualTokenRaw,
    required this.decimals,
    required this.feeBps,
    required this.onChain,
  });

  final BigInt virtualSuiMist;
  final BigInt virtualTokenRaw;
  final int decimals;
  final int feeBps;
  final bool onChain;

  /// 由币的只读投影构造储备。
  ///
  /// 恒定乘积 `x*y=k` 下，价格 `p = (x/1e9) / (y/1eD)`。
  /// 已知：曲线可售 token 总量 `S`、已售比例 `progress`、已募集 SUI `R`。
  /// 取剩余可售 `y = S*(1-progress)`，虚拟 SUI 储备 `x = R + V0`，
  /// `V0 = graduationMist * virtualShare`（初始虚拟储备，决定首买价格）。
  ///
  /// 这些量全部来自链上对象；不再用现价反推。
  factory CurveReserves.fromCoin(LaunchCoin c, {bool onChain = false}) {
    // 真实链上由事件 / CoinMetadata 的 decimals 给出，不再硬编码 6。
    final decimals = c.decimals;
    final remaining = c.curveSellable.toDouble() * (1 - c.progress);
    final tokenRaw = BigInt.from(remaining.clamp(1.0, double.maxFinite).round());
    // 初始虚拟 SUI 储备：毕业阈值的 30%（pump.fun 的 30 SOL 虚拟储备口径）。
    // 口径统一取自 LaunchpadProtocol，避免与发射配置页显示的费用/参数对不上。
    final virtualBase = BigInt.from(
      (c.graduationMist.toDouble() * LaunchpadProtocol.virtualReserveRatio)
          .round(),
    );
    final suiMist = c.raisedMist + virtualBase;
    return CurveReserves(
      virtualSuiMist: suiMist > BigInt.zero ? suiMist : BigInt.from(30000000000),
      virtualTokenRaw: tokenRaw > BigInt.zero ? tokenRaw : BigInt.from(1000000000000),
      decimals: decimals,
      // 曲线手续费 1.25%；创作者分成是另一笔，不混进曲线公式。
      feeBps: LaunchpadProtocol.curveFeeBps,
      onChain: onChain,
    );
  }
}

/// 一次报价的完整结果（含来源标注，UI 必须如实展示）。
class LaunchQuote {
  const LaunchQuote({
    required this.amountOut,
    required this.minAmountOut,
    required this.feeMist,
    required this.priceImpact,
    required this.slippageBps,
    required this.gasBudgetMist,
    required this.gasSource,
    required this.reserves,
    required this.isBuy,
    required this.amountInMist,
    required this.tokenInRaw,
  });

  final BigInt amountOut;
  final BigInt minAmountOut;
  final BigInt feeMist;
  final double priceImpact;
  final int slippageBps;
  final int gasBudgetMist;
  final String gasSource;
  final CurveReserves reserves;
  final bool isBuy;
  final BigInt amountInMist;

  /// 卖出时实际投入的 token 最小单位（用于签名校验的声明值）。
  final BigInt tokenInRaw;

  bool get isOnChain => reserves.onChain;
}

abstract final class LaunchpadQuoteService {
  /// 按曲线状态报价。纯函数、可单测、不发网络请求。
  static LaunchQuote quote({
    required LaunchCoin coin,
    required bool isBuy,
    required BigInt amountInMist,
    required int slippageBps,
    required int gasBudgetMist,
    required String gasSource,
    CurveReserves? reserves,
  }) {
    if (amountInMist <= BigInt.zero) {
      throw ArgumentError.value(amountInMist, 'amountInMist', '金额必须为正');
    }
    final r = reserves ?? CurveReserves.fromCoin(coin);
    final CurveQuote q;
    BigInt tokenInRaw = BigInt.zero;

    if (isBuy) {
      q = BondingCurve.quoteBuy(
        virtualSuiMist: r.virtualSuiMist,
        virtualTokenRaw: r.virtualTokenRaw,
        amountInMist: amountInMist,
        decimals: r.decimals,
        feeBps: r.feeBps,
        slippageBps: slippageBps,
      );
    } else {
      // ⚠️ 量纲修正：price 是「每 1 个**人类单位** token 值多少 SUI」
      // （见 launchpad_pricing.spotPrice：(x/1e9)/(y/1eD)）。
      // 所以 SUI 金额先折成人类单位 token 数，再乘 10^decimals 才是
      // 曲线要的**最小单位**。旧代码只做了第一步，卖出报价小 10^6 倍。
      final price = coin.priceSui <= 0 ? 1e-9 : coin.priceSui;
      final tokensHuman = amountInMist.toDouble() / 1e9 / price;
      final scale = _pow10(r.decimals);
      tokenInRaw = BigInt.from((tokensHuman * scale).round());
      if (tokenInRaw <= BigInt.zero) {
        throw ArgumentError('卖出数量过小');
      }
      // 卖出不能超过曲线里实际流通的量。
      final maxSellable = coin.curveSellable - r.virtualTokenRaw;
      if (maxSellable > BigInt.zero && tokenInRaw > maxSellable) {
        tokenInRaw = maxSellable;
      }
      q = BondingCurve.quoteSell(
        virtualSuiMist: r.virtualSuiMist,
        virtualTokenRaw: r.virtualTokenRaw,
        tokenInRaw: tokenInRaw,
        decimals: r.decimals,
        feeBps: r.feeBps,
        slippageBps: slippageBps,
      );
    }

    return LaunchQuote(
      amountOut: q.amountOut,
      minAmountOut: q.minAmountOut,
      feeMist: q.feeMist,
      priceImpact: q.priceImpact,
      slippageBps: slippageBps,
      gasBudgetMist: gasBudgetMist,
      gasSource: gasSource,
      reserves: r,
      isBuy: isBuy,
      amountInMist: amountInMist,
      tokenInRaw: tokenInRaw,
    );
  }

  /// 把 SUI 字符串解析成 MIST。拒绝非法 / 超额 / 精度过大输入。
  static BigInt? parseAmountMist(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    if (!RegExp(r'^\d+(\.\d{1,9})?$').hasMatch(text)) return null;
    final value = double.tryParse(text);
    if (value == null || value <= 0) return null;
    final mist = BigInt.from((value * 1e9).round());
    if (mist > BigInt.from(LaunchpadPolicy.maxTradeMist)) return null;
    return mist;
  }

  /// 10^n，用于把人类单位换算成代币最小单位（避免引入 dart:math 的 num 类型）。
  static double _pow10(int n) {
    var v = 1.0;
    for (var i = 0; i < n; i++) {
      v *= 10;
    }
    return v;
  }
}
