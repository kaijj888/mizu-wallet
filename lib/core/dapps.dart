/// 认证 DApp 目录与钱包注入脚本（Sui Wallet Standard 子集）。
library;

import '../l10n/app_localizations.dart';

class DappInfo {
  const DappInfo({
    required this.name,
    required this.url,
    required this.categoryKey,
    required this.descriptionKey,
    required this.icon,
    this.verified = true,
  });
  final String name;
  final String url;

  /// 分类的 i18n key（`dapp.category.*`）。
  final String categoryKey;

  /// 简介的 i18n key（`dapp.catalog.*.description`）。
  final String descriptionKey;

  final String icon; // emoji 符号，离线可用
  final bool verified;

  /// 分类（按当前语言渲染）。
  String get category => AppLocalizations.tOf(categoryKey);

  /// 简介（按当前语言渲染）。
  String get description => AppLocalizations.tOf(descriptionKey);
}

abstract final class DappCatalog {
  static const List<DappInfo> items = [
    DappInfo(
      name: 'Cetus',
      url: 'https://app.cetus.zone',
      categoryKey: 'dapp.category.dex',
      descriptionKey: 'dapp.catalog.cetus.description',
      icon: '🐳',
    ),
    DappInfo(
      name: 'Navi Protocol',
      url: 'https://app.naviprotocol.io',
      categoryKey: 'dapp.category.lending',
      descriptionKey: 'dapp.catalog.navi.description',
      icon: '🧭',
    ),
    DappInfo(
      name: 'Suilend',
      url: 'https://suilend.fi',
      categoryKey: 'dapp.category.lending',
      descriptionKey: 'dapp.catalog.suilend.description',
      icon: '🏦',
    ),
    DappInfo(
      name: 'Bluefin',
      url: 'https://trade.bluefin.io',
      categoryKey: 'dapp.category.perps',
      descriptionKey: 'dapp.catalog.bluefin.description',
      icon: '🦈',
    ),
    DappInfo(
      name: 'Turbos',
      url: 'https://app.turbos.finance',
      categoryKey: 'dapp.category.dex',
      descriptionKey: 'dapp.catalog.turbos.description',
      icon: '🌀',
    ),
    DappInfo(
      name: 'Scallop',
      url: 'https://app.scallop.io',
      categoryKey: 'dapp.category.lending',
      descriptionKey: 'dapp.catalog.scallop.description',
      icon: '🐚',
    ),
    DappInfo(
      name: 'Walrus',
      url: 'https://walrus.xyz',
      categoryKey: 'dapp.category.storage',
      descriptionKey: 'dapp.catalog.walrus.description',
      icon: '🦭',
    ),
    DappInfo(
      name: 'Sui Name Service',
      url: 'https://suins.io',
      categoryKey: 'dapp.category.domain',
      descriptionKey: 'dapp.catalog.suins.description',
      icon: '🏷️',
    ),
    DappInfo(
      name: 'Aftermath',
      url: 'https://aftermath.finance',
      categoryKey: 'dapp.category.dex',
      descriptionKey: 'dapp.catalog.aftermath.description',
      icon: '🌾',
    ),
    DappInfo(
      name: 'Haedal',
      url: 'https://haedal.xyz',
      categoryKey: 'dapp.category.staking',
      descriptionKey: 'dapp.catalog.haedal.description',
      icon: '🌊',
    ),
    DappInfo(
      name: 'Volo',
      url: 'https://volo.xyz',
      categoryKey: 'dapp.category.staking',
      descriptionKey: 'dapp.catalog.volo.description',
      icon: '💧',
    ),
    DappInfo(
      name: 'DeepBook',
      url: 'https://deepbook.tech',
      categoryKey: 'dapp.category.trading',
      descriptionKey: 'dapp.catalog.deepbook.description',
      icon: '📊',
    ),
    DappInfo(
      name: 'Bucket Protocol',
      url: 'https://bucketprotocol.io',
      categoryKey: 'dapp.category.lending',
      descriptionKey: 'dapp.catalog.bucket.description',
      icon: '🪣',
    ),
    DappInfo(
      name: 'Kriya',
      url: 'https://app.kriya.finance',
      categoryKey: 'dapp.category.dex',
      descriptionKey: 'dapp.catalog.kriya.description',
      icon: '🧪',
    ),
    DappInfo(
      name: 'FlowX',
      url: 'https://flowx.finance',
      categoryKey: 'dapp.category.dex',
      descriptionKey: 'dapp.catalog.flowx.description',
      icon: '🌊',
    ),
    DappInfo(
      name: 'Magma',
      url: 'https://magma.finance',
      categoryKey: 'dapp.category.dex',
      descriptionKey: 'dapp.catalog.magma.description',
      icon: '🌋',
    ),
    DappInfo(
      name: 'AlphaFi',
      url: 'https://alphafi.ai',
      categoryKey: 'dapp.category.dex',
      descriptionKey: 'dapp.catalog.alphafi.description',
      icon: '🅰️',
    ),
    DappInfo(
      name: 'Suiscan',
      url: 'https://suiscan.xyz',
      categoryKey: 'dapp.category.data',
      descriptionKey: 'dapp.catalog.suiscan.description',
      icon: '🔎',
    ),
    DappInfo(
      name: 'Suivision',
      url: 'https://suivision.xyz',
      categoryKey: 'dapp.category.data',
      descriptionKey: 'dapp.catalog.suivision.description',
      icon: '📈',
    ),
    DappInfo(
      name: 'Sui Explorer',
      url: 'https://explorer.sui.io',
      categoryKey: 'dapp.category.data',
      descriptionKey: 'dapp.catalog.suiExplorer.description',
      icon: '🧭',
    ),
    DappInfo(
      name: 'Brevis',
      url: 'https://brevis.network',
      categoryKey: 'dapp.category.infra',
      descriptionKey: 'dapp.catalog.brevis.description',
      icon: '🧬',
    ),
    DappInfo(
      name: 'Chainbase',
      url: 'https://chainbase.com',
      categoryKey: 'dapp.category.infra',
      descriptionKey: 'dapp.catalog.chainbase.description',
      icon: '🗄️',
    ),
    DappInfo(
      name: 'Seal',
      url: 'https://seal.capital',
      categoryKey: 'dapp.category.infra',
      descriptionKey: 'dapp.catalog.seal.description',
      icon: '🔐',
    ),
    DappInfo(
      name: 'Typus',
      url: 'https://typ.us',
      categoryKey: 'dapp.category.dex',
      descriptionKey: 'dapp.catalog.typus.description',
      icon: '📈',
    ),
    DappInfo(
      name: 'SuiPlay',
      url: 'https://suiplay.com',
      categoryKey: 'dapp.category.gaming',
      descriptionKey: 'dapp.catalog.suiplay.description',
      icon: '🎮',
    ),
  ];

  static bool isVerified(String url) {
    // 传入的可能只是裸域名（如 app.cetus.zone），需补全协议再取 host，
    // 否则 Uri.tryParse('app.cetus.zone').host 为空，已认证站点会被误判未认证。
    final host = _hostOf(url);
    if (host.isEmpty) return false;
    return items.any((dapp) {
      final dappHost = _hostOf(dapp.url);
      if (dappHost.isEmpty) return false;
      return host == dappHost || host.endsWith('.$dappHost');
    });
  }

  /// 提取 host：兼容完整 URL 与裸域名。
  static String _hostOf(String url) {
    final value = url.trim();
    if (value.isEmpty) return '';
    final uri = Uri.tryParse(value.startsWith('http') ? value : 'https://$value');
    return uri?.host.toLowerCase() ?? '';
  }
}

/// 注入到 WebView 的 Sui Wallet Standard 提供方。
/// 通过 window.mizuWallet 与 wallet-standard 注册事件双通道暴露。
String walletInjectionJs({
  required String address,
  required String network,
  String publicKeyHex = '',
}) {
  // 公钥必须是真实的 32 字节 Ed25519 公钥：注入全零假公钥会让依赖公钥的
  // DApp（链上地址校验 / 会话绑定）行为异常。
  final publicKeyJs = publicKeyHex.isEmpty
      ? 'new Uint8Array(32)'
      : 'new Uint8Array([${_hexToBytes(publicKeyHex)}])';
  return '''
(function() {
  if (window.__mizuInjected) return;
  window.__mizuInjected = true;

  const CHAIN = '$network' === 'mainnet' ? 'sui:mainnet' : ('$network' === 'testnet' ? 'sui:testnet' : 'sui:devnet');
  const ACCOUNT = {
    address: '$address',
    publicKey: $publicKeyJs,
    chains: [CHAIN],
    features: ['sui:signAndExecuteTransaction', 'sui:signTransaction', 'sui:signPersonalMessage'],
    label: 'Mizu',
    icon: 'data:image/svg+xml,<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32"><circle cx="16" cy="16" r="14" fill="%234DA2FF"/></svg>',
  };

  let seq = 0;
  const pending = {};

  window.addEventListener('message', function(event) {
    const data = event.data;
    if (!data || data.__mizuResponse !== true) return;
    const entry = pending[data.id];
    if (!entry) return;
    delete pending[data.id];
    if (data.error) entry.reject(new Error(data.error));
    else entry.resolve(data.result);
  });

  // 官方 Sui Wallet Standard 契约：signTransaction 的入参是
  // { toJSON: () => Promise<string> }，toJSON 返回的是 **JSON 字符串**
  // （SerializedTransactionDataV2），不是 base64 BCS。
  // 早期实现既没有 await 这个 Promise，又把 JSON 当 base64 解，
  // 导致 DApp 的交易请求全部无法被原生层解析。此处统一规范化为
  // { format, data } 交给原生层，由原生层按格式分别处理。
  async function normalizeTx(value) {
    try {
      if (!value) return null;
      if (typeof value === 'string') {
        const trimmed = value.trim();
        // 已经是 JSON 字符串（v2 toJSON 的结果）。
        if (trimmed.startsWith('{')) return { format: 'json', data: trimmed };
        return { format: 'base64', data: trimmed };
      }
      if (value.toJSON && typeof value.toJSON === 'function') {
        // 必须 await：toJSON 是异步的，不 await 会拿到 Promise 对象本身。
        const out = await value.toJSON();
        if (typeof out === 'string') {
          const trimmed = out.trim();
          if (trimmed.startsWith('{')) return { format: 'json', data: trimmed };
          return { format: 'base64', data: trimmed };
        }
        if (out && typeof out === 'object') {
          return { format: 'json', data: JSON.stringify(out) };
        }
        return null;
      }
      if (value.serialize && typeof value.serialize === 'function') {
        // v1 SDK 的 serialize() 返回的是 JSON 字符串（V1 格式）。
        const out = await value.serialize();
        if (typeof out === 'string') {
          const trimmed = out.trim();
          if (trimmed.startsWith('{')) return { format: 'json', data: trimmed };
          return { format: 'base64', data: trimmed };
        }
      }
      if (value instanceof Uint8Array || Array.isArray(value)) {
        const bytes = value instanceof Uint8Array ? value : new Uint8Array(value);
        return { format: 'base64', data: bytesToB64(bytes) };
      }
      return null;
    } catch (e) { return null; }
  }

  // 纯字节 → base64（用于 personal message 这类真正的二进制负载）。
  function bytesToB64(value) {
    try {
      if (!value) return null;
      if (typeof value === 'string') return value;
      if (value instanceof Uint8Array) {
        let binary = '';
        const chunk = 0x8000;
        for (let i = 0; i < value.length; i += chunk) {
          binary += String.fromCharCode.apply(null, value.subarray(i, i + chunk));
        }
        return btoa(binary);
      }
      if (Array.isArray(value)) return bytesToB64(new Uint8Array(value));
      return null;
    } catch (e) { return null; }
  }

  function callNative(method, params) {
    return new Promise(function(resolve, reject) {
      const id = 'req_' + (++seq);
      pending[id] = { resolve: resolve, reject: reject };
      // origin 由**发起请求的那一层**自己报：顶层页面报自己的源，
      // iframe 里报的是 iframe 的源。原生侧拿它和顶层地址栏比对，
      // 不一致就说明请求来自内嵌的第三方页面（钓鱼最常见的一层）。
      let origin = '';
      try {
        origin = (typeof location !== 'undefined' && location.origin) ? location.origin : '';
      } catch (e) { origin = ''; }
      const payload = JSON.stringify({ id: id, method: method, params: params || {}, origin: origin });
      if (window.MizuBridge && window.MizuBridge.postMessage) {
        window.MizuBridge.postMessage(payload);
      } else {
        reject(new Error('Mizu bridge unavailable'));
      }
    });
  }

  const features = {
    'standard:connect': {
      version: '1.0.0',
      connect: function() {
        return callNative('connect', {}).then(function() {
          return { accounts: [ACCOUNT] };
        });
      },
    },
    'standard:disconnect': {
      version: '1.0.0',
      disconnect: function() { return callNative('disconnect', {}); },
    },
    'sui:signTransaction': {
      version: '2.0.0',
      signTransaction: async function(input) {
        const tx = await normalizeTx(input.transaction || input.transactionBlock);
        return callNative('signTransaction', {
          transaction: tx,
          account: (input.account || ACCOUNT).address,
          chain: input.chain || CHAIN,
        });
      },
    },
    'sui:signAndExecuteTransaction': {
      version: '2.0.0',
      signAndExecuteTransaction: async function(input) {
        const tx = await normalizeTx(input.transaction || input.transactionBlock);
        return callNative('signAndExecuteTransaction', {
          transaction: tx,
          account: (input.account || ACCOUNT).address,
          chain: input.chain || CHAIN,
        });
      },
    },
    'sui:signPersonalMessage': {
      version: '1.1.0',
      signPersonalMessage: async function(input) {
        return callNative('signPersonalMessage', {
          message: bytesToB64(input.message),
          account: (input.account || ACCOUNT).address,
          chain: input.chain || CHAIN,
        });
      },
    },
    // 兼容旧版 API 命名
    'sui:signTransactionBlock': {
      version: '1.0.0',
      signTransactionBlock: async function(input) {
        const tx = await normalizeTx(input.transactionBlock || input.transaction);
        return callNative('signTransaction', {
          transaction: tx,
          account: (input.account || ACCOUNT).address,
          chain: input.chain || CHAIN,
        });
      },
    },
    'sui:signAndExecuteTransactionBlock': {
      version: '1.0.0',
      signAndExecuteTransactionBlock: async function(input) {
        const tx = await normalizeTx(input.transactionBlock || input.transaction);
        return callNative('signAndExecuteTransaction', {
          transaction: tx,
          account: (input.account || ACCOUNT).address,
          chain: input.chain || CHAIN,
        });
      },
    },
  };

  const wallet = {
    version: '1.0.0',
    name: 'Mizu',
    icon: ACCOUNT.icon,
    chains: [CHAIN],
    features: features,
    accounts: [ACCOUNT],
  };

  // Wallet Standard 注册协议：detail 必须是 WalletApi 对象本身，
  // 且同一次注册只能 dispatch 一次 —— 重复 dispatch 会让部分 DApp
  // 收到两个 provider，导致连接状态错乱。
  function register(walletApi) {
    window.addEventListener('wallet-standard:app-ready', function(event) {
      if (event.detail && typeof event.detail.register === 'function') {
        event.detail.register(walletApi);
      }
    });
    window.dispatchEvent(new CustomEvent('wallet-standard:register-wallet', { detail: walletApi }));
  }

  try {
    register(wallet);
  } catch (e) {}

  // 兼容旧版 dapp 检测
  window.mizuWallet = wallet;
  window.suiWallet = window.suiWallet || {
    name: 'Mizu',
    connected: false,
    account: ACCOUNT,
    connect: features['standard:connect'].connect,
    disconnect: features['standard:disconnect'].disconnect,
    signAndExecuteTransaction: features['sui:signAndExecuteTransaction'].signAndExecuteTransaction,
    signTransaction: features['sui:signTransaction'].signTransaction,
    signPersonalMessage: features['sui:signPersonalMessage'].signPersonalMessage,
    // 权限必须走真实授权流程：直接返回 true 等于绕过用户的连接确认。
    requestPermissions: function() { return callNative('connect', {}).then(function() { return true; }); },
    hasPermissions: function() { return Promise.resolve(window.__mizuConnected === true); },
  };
})();
''';
}

/// hex 字符串转 JS 字节数组字面量。
String _hexToBytes(String hex) {
  final clean = hex.startsWith('0x') ? hex.substring(2) : hex;
  final buffer = StringBuffer();
  for (var i = 0; i + 1 < clean.length; i += 2) {
    buffer.write('0x${clean.substring(i, i + 2)},');
  }
  return buffer.toString();
}

/// Dart 侧回传给页面的响应消息封装。
String dappResponseJs(String id, {String? result, String? error}) {
  final body = error != null
      ? '{"__mizuResponse":true,"id":${jsonEncodeStr(id)},"error":${jsonEncodeStr(error)}}'
      : '{"__mizuResponse":true,"id":${jsonEncodeStr(id)},"result":$result}';
  return 'window.postMessage($body, "*");';
}

String jsonEncodeStr(String value) {
  final escaped = value
      .replaceAll(r'\', r'\\')
      .replaceAll('"', r'\"')
      .replaceAll('\n', r'\n')
      .replaceAll('\r', r'\r');
  return '"$escaped"';
}
