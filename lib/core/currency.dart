import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';

/// 全局法币计价单位。
///
/// 钱包里所有「金额」都以 USD 为统一存储基准（行情源、链上报价都是 USD），
/// 展示时再按这里的汇率换算 —— 这样切换法币是「零成本」的，不需要重新拉行情，
/// 也不会出现「改了设置但历史数据还是美元」的错位。
enum FiatCurrency {
  usd('USD', '\$', 'en_US', 2, 'currency.usd'),
  cny('CNY', '¥', 'zh_CN', 2, 'currency.cny'),
  eur('EUR', '€', 'de_DE', 2, 'currency.eur'),
  gbp('GBP', '£', 'en_GB', 2, 'currency.gbp'),
  jpy('JPY', '¥', 'ja_JP', 0, 'currency.jpy'),
  krw('KRW', '₩', 'ko_KR', 0, 'currency.krw'),
  hkd('HKD', 'HK\$', 'zh_HK', 2, 'currency.hkd'),
  sgd('SGD', 'S\$', 'en_SG', 2, 'currency.sgd'),
  aud('AUD', 'A\$', 'en_AU', 2, 'currency.aud'),
  cad('CAD', 'C\$', 'en_CA', 2, 'currency.cad'),
  twd('TWD', 'NT\$', 'zh_TW', 0, 'currency.twd');

  const FiatCurrency(this.code, this.symbol, this.locale, this.decimals, this.labelKey);

  final String code;
  final String symbol;
  final String locale;
  final int decimals;

  /// 货币名称的 i18n key（`currency.*`）。
  final String labelKey;

  /// 货币名称（按当前语言渲染）。
  String get label => AppLocalizations.tOf(labelKey);

  static FiatCurrency fromCode(String? code) => FiatCurrency.values.firstWhere(
        (c) => c.code == code,
        orElse: () => FiatCurrency.usd,
      );
}

/// 法币设置 + 汇率 + 金额格式化（全局单例）。
///
/// - 汇率来自两个公开源（er-api / jsdelivr 版 currency-api），任一可达即用；
/// - 失败时保留上一次成功的汇率（默认 1.0，即退化为 USD 展示），
///   绝不因为汇率接口挂了就让价格显示成 0；
/// - 汇率本身缓存 6 小时，避免每次进页面都多打一次网络。
class Money {
  Money._();

  static const _rateCacheKey = 'fiat_rates_v1';
  static const _rateTimeKey = 'fiat_rates_time_v1';
  static const _currencyKey = 'fiat_currency_v1';
  static const _rateTtl = Duration(hours: 6);

  static FiatCurrency _currency = FiatCurrency.usd;
  static Map<String, double> _rates = const {'USD': 1};
  static DateTime? _ratesAt;

  static FiatCurrency get currency => _currency;
  static Map<String, double> get rates => _rates;

  /// 是否有真实汇率（除了 USD 以外至少拿到一个）。
  static bool get hasRates => _rates.length > 1;

  static double get usdRate => _rates[_currency.code] ?? 1;

  /// 把 USD 金额换算成当前法币。
  static double convert(double usd) => usd * usdRate;

  /// 从反向换算回 USD（用于用户输入法币金额的场景）。
  static double toUsd(double local) => usdRate == 0 ? local : local / usdRate;

  static Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _currency = FiatCurrency.fromCode(prefs.getString(_currencyKey));
    final stored = prefs.getString(_rateCacheKey);
    if (stored != null) {
      try {
        final decoded = jsonDecode(stored) as Map<String, dynamic>;
        _rates = decoded.map((key, value) => MapEntry(key, (value as num).toDouble()));
      } catch (_) {
        // 缓存损坏就当作没有，等下一次刷新
      }
    }
    final time = prefs.getInt(_rateTimeKey);
    if (time != null) _ratesAt = DateTime.fromMillisecondsSinceEpoch(time);
  }

  static Future<void> setCurrency(FiatCurrency value) async {
    _currency = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_currencyKey, value.code);
    // 换到没有汇率的法币时，立刻补一次
    if (value != FiatCurrency.usd && !_rates.containsKey(value.code)) {
      await refreshRates(force: true);
    }
  }

  /// 拉取汇率。`force` 为 false 时命中缓存直接返回。
  static Future<void> refreshRates({bool force = false}) async {
    final fresh = _ratesAt != null && DateTime.now().difference(_ratesAt!) < _rateTtl;
    if (!force && fresh && hasRates) return;
    final sources = <Future<Map<String, double>?>>[
      _ratesFromErApi(),
      _ratesFromCdn(),
    ];
    for (final future in sources) {
      final result = await future;
      if (result != null && result.isNotEmpty) {
        _rates = {..._rates, ...result, 'USD': 1};
        _ratesAt = DateTime.now();
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_rateCacheKey, jsonEncode(_rates));
        await prefs.setInt(_rateTimeKey, _ratesAt!.millisecondsSinceEpoch);
        return;
      }
    }
  }

  static Future<Map<String, double>?> _ratesFromErApi() async {
    try {
      final response = await http
          .get(Uri.parse('https://open.er-api.com/v6/latest/USD'))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final raw = data['rates'] as Map<String, dynamic>?;
      if (raw == null) return null;
      return raw.map((key, value) => MapEntry(key, (value as num).toDouble()));
    } catch (_) {
      return null;
    }
  }

  static Future<Map<String, double>?> _ratesFromCdn() async {
    try {
      final response = await http
          .get(Uri.parse('https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/usd.json'))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return null;
      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final raw = data['usd'] as Map<String, dynamic>?;
      if (raw == null) return null;
      return raw.map((key, value) => MapEntry(key.toUpperCase(), (value as num).toDouble()));
    } catch (_) {
      return null;
    }
  }

  /// 常规金额（余额、总额）。
  static String format(double usd, {int? maxDecimals, bool withSymbol = true}) {
    final c = _currency;
    final value = convert(usd);
    final decimals = maxDecimals ?? c.decimals;
    final symbol = withSymbol ? c.symbol : '';
    if (usd == 0) return '$symbol${_fixed(0, decimals)}';
    if (value.abs() < 0.01) return '<$symbol${_fixed(0.01, decimals)}';
    return '$symbol${_grouped(value, decimals)}';
  }

  /// 资产总额读数：**固定两位小数** + 当前计价货币符号。
  ///
  /// 首页那条「我的总资产」曲线要展示期初 / 期末的资产值，
  /// 精度必须收敛到两位——不然 `$1,234.567890123` 这种数字
  /// 在一行小字里既挤又没信息量。
  ///
  /// 与 [format] 的区别：不跟随 JPY / KRW 这类「零小数货币」的惯例，
  /// 统一两位，保证任何计价货币下读数长度一致。
  static String amount(double usd) => format(usd, maxDecimals: 2);

  /// 单价：小额币种保留有效位（0.00000123 不能被抹成 0.00）。
  static String price(double usd) {
    final c = _currency;
    final value = convert(usd);
    final symbol = c.symbol;
    if (value <= 0) return '—';
    if (value >= 1000) return '$symbol${_grouped(value, 2)}';
    if (value >= 1) return '$symbol${_grouped(value, value >= 100 ? 2 : 4)}';
    if (value >= 0.0001) return '$symbol${_trimZeros(value.toStringAsFixed(6))}';
    return '$symbol${_trimZeros(value.toStringAsPrecision(4))}';
  }

  /// 紧凑金额：中文语境用「万 / 亿」，英文语境用 K / B，
  /// 一万以下直接给完整数字，
  /// 不要 "$7.2K" 这种中英混排（钱包里看着很别扭）。
  static String compact(double usd) {
    final c = _currency;
    final value = convert(usd);
    final symbol = c.symbol;
    if (value.abs() >= 100000000) {
      return '$symbol${(value / 100000000).toStringAsFixed(2)}${AppLocalizations.tOf('common.unit.hundredMillion')}';
    }
    if (value.abs() >= 10000) {
      return '$symbol${(value / 10000).toStringAsFixed(2)}${AppLocalizations.tOf('common.unit.tenThousand')}';
    }
    return format(usd);
  }

  /// `decimals == 0` 时不能拼出 `#,##0.` —— 那样会输出 "15,000."（尾部多个点）。
  static String _grouped(double value, int decimals) => NumberFormat(
        decimals <= 0 ? '#,##0' : '#,##0.${'0' * decimals}',
        'en_US',
      ).format(value);

  static String _fixed(double value, int decimals) => decimals <= 0 ? value.toStringAsFixed(0) : value.toStringAsFixed(decimals);

  /// 去掉小数尾部多余的 0：$0.902500 → $0.9025。
  static String _trimZeros(String value) {
    if (!value.contains('.')) return value;
    var end = value.length;
    while (end > 0 && value[end - 1] == '0') {
      end--;
    }
    if (end > 0 && value[end - 1] == '.') end--;
    return value.substring(0, end);
  }

  /// 单元测试用：直接注入汇率，不碰网络。
  @visibleForTesting
  static void debugSet({FiatCurrency? currency, Map<String, double>? rates}) {
    if (currency != null) _currency = currency;
    if (rates != null) {
      _rates = {...rates, 'USD': 1};
      _ratesAt = DateTime.now();
    }
  }

  /// 通知 UI 货币/汇率变化（设置页切换后调用）。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static void notifyChanged() => revision.value++;
}
