import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'strings_extra.dart';
import 'strings_launchpad.dart';

/// Mizu wallet localizations.
///
/// Currently ships Simplified Chinese (zh) and English (en). Adding a new
/// language only requires appending a column to [AppLocalizations._values].
class AppLocalizations {
  AppLocalizations(this.locale);

  final Locale locale;

  static const supportedLocales = <Locale>[
    Locale('zh'),
    Locale('en'),
  ];

  static const localizationsDelegates = <LocalizationsDelegate<dynamic>>[
    delegate,
    GlobalMaterialLocalizations.delegate,
    GlobalWidgetsLocalizations.delegate,
    GlobalCupertinoLocalizations.delegate,
  ];

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  static AppLocalizations of(BuildContext context) =>
      Localizations.of<AppLocalizations>(context, AppLocalizations)!;

  String t(String key) {
    // 主表 → 补充表 → 打狗平台专用表，逐层兜底。
    // 拆成三张表是为了避免多人同时改同一个 2500 行大文件时互相覆盖。
    final entry = _values[key] ?? kExtraStrings[key] ?? kLaunchpadStrings[key];
    if (entry == null) return key;
    return entry[locale.languageCode] ?? entry['en'] ?? key;
  }

  /// 带占位符的翻译，`args` 的键对应文案里的 `{name}` 形式的占位符。
  String tArgs(String key, Map<String, String> args) {
    var text = t(key);
    args.forEach((name, value) {
      text = text.replaceAll('{$name}', value);
    });
    return text;
  }

  /// 当前生效的本地化实例。
  ///
  /// core 层（lib/core/）没有 BuildContext，通过它按当前语言取文案。
  /// 由 [delegate] 在每次加载时更新，因此始终与应用语言一致。
  static AppLocalizations _current = AppLocalizations(const Locale('zh'));

  /// 同步当前生效的语言并返回对应实例。由 [delegate] 在加载时调用。
  static AppLocalizations updateCurrent(Locale locale) {
    _current = AppLocalizations(locale);
    return _current;
  }

  /// 当前生效的语言代码（'zh' / 'en'）。
  static String get currentLangCode => _current.locale.languageCode;

  /// 供 core 层（没有 BuildContext）使用的翻译入口。
  ///
  /// core 层只负责产出「错误码 + 参数」或纯文案 key，实际文案由这里按当前语言渲染。
  static String tOf(String key, [Map<String, String> args = const {}]) =>
      args.isEmpty ? _current.t(key) : _current.tArgs(key, args);

  /// 按指定语言取文案，用于无法读取当前界面语言的历史格式化函数。
  static String tOfLang(
    String languageCode,
    String key, [
    Map<String, String> args = const {},
  ]) {
    final instance = AppLocalizations(Locale(languageCode));
    return args.isEmpty ? instance.t(key) : instance.tArgs(key, args);
  }

  static const Map<String, Map<String, String>> _values = {
    // ---- wallet / workshop ---
    'contract.cliFallbackTitle': {'zh': '命令行备用步骤', 'en': 'Command-line fallback'},
    'contract.cliFallbackSub': {'zh': '想在电脑上编译时，用 Sui CLI 生成字节码再粘贴回来', 'en': 'Prefer to compile on desktop? Generate bytecode with the Sui CLI and paste it back'},
    'contract.compilerArch32': {'zh': '本包未携带 32 位编译器', 'en': 'No 32-bit compiler in this build'},
    'contract.compilerArch32Sub': {'zh': 'Mizu 已为 32 位设备提供 armeabi-v7a 安装包（含 32 位 Move 编译器）。请改装对应版本后重新打开即可直接编译；也可在电脑上用 Sui CLI 编译后把字节码粘贴回来部署。', 'en': 'Mizu ships an armeabi-v7a build with a 32-bit Move compiler. Install that variant and you can compile on-device; you can also compile on desktop with the Sui CLI and paste the bytecode back to deploy.'},
    'contract.useBytecodeInstead': {'zh': '粘贴字节码部署', 'en': 'Paste bytecode to deploy'},
    'error.compilerArch32': {
      'zh': '本包未携带 32 位 Move 编译器，请安装 armeabi-v7a 版本',
      'en': 'This build has no 32-bit Move compiler; install the armeabi-v7a variant',
    },
    'wallet.workshopTitle': {'zh': '合约工坊', 'en': 'Contract Workshop'},
    'wallet.workshopBadge': {'zh': '内置编译器', 'en': 'Built-in Compiler'},
    'wallet.workshopSubtitle': {'zh': '在手机里写 Move、编译、签名发布，全程不需要电脑', 'en': 'Write, compile and publish Move on your phone — no computer needed'},
    'contract.startFromTemplate': {'zh': '从模板开始', 'en': 'Start from template'},
    'contract.pasteBytecode': {'zh': '粘贴字节码部署', 'en': 'Paste bytecode'},
    'contract.compilerReady': {'zh': 'Move 编译器已就绪', 'en': 'Move compiler ready'},
    'contract.compilerReadySub': {'zh': '源码在本机编译，字节码直接发布到链上', 'en': 'Source compiles on-device; bytecode publishes straight to chain'},
    'contract.compilerUnsupported': {'zh': '当前设备未随包分发编译器', 'en': 'No bundled compiler on this device'},
    'contract.compilerUnsupportedSub': {'zh': '仍可使用模板与字节码部署；如需手机编译，请安装 arm64 版本', 'en': 'Templates and bytecode publishing still work; install the arm64 build to compile on-device'},
    'contract.compilerFailed': {'zh': '编译器初始化失败', 'en': 'Compiler failed to initialise'},
    'contract.compilerFailedSub': {'zh': '可能是存储权限或安装包损坏，请在「关于」页查看诊断信息', 'en': 'Likely a storage permission or damaged install; see diagnostics in About'},

    // ---- brand ----
    'appName': {'zh': 'Mizu', 'en': 'Mizu'},
    'appSubtitle': {'zh': 'Sui 生态钱包', 'en': 'Sui Wallet'},
    'appTagline': {'zh': '你的 Sui，由你掌控', 'en': 'Your Sui, in flow'},

    // ---- navigation ----
    'nav.wallet': {'zh': '钱包', 'en': 'Wallet'},
    'nav.activity': {'zh': '交易', 'en': 'Activity'},
    'nav.explorer': {'zh': '链上', 'en': 'Explorer'},
    'nav.settings': {'zh': '设置', 'en': 'Settings'},
    'nav.dapp': {'zh': '应用', 'en': 'DApps'},
    'nav.swap': {'zh': '兑换', 'en': 'Swap'},

    // ---- common ----
    'common.loading': {'zh': '正在同步链上数据', 'en': 'Syncing on-chain data'},
    'common.cancel': {'zh': '取消', 'en': 'Cancel'},
    'common.confirm': {'zh': '确认', 'en': 'Confirm'},
    'common.verify': {'zh': '验证', 'en': 'Verify'},
    'common.verifying': {'zh': '正在验证密码…', 'en': 'Verifying password…'},
    'common.saving': {'zh': '保存中', 'en': 'Saving'},
    'common.encrypting': {'zh': '正在加密托管凭据…', 'en': 'Encrypting credentials…'},
    'unlock.wrongPassword': {'zh': '支付密码不正确', 'en': 'Incorrect password'},
    'common.copy': {'zh': '复制', 'en': 'Copy'},
    'common.copied': {'zh': '已复制', 'en': 'Copied'},
    'common.reload': {'zh': '重新加载', 'en': 'Reload'},
    'common.failed': {'zh': '操作失败', 'en': 'Operation failed'},
    'common.watchWallet': {'zh': '观察钱包', 'en': 'Watch-only'},
    'common.retry': {'zh': '重试', 'en': 'Retry'},

    // ---- wallet home ----
    'wallet.watchMode': {'zh': '观察模式', 'en': 'Watch-only'},
    'wallet.netWorth': {'zh': 'SUI 净资产', 'en': 'SUI net worth'},
    'wallet.marketUnavailable': {'zh': '行情暂不可用', 'en': 'Price unavailable'},
    'wallet.receive': {'zh': '收款', 'en': 'Receive'},
    // 收款码入口已移除（与「收款」重复），第三格改为扫一扫。
    'wallet.receiveCode': {'zh': '收款码', 'en': 'QR code'},
    'wallet.scan': {'zh': '扫一扫', 'en': 'Scan'},
    'wallet.send': {'zh': '转账', 'en': 'Send'},
    'wallet.watchNoSend': {
      'zh': '观察钱包不能转账，请导入钱包后操作',
      'en': 'Watch-only wallets cannot send. Import a wallet first.',
    },
    'wallet.tokens': {'zh': '代币', 'en': 'Tokens'},
    'wallet.netMainnet': {'zh': 'Sui 主网', 'en': 'Sui Mainnet'},
    'wallet.netTestnet': {'zh': '测试网', 'en': 'Testnet'},
    'wallet.netDevnet': {'zh': '开发网', 'en': 'Devnet'},
    'wallet.totalAssets': {'zh': '总资产', 'en': 'Total assets'},
    'wallet.updatedAt': {'zh': '更新于 {time}', 'en': 'Updated at {time}'},
    'wallet.marketSyncing': {'zh': '行情同步中…', 'en': 'Syncing prices…'},
    'wallet.myPortfolioTrend': {'zh': '我的总资产走势', 'en': 'My portfolio'},
    'wallet.portfolioExpand': {'zh': '展开', 'en': 'Expand'},
    'wallet.portfolioCollapse': {'zh': '收起', 'en': 'Collapse'},
    'wallet.portfolioLoading': {'zh': '正在获取数据中…', 'en': 'Fetching data…'},
    'wallet.noPortfolioHistory': {
      'zh': '暂无历史数据（需要足够的交易记录）',
      'en': 'No history yet (needs enough transactions)',
    },
    'wallet.contracts': {'zh': '合约', 'en': 'Contracts'},
    'wallet.recentActivity': {'zh': '最近活动', 'en': 'Recent activity'},
    'wallet.notHeld': {'zh': '未持有', 'en': 'Not held'},
    'wallet.refreshFailedTap': {'zh': '刷新失败，点击重试', 'en': 'Refresh failed — tap to retry'},
    'wallet.nftObjects': {'zh': 'NFT / 对象', 'en': 'NFT / Objects'},
    'wallet.emptyAssets': {'zh': '资产列表为空', 'en': 'No assets yet'},
    'wallet.emptyAssetsHint': {
      'zh': 'SUI 与其他代币会在收到资产后显示在这里。',
      'en': 'SUI and other tokens appear here once received.',
    },
    'wallet.suiNative': {'zh': 'Sui 原生资产', 'en': 'Sui native asset'},
    'wallet.noNft': {'zh': '还没有 NFT 或链上对象', 'en': 'No NFTs or objects yet'},
    'wallet.noNftHint': {
      'zh': '你拥有的非 Coin 对象会原生显示在这里，不经过第三方网页。',
      'en': 'Non-Coin objects you own render natively here — no third-party WebView.',
    },
    'wallet.switchWallet': {'zh': '切换钱包', 'en': 'Switch wallet'},
    'wallet.moreOps': {
      'zh': '更多钱包操作请前往「设置」',
      'en': 'More wallet actions are in Settings',
    },
    'wallet.refreshFailed': {
      'zh': '后台刷新失败，当前显示上次数据',
      'en': 'Background refresh failed, showing cached data',
    },
    'wallet.syncFailed': {
      'zh': '暂时没能同步资产',
      'en': "Couldn't sync assets",
    },

    // ---- unlock ----
    'unlock.welcomeBack': {'zh': '欢迎回来', 'en': 'Welcome back'},
    'unlock.enterPassword': {'zh': '输入支付密码', 'en': 'Enter payment password'},
    'unlock.unlock': {'zh': '解锁钱包', 'en': 'Unlock wallet'},
    'unlock.verifying': {'zh': '正在验证', 'en': 'Verifying'},
    'unlock.fallbackPassword': {'zh': '请先用密码解锁一次以恢复快捷解锁', 'en': 'Sign in with password once to restore quick unlock'},
    'unlock.hint': {
      'zh': '密钥仍在设备安全存储中，解锁验证不会联网',
      'en': 'Keys stay in device secure storage; unlocking is offline',
    },
    'unlock.usePattern': {'zh': '使用图案解锁', 'en': 'Use pattern'},
    'unlock.usePassword': {'zh': '使用密码解锁', 'en': 'Use password'},
    'unlock.switchWallet': {'zh': '换个钱包解锁', 'en': 'Unlock another wallet'},
    'unlock.patternWrong': {'zh': '图案不正确', 'en': 'Wrong pattern'},
    'unlock.verifyingPattern': {'zh': '正在验证图案…', 'en': 'Checking pattern…'},
    'unlock.lockedFor': {'zh': '尝试过多，请 {s} 秒后重试', 'en': 'Too many attempts. Retry in {s}s'},
    'unlock.attemptsLeft': {'zh': '再错 {n} 次将暂时锁定', 'en': '{n} more tries before a temporary lock'},

    // ---- onboarding ----
    'onboard.onlyOnSui': {'zh': 'ONLY ON SUI', 'en': 'ONLY ON SUI'},
    'onboard.heroTitle': {'zh': '链上世界，触手可及', 'en': 'On-chain, within reach'},
    'onboard.heroSub': {
      'zh': '自托管钱包 · 原生链上浏览器',
      'en': 'Self-custody wallet · Native explorer',
    },
    'onboard.headline': {'zh': '你的 Sui，由你掌控', 'en': 'Your Sui, in flow'},
    'onboard.headlineDesc': {
      'zh': '密钥只留在你的设备。创建时加入个人滑动熵，资产、交易与链上数据一站掌握。',
      'en':
          'Keys never leave your device. Personal gesture entropy is mixed at creation; assets, activity and on-chain data in one place.',
    },
    'onboard.create': {'zh': '创建新钱包', 'en': 'Create new wallet'},
    'onboard.import': {'zh': '导入已有钱包', 'en': 'Import existing wallet'},
    'onboard.watchBtn': {
      'zh': '使用观察钱包，只读浏览',
      'en': 'Watch-only mode, browse read-only',
    },
    'onboard.securityFooter': {
      'zh': 'AES-256-GCM · 本地加密 · 助记词不上传',
      'en': 'AES-256-GCM · local encryption · phrase never uploaded',
    },
    'onboard.entropyTitle': {'zh': '加入你的随机性', 'en': 'Add your randomness'},
    'onboard.entropySub': {
      'zh': '在下方区域自由滑动、画圈或随机点击。系统安全随机数仍是主随机源，你的操作会额外混合进 SHA-512。',
      'en':
          'Swipe, circle or tap freely below. The OS CSPRNG stays the primary source; your gestures are extra-mixed through SHA-512.',
    },
    'onboard.phraseLength': {'zh': '助记词长度', 'en': 'Phrase length'},
    'onboard.word12': {'zh': '12 词', 'en': '12 words'},
    'onboard.word24': {'zh': '24 词', 'en': '24 words'},
    'onboard.slideHere': {'zh': '在这里随意滑动', 'en': 'Swipe freely here'},
    'onboard.entropyCollected': {'zh': '熵收集', 'en': 'Entropy collected'},
    'onboard.entropyReady': {'zh': '随机性已就绪', 'en': 'Randomness ready'},
    'onboard.keepSliding': {'zh': '继续滑动', 'en': 'Keep sliding'},
    'onboard.continuePassword': {
      'zh': '继续设置支付密码',
      'en': 'Continue to set password',
    },
    'onboard.encryptTitle': {'zh': '加密你的钱包', 'en': 'Encrypt your wallet'},
    'onboard.walletName': {'zh': '钱包名称（可选）', 'en': 'Wallet name (optional)'},
    'onboard.walletNameHint': {
      'zh': '名字不能重复，之后可在钱包管理里改',
      'en': 'Names must be unique — you can rename it later in wallet management',
    },
    'onboard.encryptSub': {
      'zh': '支付密码用于本地 AES-256-GCM 加密和每次转账确认。我们无法找回此密码。',
      'en':
          'The payment password drives local AES-256-GCM encryption and every transfer confirmation. We cannot recover it.',
    },
    'onboard.passwordMin': {
      'zh': '支付密码（至少 8 位）',
      'en': 'Payment password (min 8)',
    },
    'onboard.passwordAgain': {
      'zh': '再次输入支付密码',
      'en': 'Repeat payment password',
    },
    'onboard.passwordNote': {
      'zh': '请勿使用其他网站的密码。钱包解锁和签名都需要它。',
      'en': "Don't reuse passwords from other sites. Unlocking and signing both need it.",
    },
    'onboard.generate': {'zh': '生成并加密钱包', 'en': 'Generate & encrypt'},
    'onboard.backupTitle': {'zh': '备份助记词', 'en': 'Back up phrase'},
    'onboard.backupSub': {
      'zh': '按顺序离线抄写。任何获得助记词的人都能控制资产，请勿截图或发送给任何人。',
      'en':
          'Write it down offline, in order. Anyone with the phrase controls the assets. Never screenshot or share it.',
    },
    'onboard.safeCopy': {
      'zh': '安全复制（注意剪贴板风险）',
      'en': 'Copy safely (clipboard risk)',
    },
    'onboard.copiedOffline': {
      'zh': '已复制。请仅粘贴到可信的离线备份位置。',
      'en': 'Copied. Paste only to a trusted offline backup.',
    },
    'onboard.neverUpload': {
      'zh': 'Mizu 不会上传助记词。丢失设备前，请确认纸质备份可用。',
      'en': 'Mizu never uploads your phrase. Confirm your paper backup before losing the device.',
    },
    'onboard.doneBackup': {
      'zh': '我已完成离线备份',
      'en': "I've backed up offline",
    },
    'onboard.finalCheck': {'zh': '最后确认一下', 'en': 'Final check'},
    'onboard.finalCheckSub': {
      'zh': '输入对应序号的助记词，确保你的备份准确无误。',
      'en': 'Enter the requested words to confirm your backup is accurate.',
    },
    'onboard.wordN': {'zh': '第 {n} 个单词', 'en': 'Word {n}'},
    'onboard.enterApp': {'zh': '完成，进入 Mizu', 'en': 'Done, enter Mizu'},
    'onboard.importTitle': {'zh': '导入 Sui 钱包', 'en': 'Import Sui wallet'},
    'onboard.stepOf': {'zh': '第 {n} / 4 步', 'en': 'Step {n} of 4'},
    'onboard.importBadge': {'zh': '导入模式', 'en': 'Import'},
    'onboard.watchBadge': {'zh': '观察模式', 'en': 'Watch-only'},
    'onboard.importSub': {
      'zh': '输入标准 BIP-39 的 12 或 24 个英文单词，将按 Sui 的 Ed25519 路径恢复地址。',
      'en':
          'Enter 12 or 24 standard BIP-39 words to restore the address via Sui Ed25519 derivation.',
    },
    'onboard.mnemonicHint': {
      'zh': '助记词，以空格分隔',
      'en': 'Recovery phrase, space-separated',
    },
    'onboard.setNewPassword': {
      'zh': '设置新的支付密码',
      'en': 'Set new payment password',
    },
    'onboard.importLocal': {
      'zh': '导入过程完全在本地完成。请确认周围没有摄像头或旁观者。',
      'en': 'Importing is fully local. Make sure no cameras or bystanders are watching.',
    },
    'onboard.verifyImport': {'zh': '验证并导入', 'en': 'Verify & import'},
    'onboard.watchTitle': {
      'zh': '观察任意 Sui 地址',
      'en': 'Watch any Sui address',
    },
    'onboard.watchSub': {
      'zh': '无需助记词，可查看资产、NFT 和交易。观察模式不能签名或转账。',
      'en':
          'No phrase needed. View assets, NFTs and activity. Watch-only cannot sign or send.',
    },
    'onboard.addressHint': {'zh': '0x + 64 位地址', 'en': '0x + 64-char address'},
    'onboard.watchPublic': {
      'zh': '观察地址是公开链上信息，不包含任何私钥。',
      'en': 'Watched addresses are public on-chain data with no private key.',
    },
    'onboard.startWatch': {'zh': '开始观察', 'en': 'Start watching'},
    'onboard.passwordTooShort': {
      'zh': '支付密码至少需要 8 个字符',
      'en': 'The password needs at least 8 characters',
    },
    'onboard.passwordMismatch': {
      'zh': '两次输入的密码不一致',
      'en': 'The two passwords do not match',
    },
    'onboard.importPasswordReq': {
      'zh': '请设置至少 8 位密码，并确保两次输入一致',
      'en': 'Set a password of at least 8 characters and make sure both match',
    },
    'onboard.verifyFail': {
      'zh': '助记词验证未通过，请返回核对后再试',
      'en': 'Verification failed. Go back, check and try again',
    },
    'onboard.secureTitle': {'zh': '选择你的解锁方式', 'en': 'Choose how to unlock'},
    'onboard.secureSub': {
      'zh': '支付密码始终可用。你可以同时开启生物识别或图案，让日常解锁更快。',
      'en': 'The payment password always works. Add biometrics or a pattern for faster daily unlock.',
    },
    'onboard.securePassword': {'zh': '支付密码', 'en': 'Payment password'},
    'onboard.securePasswordDesc': {'zh': '始终可用，最高安全等级', 'en': 'Always available, highest security'},
    'onboard.secureBio': {'zh': '指纹 / 面容解锁', 'en': 'Biometric unlock'},
    'onboard.secureBioDesc': {'zh': '使用设备生物识别快速解锁', 'en': 'Unlock with device biometrics'},
    'onboard.securePattern': {'zh': '九宫格图案解锁', 'en': 'Pattern unlock'},
    'onboard.securePatternDesc': {'zh': '连接至少 4 个点，避免简单形状', 'en': 'Connect at least 4 dots, avoid simple shapes'},
    'onboard.secureExclusive': {
      'zh': '指纹与图案只能同时开启一种：后开的那一种会自动替换前一种。支付密码始终可用。',
      'en': 'Fingerprint and pattern are mutually exclusive: enabling one replaces the other. Your password always works.',
    },
    'onboard.patternWeak': {
      'zh': '图案太简单：请至少连接 4 个点，避免直线或常见形状',
      'en': 'Pattern too simple: connect at least 4 dots and avoid straight lines',
    },
    'onboard.patternOk': {'zh': '图案已就绪，再次绘制以确认', 'en': 'Pattern captured, draw again to confirm'},
    'onboard.patternMismatch': {'zh': '两次图案不一致，请重新设置', 'en': 'Patterns do not match, try again'},
    'onboard.patternDraw': {'zh': '请绘制解锁图案（至少 4 个点）', 'en': 'Draw an unlock pattern (at least 4 dots)'},
    'onboard.patternSet': {'zh': '图案解锁已开启', 'en': 'Pattern unlock enabled'},
    'onboard.bioEnabled': {'zh': '指纹 / 面容已开启，下次进入钱包时生效', 'en': 'Biometric unlock enabled, takes effect next unlock'},
    'onboard.bioFailed': {'zh': '开启失败：请确认系统已录入指纹，并授予应用权限', 'en': 'Enable failed: ensure a fingerprint is enrolled and permission granted'},
    'onboard.returnWallet': {'zh': '返回钱包', 'en': 'Back to wallet'},
    'onboard.startApp': {'zh': '完成，进入 Mizu', 'en': 'Done, enter Mizu'},
    'onboard.bioUnavailable': {'zh': '此设备未启用生物识别', 'en': 'Biometrics not available on this device'},

    // ---- settings ----
    'settings.title': {'zh': '设置', 'en': 'Settings'},
    'settings.subtitle': {
      'zh': '钱包、安全与网络偏好',
      'en': 'Wallet, security & network',
    },
    'settings.lockNow': {'zh': '立即锁定', 'en': 'Lock now'},
    'settings.walletNetwork': {'zh': '钱包与网络', 'en': 'Wallet & network'},
    'settings.suiNetwork': {'zh': 'Sui 网络', 'en': 'Sui network'},
    'settings.mainnet': {'zh': '主网', 'en': 'Mainnet'},
    'settings.testnet': {'zh': '测试网', 'en': 'Testnet'},
    'settings.devnet': {'zh': '开发网', 'en': 'Devnet'},
    'settings.mainnetSub': {'zh': '真实资产', 'en': 'Real assets'},
    'settings.testnetSub': {'zh': '开发调试', 'en': 'Development & testing'},
    'settings.devnetSub': {'zh': '最新特性', 'en': 'Latest features'},
    'settings.networkWarning': {
      'zh': '已切换测试网络，请勿将测试资产当作主网资产',
      'en': 'Switched to a test network. Do not treat test assets as mainnet assets.',
    },
    'settings.nodes': {'zh': '节点与测速', 'en': 'Nodes & speed'},
    'settings.nodesSub': {
      'zh': 'GraphQL · 自动选择 / 自定义节点',
      'en': 'GraphQL · auto / custom node',
    },
    'settings.addWallet': {'zh': '添加或导入钱包', 'en': 'Add or import wallet'},
    'settings.addWalletSub': {
      'zh': '每个钱包独立 AES-GCM 加密',
      'en': 'Each wallet is independently AES-GCM encrypted',
    },
    'settings.security': {'zh': '安全', 'en': 'Security'},
    'settings.securityUnlock': {'zh': '保护方式', 'en': 'Protection'},
    'settings.biometricUnlock': {'zh': '指纹 / 面容解锁', 'en': 'Biometric unlock'},
    'settings.biometricUnlockSub': {'zh': '使用设备生物识别快速解锁', 'en': 'Unlock with device biometrics'},
    'settings.patternUnlock': {'zh': '图案解锁', 'en': 'Pattern unlock'},
    'settings.patternUnlockSub': {'zh': '九宫格图案快速解锁', 'en': 'Unlock with a 3x3 pattern'},
    'settings.patternOn': {'zh': '已开启', 'en': 'Enabled'},
    'settings.patternOff': {'zh': '未开启', 'en': 'Disabled'},
    // 同一钱包只保留一种快捷解锁：两套凭据并存会让用户分不清该按哪个，
    // 也等于给同一个 vault 多开一道门。切换前必须说清楚。
    'settings.patternReplacesBio': {
      'zh': '设置图案会自动关闭本钱包的指纹',
      'en': 'Setting a pattern turns off fingerprint for this wallet',
    },
    'settings.bioReplacesPattern': {
      'zh': '开启指纹会自动关闭本钱包的图案',
      'en': 'Enabling fingerprint turns off the pattern for this wallet',
    },
    // 解锁 / 签名是两个独立用途，各配一种方式；都只对当前钱包生效。
    'sign.usePassword': {'zh': '改用支付密码', 'en': 'Use password instead'},
    'sign.drawToConfirm': {'zh': '画出图案以确认这笔操作', 'en': 'Draw your pattern to confirm'},
    // ── 凭据层（录什么）与用途层（何时问）────────────────────────
    'settings.credStateOn': {'zh': '已录入', 'en': 'Set up'},
    'settings.credStateOff': {'zh': '未录入', 'en': 'Not set up'},
    'settings.passwordAlways': {'zh': '始终可用，无法关闭', 'en': 'Always available'},
    'settings.credRemove': {'zh': '删除', 'en': 'Remove'},
    'settings.credRemoved': {'zh': '已删除', 'en': 'Removed'},
    'settings.patternReset': {'zh': '重设图案', 'en': 'Change pattern'},
    'settings.bioRenew': {'zh': '重新录入', 'en': 'Re-enroll'},
    'settings.whenToAsk': {'zh': '何时要求验证', 'en': 'When to ask'},
    'settings.whenToAskHint': {
      'zh': '指纹和图案可以同时录入，实际按指纹、图案、支付密码的顺序取第一个可用的。',
      'en': 'Fingerprint and pattern can both be set up. The first available one is used: fingerprint, then pattern, then password.',
    },
    'settings.usageUnlock': {'zh': '打开 App 时', 'en': 'Opening the app'},
    'settings.usageUnlockSub': {'zh': '进入这个钱包时用{m}', 'en': 'Use {m} when opening this wallet'},
    'settings.usageSign': {'zh': '确认转账前', 'en': 'Before signing'},
    'settings.usageSignSub': {'zh': '转账、兑换、dApp、合约调用与多签用{m}', 'en': 'Use {m} for transfers, swaps, dApps, contracts and multisig'},
    'settings.noQuickHint': {'zh': '先在上面录入图案或指纹', 'en': 'Set up a pattern or fingerprint above first'},
    'settings.unlockMethod': {'zh': '解锁方式', 'en': 'Unlock method'},
    'settings.signMethod': {'zh': '签名确认', 'en': 'Confirm before signing'},
    'settings.onlyForWallet': {'zh': '仅对「{w}」有效', 'en': 'Only for "{w}"'},
    'settings.methodPassword': {'zh': '支付密码', 'en': 'Password'},
    'settings.methodPattern': {'zh': '九宫格图案', 'en': 'Pattern'},
    'settings.methodBiometric': {'zh': '指纹 / 面容', 'en': 'Fingerprint / Face'},
    'settings.perWalletHint': {
      'zh': '以上各项只对「{w}」生效。其它钱包各自独立，切换钱包后可在同一位置单独设置。',
      'en': 'These apply only to "{w}". Other wallets keep their own settings.',
    },
    'settings.methodUpdated': {'zh': '已更新', 'en': 'Updated'},
    'settings.signMethodHint': {
      'zh': '转账、兑换、dApp 与合约调用在签名前用这种方式确认',
      'en': 'Used to confirm transfers, swaps, dApps and contract calls before signing',
    },
    'settings.unlockMethodHint': {
      'zh': '每次打开 App 进入这个钱包时使用',
      'en': 'Used each time you open this wallet',
    },
    'settings.verifyForSecurity': {'zh': '验证支付密码后继续', 'en': 'Verify payment password to continue'},
    'settings.patternSetFailed': {'zh': '图案设置失败，请重试', 'en': 'Failed to set pattern, try again'},
    'settings.signPatternEnabled': {'zh': '签名图案已开启', 'en': 'Signing pattern enabled'},
    'settings.signPatternEnabledHint': {
      'zh': '转账、兑换、dApp 与合约调用在签名前会要求画这个图案',
      'en': 'Transfers, swaps, dApps and contract calls will ask for this pattern before signing',
    },
    'settings.patternRetry': {'zh': '图案不一致，重新设置', 'en': 'Patterns differ, start over'},
    'settings.patternConfirm': {'zh': '再画一次确认', 'en': 'Draw it again to confirm'},
    'settings.patternDrawHint': {'zh': '至少连接 4 个点，避免直线与常见形状', 'en': 'Connect at least 4 dots, avoid straight lines'},
    'settings.patternConfirmHint': {'zh': '请重复刚才的图案，两次一致才会生效', 'en': 'Repeat the same pattern; it takes effect only if both match'},
    'settings.patternSaving': {'zh': '正在安全保存…', 'en': 'Saving securely…'},
    'settings.patternSavingHint': {'zh': '正在加密写入本机安全存储，请勿退出', 'en': 'Encrypting to local secure storage. Please stay on this page'},
    'settings.patternEnabled': {'zh': '图案解锁已开启', 'en': 'Pattern unlock enabled'},
    'settings.patternEnabledHint': {'zh': '下次打开钱包可用图案快速解锁', 'en': 'Use your pattern to unlock next time'},
    'settings.disablePatternSub': {'zh': '关闭后需使用密码或指纹解锁', 'en': 'After disabling, unlock with password or biometrics'},
    'settings.backupMnemonic': {'zh': '备份助记词', 'en': 'Back up recovery phrase'},
    'settings.backupHint': {
      'zh': '支付密码验证后显示',
      'en': 'Revealed after password verification',
    },
    'settings.watchNoMnemonic': {
      'zh': '观察钱包没有助记词',
      'en': 'Watch-only wallets have no phrase',
    },
    'settings.securityInfo': {'zh': '安全说明', 'en': 'Security info'},
    'settings.securityInfoSub': {
      'zh': '本地签名 · 防截屏 · 禁止云备份',
      'en': 'Local signing · anti-screenshot · no cloud backup',
    },
    'settings.appearance': {'zh': '外观', 'en': 'Appearance'},
    'scan.copied': {'zh': '已复制到剪贴板', 'en': 'Copied to clipboard'},
    'scan.hint': {'zh': '把二维码放进框里', 'en': 'Put the QR code inside the frame'},
    'scan.hintSub': {'zh': '识别到地址可直接转账，识别到网址可直接打开', 'en': 'Addresses go straight to send, links open in the browser'},
    'scan.cameraError': {'zh': '无法打开相机', 'en': 'Camera unavailable'},
    'scan.flashlight': {'zh': '手电筒', 'en': 'Flashlight'},
    'settings.marketColors': {'zh': '行情配色', 'en': 'Market colours'},
    'settings.redUp': {'zh': '红涨绿跌（中国大陆习惯）', 'en': 'Red up, green down (China convention)'},
    'settings.greenUp': {'zh': '绿涨红跌（欧美习惯）', 'en': 'Green up, red down (Western convention)'},
    'settings.darkMode': {'zh': '深色模式', 'en': 'Dark mode'},
    'settings.darkModeSub': {
      'zh': '切换后立即应用到所有页面',
      'en': 'Applied instantly to all pages',
    },
    'settings.language': {'zh': '语言 / Language', 'en': 'Language'},
    'settings.languageZh': {'zh': '简体中文', 'en': 'Simplified Chinese'},
    'settings.languageEn': {'zh': 'English', 'en': 'English'},
    'settings.currency': {'zh': '计价货币', 'en': 'Display currency'},
    'settings.currencySub': {
      'zh': '所有金额按此货币显示（全局）',
      'en': 'All amounts are shown in this currency (global)',
    },
    'settings.languageSub': {
      'zh': '界面显示语言',
      'en': 'Interface language',
    },
    'settings.about': {'zh': '关于', 'en': 'About'},
    'settings.version': {'zh': '版本', 'en': 'Version'},
    'settings.dataSource': {'zh': '链上数据接口', 'en': 'On-chain data source'},
    'settings.dataSourceSub': {
      'zh': 'Sui 官方 GraphQL / gRPC\n不包含第三方区块站 WebView',
      'en': 'Sui official GraphQL / gRPC\nNo third-party explorer WebView',
    },
    'crash.title': {'zh': '最近错误报告', 'en': 'Recent error report'},
    'crash.tile': {'zh': '最近错误报告', 'en': 'Recent error report'},
    'crash.tileDesc': {'zh': 'App 检测到异常，可复制内容反馈给开发者', 'en': 'An error was detected. Copy it to report to the developer'},
    'crash.copy': {'zh': '复制', 'en': 'Copy'},
    'crash.copied': {'zh': '已复制到剪贴板', 'en': 'Copied to clipboard'},
    'crash.clear': {'zh': '清除', 'en': 'Clear'},
    'settings.deleteWallet': {
      'zh': '从本机删除当前钱包',
      'en': 'Remove current wallet from device',
    },
    'settings.verifyPassword': {'zh': '验证支付密码', 'en': 'Verify payment password'},
    'settings.password': {'zh': '支付密码', 'en': 'Payment password'},
    'settings.deleteTitle': {'zh': '删除本机钱包？', 'en': 'Remove wallet?'},
    'settings.deleteBody': {
      'zh': '只会删除本机加密数据，不影响链上资产。没有助记词备份将无法恢复，请谨慎操作。',
      'en':
          'Only local encrypted data is removed; on-chain assets are unaffected. Without a phrase backup it cannot be recovered.',
    },
    'settings.confirmDelete': {'zh': '确认删除', 'en': 'Remove'},
    'settings.mnemonicWarning': {
      'zh': '请勿截图、拍照或分享。任何获得这些单词的人都能转移你的全部资产。',
      'en':
          'Never screenshot, photograph or share. Anyone with these words can move all your assets.',
    },
    'settings.mnemonicCopyRisk': {
      'zh': '已复制，请注意剪贴板安全风险',
      'en': 'Copied. Mind the clipboard security risk.',
    },

    // ---- security model sheet ----
    'sec.modelTitle': {'zh': 'Mizu 安全模型', 'en': 'Mizu security model'},
    'sec.randomness': {'zh': '随机性', 'en': 'Randomness'},
    'sec.randomnessDesc': {
      'zh': '操作系统 CSPRNG + 用户触摸熵，经 SHA-512 混合生成 BIP-39 熵。',
      'en': 'OS CSPRNG + user gesture entropy, mixed through SHA-512 into BIP-39 entropy.',
    },
    'sec.encryption': {'zh': '静态加密', 'en': 'Encryption at rest'},
    'sec.encryptionDesc': {
      'zh': 'PBKDF2-HMAC-SHA256（210,000 轮）派生密钥，AES-256-GCM 加密每个助记词。',
      'en':
          'PBKDF2-HMAC-SHA256 (210,000 rounds) derives the key; AES-256-GCM encrypts each phrase.',
    },
    'sec.platform': {'zh': '平台保护', 'en': 'Platform protection'},
    'sec.platformDesc': {
      'zh': 'Android Keystore / iOS Keychain 再保护钱包容器，禁止 Android 云备份，敏感页 FLAG_SECURE。',
      'en':
          'Android Keystore / iOS Keychain guard the vault; Android cloud backup disabled; sensitive pages use FLAG_SECURE.',
    },
    'sec.signing': {'zh': '交易签名', 'en': 'Transaction signing'},
    'sec.signingDesc': {
      'zh': 'Sui Ed25519，SLIP-10 路径 44\'/784\'/0\'/0\'/0\'；签名前强制展示交易与 Gas。',
      'en':
          "Sui Ed25519, SLIP-10 path 44'/784'/0'/0'/0'; transaction and gas are shown before signing.",
    },
    'sec.important': {'zh': '重要提示', 'en': 'Important'},
    'sec.importantDesc': {
      'zh': '这是自托管软件，无法替你找回助记词或支付密码。上线前仍建议进行独立安全审计。',
      'en':
          'This is self-custody software and cannot recover your phrase or password. Independent security audit is advised before release.',
    },

    // ---- send / receive / asset / activity / explorer / node ----
    'send.title': {'zh': '转账 SUI', 'en': 'Send SUI'},
    'send.recipient': {'zh': '收款地址', 'en': 'Recipient address'},
    'send.amount': {'zh': '金额', 'en': 'Amount'},
    'send.max': {'zh': '最大', 'en': 'MAX'},
    'send.balance': {'zh': '可用余额', 'en': 'Available'},
    'send.password': {'zh': '支付密码', 'en': 'Payment password'},
    'send.confirm': {'zh': '确认转账', 'en': 'Confirm transfer'},
    'send.review': {'zh': '确认交易', 'en': 'Review transaction'},
    'send.fee': {'zh': '预估 Gas', 'en': 'Estimated gas'},
    'send.recipientLabel': {'zh': '收款方', 'en': 'Recipient'},
    'send.networkLabel': {'zh': '网络', 'en': 'Network'},
    'send.success': {'zh': '转账已提交', 'en': 'Transfer submitted'},
    'send.failed': {'zh': '转账失败', 'en': 'Transfer failed'},
    'send.viewOnChain': {'zh': '查看链上详情', 'en': 'View on-chain'},

    'receive.title': {'zh': '收款', 'en': 'Receive'},
    'receive.hint': {
      'zh': '只接收 Sui 网络资产。发送方使用此地址向你的钱包转账。',
      'en': 'Only Sui network assets. Senders transfer to your wallet with this address.',
    },
    'receive.copyAddress': {'zh': '复制地址', 'en': 'Copy address'},
    'receive.share': {'zh': '分享', 'en': 'Share'},

    'asset.title': {'zh': '资产详情', 'en': 'Asset details'},
    'asset.balance': {'zh': '余额', 'en': 'Balance'},
    'asset.coinType': {'zh': '代币类型', 'en': 'Coin type'},
    'asset.send': {'zh': '转账', 'en': 'Send'},
    'asset.receive': {'zh': '收款', 'en': 'Receive'},

    'activity.title': {'zh': '交易记录', 'en': 'Activity'},
    'activity.subtitle': {
      'zh': '你地址相关的链上交易',
      'en': 'On-chain transactions for your address',
    },
    'activity.empty': {'zh': '暂无交易记录', 'en': 'No transactions yet'},
    'activity.emptyHint': {
      'zh': '该地址尚未在 Sui 网络上产生交易。',
      'en': 'This address has no transactions on Sui yet.',
    },
    'activity.success': {'zh': '成功', 'en': 'Success'},
    'activity.failed': {'zh': '失败', 'en': 'Failed'},
    'activity.swap': {'zh': '兑换', 'en': 'Swapped'},
    'activity.received': {'zh': '收到', 'en': 'Received'},
    'activity.sent': {'zh': '转出', 'en': 'Sent'},

    'explorer.title': {'zh': '链上浏览器', 'en': 'Explorer'},
    'explorer.subtitle': {
      'zh': '原生接入 Sui，不加载第三方网页',
      'en': 'Native Sui access, no third-party page',
    },
    'explorer.searchHint': {
      'zh': '搜索地址 / 交易 / 对象 / Checkpoint',
      'en': 'Search address / txn / object / checkpoint',
    },
    'explorer.networkStats': {'zh': '网络概览', 'en': 'Network overview'},
    'explorer.epoch': {'zh': 'Epoch', 'en': 'Epoch'},
    'explorer.checkpoint': {'zh': 'Checkpoint', 'en': 'Checkpoint'},
    'explorer.gasPrice': {'zh': '参考 Gas', 'en': 'Reference gas'},
    'explorer.totalTx': {'zh': '累计交易', 'en': 'Total transactions'},
    'explorer.tps': {'zh': '实时 TPS', 'en': 'Live TPS'},
    'explorer.latestCheckpoints': {'zh': '最新 Checkpoint', 'en': 'Latest checkpoints'},
    'explorer.latestTx': {'zh': '最新交易', 'en': 'Latest transactions'},
    'explorer.invalidInput': {
      'zh': '未识别该输入，请输入有效地址、交易摘要或对象 ID',
      'en': 'Unrecognized input. Enter a valid address, digest or object ID',
    },
    'explorer.notFound': {'zh': '未找到相关数据', 'en': 'Nothing found'},

    'node.title': {'zh': '节点与测速', 'en': 'Nodes & speed'},
    'node.subtitle': {
      'zh': '选择或添加 Sui GraphQL 节点',
      'en': 'Choose or add a Sui GraphQL node',
    },
    'node.add': {'zh': '添加自定义节点', 'en': 'Add custom node'},
    'node.name': {'zh': '节点名称', 'en': 'Node name'},
    'node.url': {'zh': 'GraphQL 地址（HTTPS）', 'en': 'GraphQL URL (HTTPS)'},
    'node.test': {'zh': '测速', 'en': 'Test'},
    'node.latency': {'zh': '延迟', 'en': 'Latency'},
    'node.delete': {'zh': '删除', 'en': 'Delete'},

    'detail.transaction': {'zh': '交易详情', 'en': 'Transaction'},
    'detail.object': {'zh': '对象详情', 'en': 'Object'},
    'detail.checkpointDetail': {'zh': 'Checkpoint 详情', 'en': 'Checkpoint'},
    'detail.sender': {'zh': '发送方', 'en': 'Sender'},
    'detail.recipient': {'zh': '接收方', 'en': 'Recipient'},
    'detail.counterparty': {'zh': '交互方', 'en': 'Counterparty'},
    'detail.status': {'zh': '状态', 'en': 'Status'},
    'detail.timestamp': {'zh': '时间', 'en': 'Time'},
    'detail.gasUsed': {'zh': 'Gas 消耗', 'en': 'Gas used'},
    'detail.gasSummary': {'zh': 'Gas 明细', 'en': 'Gas breakdown'},
    'detail.computation': {'zh': '计算成本', 'en': 'Computation'},
    'detail.storage': {'zh': '存储成本', 'en': 'Storage'},
    'detail.storageRebate': {'zh': '存储返还', 'en': 'Storage rebate'},
    // 净费用 = 计算费 + 存储费 − 存储返还。链上没有这个字段，由前端计算。
    'detail.netGas': {'zh': '净费用（实际支付）', 'en': 'Net fee (actual)'},
    'detail.nonRefundable': {'zh': '不可退还费用', 'en': 'Non-refundable fee'},
    'detail.balanceChanges': {'zh': '余额变动', 'en': 'Balance changes'},
    'detail.owner': {'zh': '所有者', 'en': 'Owner'},
    'detail.version': {'zh': '版本', 'en': 'Version'},
    'detail.digest': {'zh': '摘要', 'en': 'Digest'},
    'detail.type': {'zh': '类型', 'en': 'Type'},
    'detail.contents': {'zh': '内容', 'en': 'Contents'},
    'detail.previousTx': {'zh': '上一笔交易', 'en': 'Previous transaction'},
    'detail.validatorSig': {'zh': '验证者签名', 'en': 'Validator signature'},
    'detail.transactions': {'zh': '交易列表', 'en': 'Transactions'},

    // ---- supplemental keys (i18n pass) ----
    'tile.systemTx': {'zh': '系统交易', 'en': 'System transaction'},
    'tile.programmableTx': {'zh': '可编程交易', 'en': 'Programmable transaction'},
    'tile.sent': {'zh': '转出', 'en': 'Sent'},
    'tile.received': {'zh': '收到', 'en': 'Received'},
    'tile.swapTx': {'zh': '兑换交易', 'en': 'Swap'},
    'detail.unknownAddress': {'zh': '未知地址', 'en': 'Unknown address'},
    'detail.notFound': {
      'zh': '链上未找到对应数据，请检查网络或输入',
      'en': 'Nothing found on-chain; check network or input',
    },
    'detail.addressDetail': {'zh': '地址详情', 'en': 'Address'},
    'detail.addressSub': {
      'zh': 'Sui 地址 · 所有数据来自链上',
      'en': 'Sui address · all data from the chain',
    },
    'detail.fullAddress': {'zh': '完整地址', 'en': 'Full address'},
    'detail.tokenAssets': {'zh': '代币资产', 'en': 'Token assets'},
    'detail.noToken': {'zh': '该地址暂无代币余额', 'en': 'No token balances yet'},
    'detail.objects': {'zh': '链上对象', 'en': 'On-chain objects'},
    'detail.noObjects': {
      'zh': '暂无可显示的非 Coin 对象',
      'en': 'No non-Coin objects to show',
    },
    'detail.recentTx': {'zh': '最近交易', 'en': 'Recent transactions'},
    'detail.noRelatedTx': {'zh': '暂无相关交易', 'en': 'No related transactions'},
    'detail.moveContents': {'zh': 'Move 内容', 'en': 'Move contents'},
    'detail.copyDigest': {'zh': '复制交易 Digest', 'en': 'Copy transaction digest'},
    'detail.success': {'zh': '交易执行成功', 'en': 'Transaction succeeded'},
    'detail.failed': {'zh': '交易执行失败', 'en': 'Transaction failed'},
    'detail.txDigest': {'zh': '交易 Digest', 'en': 'Transaction digest'},
    'detail.execTime': {'zh': '执行时间', 'en': 'Executed at'},
    'detail.actualGas': {'zh': '实际 Gas', 'en': 'Actual gas'},
    'detail.gasBudget': {'zh': 'Gas 预算', 'en': 'Gas budget'},
    'detail.gasPrice': {'zh': 'Gas 价格', 'en': 'Gas price'},
    'detail.txInCheckpoint': {'zh': '本页交易数', 'en': 'Transactions on page'},
    'detail.noTxInCheckpoint': {
      'zh': '此 Checkpoint 没有交易',
      'en': 'This checkpoint has no transactions',
    },
    'detail.containsTx': {'zh': '包含的交易', 'en': 'Contained transactions'},
    'detail.noBalanceChange': {
      'zh': '无余额变动或节点暂未索引',
      'en': 'No balance changes or not indexed yet',
    },
    'detail.objectId': {'zh': '对象 ID', 'en': 'Object ID'},

    // ---- detail screen ----
    'detail.memoLocalHint': {
      'zh': '仅本地可见，不会上链',
      'en': 'Stored locally only — never written on-chain',
    },
    'detail.pageTitleTx': {'zh': '交易详情', 'en': 'Transaction'},
    'detail.pageTitleCheckpoint': {'zh': '区块详情', 'en': 'Checkpoint'},
    'detail.pageTitleAddress': {'zh': '地址详情', 'en': 'Address'},
    'detail.pageTitleObject': {'zh': '对象详情', 'en': 'Object'},
    'detail.copyHash': {'zh': '复制哈希', 'en': 'Copy hash'},
    'detail.txHashCopied': {'zh': '交易哈希已复制', 'en': 'Transaction hash copied'},
    'detail.noDataYet': {'zh': '暂时拿不到数据', 'en': 'Data unavailable for now'},
    'detail.txSuccess': {'zh': '交易成功', 'en': 'Transaction succeeded'},
    'detail.txFailed': {'zh': '交易失败', 'en': 'Transaction failed'},
    'detail.calledMethods': {'zh': '调用的方法', 'en': 'Called methods'},
    'detail.memoLabel': {'zh': '备注', 'en': 'Memo'},
    'detail.memoOnChain': {'zh': '已上链', 'en': 'On-chain'},
    'detail.memoLocalOnly': {'zh': '仅本地', 'en': 'Local only'},
    'detail.tokenChanges': {'zh': '代币变动', 'en': 'Token changes'},
    'detail.tokenChangesSubtitle': {
      'zh': '按地址聚合后的净额',
      'en': 'Net amount per address',
    },
    'detail.noTokenChanges': {
      'zh': '这笔交易没有代币余额变动',
      'en': 'This transaction has no token balance changes',
    },
    'detail.nftObjects': {'zh': 'NFT / 对象', 'en': 'NFTs / objects'},
    'detail.nftObjectsSubtitle': {
      'zh': '这笔交易创建或转移的对象',
      'en': 'Objects created or transferred by this transaction',
    },
    'detail.tagCreated': {'zh': '新建', 'en': 'Created'},
    'detail.tagDeleted': {'zh': '删除', 'en': 'Deleted'},
    'detail.tagTransferred': {'zh': '转移', 'en': 'Transferred'},
    'detail.publishedPackages': {'zh': '发布的合约', 'en': 'Published packages'},
    'detail.events': {'zh': '事件', 'en': 'Events'},
    'detail.eventsCount': {'zh': '{count} 条', 'en': '{count}'},
    'detail.eventsEmptyOrUnparsed': {
      'zh': '无事件或节点无法解析',
      'en': 'No events, or the node could not parse them',
    },
    'detail.eventsEmptyHint': {
      'zh': '这笔交易没有可展示的事件。部分自定义类型的事件节点无法推算布局，Mizu 会跳过而不是让整页报错。',
      'en': 'This transaction has no events to show. Mizu skips event types it cannot lay out instead of failing the page.',
    },
    'detail.txInfo': {'zh': '交易信息', 'en': 'Transaction info'},
    'detail.txHash': {'zh': '交易哈希', 'en': 'Transaction hash'},
    'detail.senderLabel': {'zh': '发送方', 'en': 'Sender'},
    'detail.recipientLabel': {'zh': '接收方', 'en': 'Recipient'},
    'detail.fetchingData': {'zh': '正在获取数据中…', 'en': 'Fetching data…'},
    'detail.systemLabel': {'zh': '系统', 'en': 'System'},
    'detail.gasSponsor': {'zh': 'Gas 代付', 'en': 'Gas sponsor'},
    'detail.gasActual': {'zh': '实际消耗', 'en': 'Actual cost'},
    'detail.gasBudgetLabel': {'zh': '预算', 'en': 'Budget'},
    'detail.gasUnitPrice': {'zh': 'Gas 单价', 'en': 'Gas unit price'},
    'detail.gasCompute': {'zh': '计算', 'en': 'Computation'},
    'detail.gasStorage': {'zh': '存储', 'en': 'Storage'},
    'detail.eventLayoutUnknown': {
      'zh': '节点无法解析该事件的字段布局，仅展示类型',
      'en': 'The node could not resolve this event layout — showing the type only',
    },
    'detail.checkpointTxCount': {'zh': '{count} 笔交易', 'en': '{count} txs'},
    'detail.checkpointHash': {'zh': '区块哈希', 'en': 'Checkpoint hash'},
    'detail.networkTotalTx': {'zh': '全网交易数', 'en': 'Network total transactions'},
    'detail.checkpointTxs': {'zh': '区块内交易', 'en': 'Transactions in checkpoint'},
    'detail.countTx': {'zh': '{count} 笔', 'en': '{count}'},
    'detail.emptyCheckpoint': {
      'zh': '这个区块里没有交易（Sui 允许空区块）',
      'en': 'This checkpoint has no transactions (Sui allows empty checkpoints)',
    },
    'detail.latestTx': {'zh': '最新交易', 'en': 'Latest transaction'},
    'detail.onchainContents': {'zh': '链上内容', 'en': 'On-chain contents'},

    // ---- 交易详情五分区（对齐 OKX 浏览器）----
    'detail.section.overview': {'zh': '概览', 'en': 'Overview'},
    'detail.section.inputs': {'zh': '输入', 'en': 'Inputs'},
    'detail.section.commands': {'zh': '交易', 'en': 'Transactions'},
    'detail.section.balances': {'zh': '余额变化', 'en': 'Balance changes'},
    'detail.section.objects': {'zh': '对象变化', 'en': 'Object changes'},
    // 顶部分段条用的短标签：五段等分，长标签会被 FittedBox 压小、相邻两段
    // 还会挤在一起（截图里「余额变化 / 对象变化」就是这样）。
    'detail.tab.overview': {'zh': '概览', 'en': 'Overview'},
    'detail.tab.inputs': {'zh': '输入', 'en': 'Inputs'},
    'detail.tab.commands': {'zh': '交易', 'en': 'Calls'},
    'detail.tab.balances': {'zh': '余额', 'en': 'Balance'},
    'detail.tab.objects': {'zh': '对象', 'en': 'Objects'},
    'detail.noTxInputs': {
      'zh': '这笔交易没有可解析的输入项',
      'en': 'No resolvable inputs in this transaction',
    },
    'detail.noTxCommands': {
      'zh': '这笔交易没有可解析的指令',
      'en': 'No resolvable commands in this transaction',
    },
    'detail.noObjectChanges': {
      'zh': '这笔交易没有对象变化',
      'en': 'No object changes in this transaction',
    },
    'detail.txInputsCount': {'zh': '{count} 项输入', 'en': '{count} inputs'},
    'detail.txBalanceGroups': {'zh': '{count} 个代币', 'en': '{count} tokens'},
    'detail.inputPure': {'zh': '纯值', 'en': 'Pure'},
    'detail.inputMoveValue': {'zh': 'Move 值', 'en': 'Move value'},
    'detail.inputOwned': {'zh': '自有对象', 'en': 'Owned object'},
    'detail.inputShared': {'zh': '共享对象', 'en': 'Shared object'},
    'detail.inputReceiving': {'zh': '接收中对象', 'en': 'Receiving object'},
    'detail.inputWithdraw': {'zh': '余额提取', 'en': 'Balance withdraw'},
    'detail.inputMutable': {'zh': '可变', 'en': 'Mutable'},
    'detail.inputImmutable': {'zh': '不可变', 'en': 'Immutable'},

    'send.invalidAddress': {
      'zh': '请输入 0x 开头的 64 位 Sui 地址',
      'en': 'Enter a 64-char Sui address starting with 0x',
    },
    'send.invalidAmount': {
      'zh': '请输入有效金额，最多 9 位小数',
      'en': 'Enter a valid amount (up to 9 decimals)',
    },
    'send.insufficient': {
      'zh': '余额不足以覆盖金额与预估 Gas',
      'en': 'Balance insufficient for amount plus estimated gas',
    },
    'send.reviewSub': {
      'zh': '请逐项核对。签名只在本机完成，密码和助记词不会发送给节点。',
      'en':
          'Review carefully. Signing is local; password and phrase are never sent to the node.',
    },
    'send.passwordHint': {
      'zh': '输入支付密码以签名',
      'en': 'Enter payment password to sign',
    },
    'send.confirmSign': {
      'zh': '确认并本地签名',
      'en': 'Confirm & sign locally',
    },
    'send.amountLabel': {'zh': '转账金额', 'en': 'Amount'},
    'send.totalLabel': {'zh': '预计总扣款', 'en': 'Estimated total'},
    'send.gasCap': {
      'zh': '预估 Gas 上限 {amount} SUI，实际以链上执行结果为准',
      'en': 'Estimated gas cap {amount} SUI; final cost depends on execution',
    },
    'send.signing': {      'zh': '正在签名并等待上链',
      'en': 'Signing and waiting for confirmation',
    },
    'send.preview': {'zh': '预览转账', 'en': 'Preview transfer'},
    'send.submitted': {'zh': '交易已提交', 'en': 'Transaction submitted'},
    'send.submittedSub': {
      'zh': 'Sui 网络已返回交易 Digest',
      'en': 'The Sui network returned a transaction digest',
    },
    'send.done': {'zh': '完成', 'en': 'Done'},
    'send.available': {'zh': '可用', 'en': 'Available'},
    'send.paste': {'zh': '从剪贴板粘贴', 'en': 'Paste from clipboard'},
    'send.gasNote': {
      'zh': 'Gas 费用以 SUI 结算，将自动从 SUI 余额扣除',
      'en': 'Gas is paid in SUI and deducted from your SUI balance',
    },
    'send.gasEstimate': {'zh': '预估 Gas', 'en': 'Estimated gas'},
    'send.gasNoteLabel': {'zh': 'Gas 说明', 'en': 'Gas note'},
    'send.gasPaidBySui': {'zh': '由 SUI 余额支付', 'en': 'Paid from your SUI balance'},
    'send.totalDebit': {'zh': '总扣款', 'en': 'Total debit'},
    'send.approxValue': {'zh': '≈ 价值', 'en': '≈ Value'},
    'send.unitCoin': {'zh': '按币数量', 'en': 'By token amount'},
    'send.unitFiat': {'zh': '按法币', 'en': 'By fiat value'},
    'send.noPriceFiatInput': {
      'zh': '该代币暂无价格，无法按法币输入',
      'en': 'This token has no price yet — enter the amount in tokens',
    },
    'send.noPriceFiatFill': {
      'zh': '暂无价格，无法按法币填写',
      'en': 'No price available — cannot fill in a fiat amount',
    },
    'send.noPriceSwitchHint': {
      'zh': '该代币暂无价格，请切换为按数量输入',
      'en': 'This token has no price yet — switch to entering the amount in tokens',
    },
    'send.insufficientGas': {
      'zh': '余额不足以支付网络费',
      'en': 'Balance is too low to cover the network fee',
    },
    'send.insufficientReserve': {
      'zh': '余额不足：需预留 {gas} SUI 支付网络费',
      'en': 'Insufficient balance: reserve {gas} SUI for the network fee',
    },
    'send.addressHint': {
      'zh': '0x + 64 位 Sui 地址',
      'en': '0x + 64-char Sui address',
    },

    'receive.subtitle': {'zh': '扫描二维码或复制地址', 'en': 'Scan QR or copy address'},
    'receive.onlySui': {
      'zh': '仅向此地址发送 Sui 网络资产',
      'en': 'Only send Sui network assets to this address',
    },
    'receive.yourAddress': {'zh': '你的 Sui 地址', 'en': 'Your Sui address'},
    'receive.copied': {'zh': '地址已复制', 'en': 'Address copied'},
    'receive.localQr': {
      'zh': '二维码在本地生成，不经过任何服务器',
      'en': 'QR code is generated locally, no server involved',
    },

    'asset.precision': {'zh': '精度', 'en': 'Decimals'},
    'asset.priceChart': {'zh': '7 日价格走势', 'en': '7-day price trend'},
    'asset.recent': {'zh': '地址最近交易', 'en': 'Recent activity'},
    'asset.noTx': {
      'zh': '该地址还没有已索引的链上活动。',
      'en': 'No indexed on-chain activity for this address yet.',
    },
    'asset.loadFailed': {'zh': '加载失败', 'en': 'Failed to load'},
    'asset.copyCoinType': {'zh': '复制 Coin Type', 'en': 'Copy Coin Type'},
    'asset.coinTypeCopied': {'zh': 'Coin Type 已复制', 'en': 'Coin Type copied'},
    'asset.holding': {'zh': '持仓', 'en': 'Holding'},
    'asset.swap': {'zh': '兑换', 'en': 'Swap'},
    'asset.profileLoading': {
      'zh': '正在读链上资料：简介 · 供应 · 池子',
      'en': 'Reading on-chain data: about · supply · pools',
    },
    'asset.profileRefreshing': {
      'zh': '正在刷新链上资料（先显示的是上次缓存）',
      'en': 'Refreshing on-chain data (showing the last cached copy)',
    },
    'market.totalLiquidity': {'zh': '合计流动性', 'en': 'Total liquidity'},
    'market.pools': {'zh': '池子', 'en': 'Pools'},
    'market.poolsCount': {'zh': 'Cetus 上 {n} 个 SUI 交易对', 'en': '{n} SUI pairs on Cetus'},
    'about.poolCopied': {'zh': '池子地址已复制', 'en': 'Pool address copied'},
    'market.drained': {'zh': '已干涸', 'en': 'Drained'},
    'market.drainedCount': {'zh': '{n} 个（不计入合计）', 'en': '{n} (excluded)'},
    'market.primaryFee': {'zh': '主池费率', 'en': 'Primary pool fee'},
    'market.primaryPool': {'zh': '主池', 'en': 'Primary pool'},
    'market.primaryTag': {'zh': '主池', 'en': 'Primary'},
    'market.poolEmpty': {'zh': '已干涸', 'en': 'Drained'},
    'market.expandPools': {'zh': '展开 {n} 个池子', 'en': 'Show {n} pools'},
    'market.collapsePools': {'zh': '收起池子明细', 'en': 'Hide pool list'},
    'market.poolNote': {
      'zh': '只统计 Cetus 的 SUI 交易对；其他 DEX、以及以 USDC 等计价的池子不计入合计。',
      'en': 'Counts Cetus SUI pairs only; other DEXes and non-SUI-quoted pools are excluded.',
    },
    'asset.info': {'zh': '资产信息', 'en': 'Asset info'},
    'asset.holdingValue': {'zh': '持仓价值', 'en': 'Holding value'},
    'asset.change24hAmount': {'zh': '24h 变化额', 'en': '24h change'},
    'asset.recentTx': {'zh': '最近交易', 'en': 'Recent transactions'},
    'asset.recentTxHint': {
      'zh': '与 {symbol} 相关',
      'en': 'Involving {symbol}',
    },
    'asset.noRelatedTx': {
      'zh': '还没有与 {symbol} 相关的交易',
      'en': 'No transactions involving {symbol} yet',
    },

    'node.addTitle': {'zh': '添加 GraphQL 节点', 'en': 'Add GraphQL node'},
    'node.auto': {'zh': '自动选择最快节点', 'en': 'Auto-select fastest node'},
    'node.autoSub': {
      'zh': '测速后切换；请求失败时回退官方节点',
      'en': 'Switch after testing; fall back to official node on failure',
    },
    'node.endpoints': {
      'zh': '{network} · {count} 个端点',
      'en': '{network} · {count} endpoints',
    },
    'node.testAll': {'zh': '全部测速', 'en': 'Test all'},
    'node.testing': {'zh': '测速中', 'en': 'Testing…'},
    'node.timeout': {'zh': '超时', 'en': 'Timeout'},
    'node.save': {'zh': '测速并保存', 'en': 'Test & save'},
    'node.privacy': {
      'zh': '仅发送公开链上查询与已确认的交易。私钥、助记词和支付密码永远不会包含在节点请求中。',
      'en':
          'Only public on-chain queries and confirmed transactions are sent. Private keys, phrases and payment passwords are never included in node requests.',
    },
    'node.graphqlHint': {'zh': 'https://…/graphql', 'en': 'https://…/graphql'},

    // ---- node screen ----
    'node.allUnreachable': {
      'zh': '所有节点都连接不上，请检查网络或稍后重试',
      'en': 'No node could be reached — check your connection and retry',
    },
    'node.autoPicked': {
      'zh': '已自动选择最快的节点：{name} · {ms} ms',
      'en': 'Picked the fastest node automatically: {name} · {ms} ms',
    },
    'node.testDone': {
      'zh': '测速完成，最快：{name} · {ms} ms',
      'en': 'Test complete — fastest: {name} · {ms} ms',
    },
    'node.alreadyInUse': {'zh': '当前已在用「{name}」', 'en': 'Already using “{name}”'},
    'node.switched': {
      'zh': '已切换到「{name}」，后续请求走该节点',
      'en': 'Switched to “{name}” — requests now use this node',
    },
    'node.autoEnabled': {'zh': '已开启自动选择，正在测速…', 'en': 'Auto-select enabled, testing…'},
    'node.autoDisabled': {
      'zh': '已关闭自动选择，可手动切换节点',
      'en': 'Auto-select disabled — switch nodes manually',
    },
    'node.added': {
      'zh': '节点已添加，可点「全部测速」验证延迟',
      'en': 'Node added — run “Test all” to check its latency',
    },
    'node.deleteTitle': {'zh': '删除节点', 'en': 'Delete node'},
    'node.deleteConfirm': {
      'zh': '确定删除「{name}」吗？删除后不会再向该地址发起请求。',
      'en': 'Delete “{name}”? Requests will no longer be sent to this address.',
    },
    'node.deleted': {'zh': '已删除节点「{name}」', 'en': 'Deleted node “{name}”'},
    'node.deleteFailed': {
      'zh': '删除失败：{reason}',
      'en': 'Failed to delete: {reason}',
    },
    'node.notTested': {'zh': '未测速', 'en': 'Not tested'},
    'node.tierOfficial': {'zh': '官方直连', 'en': 'Official direct'},
    'node.tierPublic': {'zh': '公共网关', 'en': 'Public gateway'},
    'node.tierCustom': {'zh': '自定义节点', 'en': 'Custom node'},
    'node.inUse': {'zh': '当前使用', 'en': 'In use'},
    'node.needsKey': {'zh': '需 Key', 'en': 'Key required'},
    'node.getApiKey': {'zh': '获取 API Key', 'en': 'Get API key'},
    'node.listLoadFailed': {
      'zh': '节点列表加载失败',
      'en': 'Failed to load the node list',
    },
    'node.currentNetwork': {'zh': '当前网络：{network}', 'en': 'Network: {network}'},
    'node.sectionTitle': {'zh': '节点', 'en': 'Nodes'},
    'node.countSummary': {
      'zh': '{count} 个可用 · {builtIn} 内置',
      'en': '{count} available · {builtIn} built-in',
    },
    'node.latencyHint': {
      'zh': '延迟 <200ms 优 · <600ms 一般 · 更高较慢，仅代表当前网络下的握手速度。',
      'en': 'Latency: under 200ms is good, under 600ms is fair. Handshake speed on the current network only.',
    },
    'node.cannotOpenLink': {
      'zh': '无法打开链接，请手动访问',
      'en': 'Could not open the link — visit it manually',
    },
    'node.errNameRequired': {'zh': '请填写节点名称', 'en': 'Enter a node name'},
    'node.errUrlRequired': {'zh': '请填写 GraphQL 地址', 'en': 'Enter a GraphQL URL'},
    'node.errUrlIncomplete': {
      'zh': '地址不完整，例如 https://example.com/graphql',
      'en': 'Incomplete URL — e.g. https://example.com/graphql',
    },
    'node.errHttpsOnly': {
      'zh': '只支持 HTTPS 地址（http 明文会被系统拦截）',
      'en': 'HTTPS only — plain http is blocked by the system',
    },
    'node.errUrlSpace': {'zh': '地址里不能有空格', 'en': 'The URL cannot contain spaces'},
    'node.errTimeout': {
      'zh': '连接超时：该地址 3.5 秒内没有响应，请确认可访问后再试',
      'en': 'Connection timed out — the address did not respond within 3.5s',
    },
    'node.httpsOnlyHint': {
      'zh': '只接受 HTTPS 的 Sui GraphQL 端点；保存前会先测速一次。',
      'en': 'Only HTTPS Sui GraphQL endpoints. The node is tested once before saving.',
    },
    'node.savingTest': {'zh': '测速中…', 'en': 'Testing…'},

    'activity.all': {'zh': '全部', 'en': 'All'},
    'activity.outgoing': {'zh': '我发起', 'en': 'Sent'},
    'activity.incoming': {'zh': '其他', 'en': 'Received'},
    'activity.autoSync': {'zh': '自动同步', 'en': 'Auto-sync'},
    'activity.loading': {
      'zh': '正在读取你的链上流水',
      'en': 'Reading your on-chain activity',
    },
    'activity.loadFailed': {'zh': '交易加载失败', 'en': 'Failed to load activity'},
    'activity.loadMoreFailed': {'zh': '加载更多交易失败', 'en': 'Failed to load more transactions'},
    'activity.noTx': {'zh': '暂无交易', 'en': 'No transactions yet'},
    'activity.noFiltered': {
      'zh': '该分类暂无记录',
      'en': 'No records in this category',
    },
    'activity.hint': {
      'zh': '新的链上活动会自动出现在这里。你也可以下拉刷新。',
      'en': 'New on-chain activity appears here automatically. Pull to refresh.',
    },

    'explorer.nativeSub': {
      'zh': '原生渲染 · 官方 GraphQL · 非 WebView',
      'en': 'Native render · official GraphQL · no WebView',
    },
    'explorer.connecting': {
      'zh': '正在连接 Sui 网络',
      'en': 'Connecting to Sui network',
    },
    'explorer.offline': {'zh': '浏览器暂时离线', 'en': 'Explorer is offline'},
    'explorer.loadMoreFailed': {'zh': '加载更多失败', 'en': 'Failed to load more'},
    'explorer.reconnect': {'zh': '重新连接', 'en': 'Reconnect'},
    'explorer.txCount': {'zh': '{n} 笔交易', 'en': '{n} transactions'},
    'explorer.currentEpoch': {'zh': '当前 Epoch', 'en': 'Current epoch'},
    'explorer.networkTotalTx': {
      'zh': '网络总交易',
      'en': 'Network total txs',
    },
    'explorer.dataStatus': {'zh': '数据状态', 'en': 'Data status'},
    'explorer.justNow': {'zh': '刚刚更新', 'en': 'Just updated'},
    'explorer.live': {'zh': 'LIVE', 'en': 'LIVE'},
    'explorer.connecting2': {'zh': '连接中', 'en': 'Connecting'},
    'explorer.supportedInput': {
      'zh': '支持 Sui 地址、对象 ID、交易 Digest 或 Checkpoint 序号',
      'en': 'Supports Sui address, object ID, transaction digest or checkpoint number',
    },

    // ---- v2: navigation ----
    'nav.dapps': {'zh': '应用', 'en': 'DApps'},
    'nav.multisig': {'zh': '多签', 'en': 'Multisig'},

    // ---- v2: secure keyboard ----
    'kb.enterWithSecure': {'zh': '使用下方安全键盘输入', 'en': 'Type with the secure keyboard below'},
    'kb.enterPassword': {'zh': '输入支付密码', 'en': 'Enter payment password'},
    'kb.secureNote': {
      'zh': '应用内安全键盘 · 不经过系统输入法 · 键位已打乱',
      'en': 'In-app secure keyboard · bypasses system IME · shuffled keys',
    },
    'kb.title': {'zh': '输入支付密码', 'en': 'Enter payment password'},
    'kb.subtitle': {
      'zh': '为防第三方键盘窃取，密码仅可通过安全键盘输入',
      'en': 'To prevent third-party keyboard logging, use the secure keyboard only',
    },

    // ---- v2: biometric ----
    'bio.title': {'zh': '生物识别解锁', 'en': 'Biometric unlock'},
    'bio.subtitle': {
      'zh': '指纹 / 面容验证后快速解锁钱包',
      'en': 'Unlock quickly with fingerprint or face',
    },
    'bio.enable': {'zh': '开启指纹 / 面容解锁', 'en': 'Enable fingerprint / face unlock'},
    'bio.reason': {'zh': '验证身份以解锁 Mizu', 'en': 'Verify your identity to unlock Mizu'},
    'bio.unavailable': {
      'zh': '此设备未设置生物识别，请先在系统设置中录入',
      'en': 'No biometrics enrolled. Set one up in system settings first',
    },
    'bio.tap': {'zh': '使用指纹 / 面容解锁', 'en': 'Unlock with biometrics'},
    'bio.cancelled': {
      'zh': '已取消生物识别验证，指纹解锁未开启',
      'en': 'Biometric verification cancelled — unlock not enabled',
    },
    'bio.enableFailed': {
      'zh': '指纹解锁开启失败，请重试',
      'en': 'Could not enable biometric unlock. Please try again.',
    },
    'bio.enabling': {
      'zh': '正在写入安全芯片…请验证指纹',
      'en': 'Writing to the secure element… verify your fingerprint',
    },
    'bio.needPassword': {
      'zh': '开启前需先验证一次支付密码',
      'en': 'Verify your payment password once to enable',
    },

    // ---- v2: wallet management ----
    'wallets.title': {'zh': '钱包管理', 'en': 'Wallets'},
    'wallets.rename': {'zh': '重命名', 'en': 'Rename'},
    'wallets.renameHint': {'zh': '新的钱包名称', 'en': 'New wallet name'},
    'wallets.deleteSwipe': {'zh': '左滑可删除', 'en': 'Swipe left to remove'},
    'wallets.deleteTitle': {'zh': '删除钱包（1/3）', 'en': 'Remove wallet (1/3)'},
    'wallets.deleteBody1': {
      'zh': '该操作会从本机删除「{name}」的加密数据。链上资产不受影响，但没有助记词备份将永远无法找回。',
      'en': 'This removes the encrypted data of "{name}" from this device. On-chain assets stay, but without a phrase backup they are lost forever.',
    },
    'wallets.deleteBody2': {
      'zh': '请确认：你已经用纸笔离线备份了该钱包的全部助记词。',
      'en': 'Please confirm you have written down the full recovery phrase offline.',
    },
    'wallets.deleteTitle2': {'zh': '二次确认（2/3）', 'en': 'Second confirmation (2/3)'},
    'wallets.deleteTitle3': {'zh': '最后确认（3/3）', 'en': 'Final confirmation (3/3)'},
    'wallets.deleteBody3': {
      'zh': '输入 DELETE 并点击按钮，钱包将立即从本机移除。此操作不可撤销。',
      'en': 'Type DELETE and tap the button. The wallet is removed immediately and cannot be undone.',
    },
    'wallets.deleted': {'zh': '钱包已删除', 'en': 'Wallet removed'},
    'wallets.backedUp': {'zh': '我已备份助记词', 'en': 'I have backed up my phrase'},
    'wallets.continueDelete': {'zh': '继续删除', 'en': 'Continue'},
    'wallets.understand': {'zh': '我明白风险，继续', 'en': 'I understand, continue'},
    'wallets.currentTag': {'zh': '当前', 'en': 'Current'},
    'wallets.multisigTag': {'zh': '多签', 'en': 'Multisig'},

    // ---- v2: tokens / prices / risk ----
    'token.risk': {'zh': '风险代币', 'en': 'Risky token'},
    'token.riskImpersonate': {
      'zh': '该代币冒用主流币符号，大概率为骗局，已自动隐藏',
      'en': 'This token impersonates a major symbol. Likely a scam — auto-hidden',
    },
    'token.riskUnknown': {
      'zh': '该代币未经验证，合约与发行方未知，请谨慎交互',
      'en': 'Unverified token. Contract and issuer unknown — interact with caution',
    },
    'token.hidden': {'zh': '已隐藏代币', 'en': 'Hidden tokens'},
    'token.hiddenEmpty': {'zh': '没有隐藏的代币', 'en': 'No hidden tokens'},
    'token.show': {'zh': '显示', 'en': 'Show'},
    'token.hide': {'zh': '隐藏', 'en': 'Hide'},
    'token.viewHidden': {'zh': '查看已隐藏代币', 'en': 'View hidden tokens'},
    'token.addCustom': {'zh': '添加自定义代币', 'en': 'Add custom token'},
    'token.customHint': {
      'zh': '完整 Coin Type，如 0x…::usdc::USDC',
      'en': 'Full coin type, e.g. 0x…::usdc::USDC',
    },
    'token.add': {'zh': '添加代币', 'en': 'Add token'},
    'token.added': {'zh': '代币已添加', 'en': 'Token added'},
    'token.alreadyExists': {'zh': '该代币已存在', 'en': 'This token is already added'},
    'token.metadataFailed': {
      'zh': '无法读取该 Coin Type 的链上元数据',
      'en': 'Could not read on-chain metadata for this coin type',
    },
    'token.invalidType': {'zh': 'Coin Type 格式不正确', 'en': 'Invalid coin type format'},
    'token.noBalance': {'zh': '该地址暂无此代币余额', 'en': 'No balance of this token on this address'},
    'token.customRemoved': {'zh': '已移除自定义代币', 'en': 'Custom token removed'},
    'token.autoHide': {'zh': '自动隐藏高危代币', 'en': 'Auto-hide high-risk tokens'},
    'token.autoHideSub': {
      'zh': '冒名主流币的代币默认不显示在资产列表',
      'en': 'Tokens impersonating major symbols are hidden by default',
    },
    'token.priceChart': {'zh': '价格走势', 'en': 'Price chart'},
    'token.noChart': {
      'zh': '该代币暂无公开行情数据',
      'en': 'No public market data for this token',
    },
    'token.change24h': {'zh': '24h 涨跌', 'en': '24h change'},
    'token.priceUsd': {'zh': '美元价格', 'en': 'USD price'},
    'token.hideThis': {'zh': '隐藏此代币', 'en': 'Hide this token'},
    'token.actions': {'zh': '代币操作', 'en': 'Token actions'},
    'token.hideHint': {
      'zh': '隐藏后不再计入总资产，也不出现在资产列表中',
      'en': 'Hidden tokens are excluded from your total and asset list',
    },
    'token.hiddenToast': {'zh': '已隐藏 {symbol}', 'en': '{symbol} hidden'},
    'token.shownToast': {'zh': '已显示 {symbol}', 'en': '{symbol} shown'},
    'common.undo': {'zh': '撤销', 'en': 'Undo'},
    'token.updating': {'zh': '正在更新…', 'en': 'Updating…'},
    'token.cachedAt': {'zh': '缓存于 {t}', 'en': 'Cached at {t}'},
    'token.info': {'zh': '代币信息', 'en': 'Token info'},
    'token.relatedTx': {'zh': '相关交易', 'en': 'Related transactions'},
    'token.relatedTxHint': {
      'zh': '该地址与 {symbol} 相关',
      'en': 'Transactions involving {symbol} on this address',
    },
    'token.heldByAddress': {'zh': '该地址持有', 'en': 'Held by this address'},
    'token.noRelatedTx': {'zh': '暂无相关交易', 'en': 'No related transactions'},
    'token.txLoadFailed': {'zh': '交易数据加载失败', 'en': 'Failed to load transaction data'},
    'token.customTypeHint': {
      'zh': '填入链上完整 Coin Type（0x…::模块::类型），钱包会自动读取精度与图标。',
      'en': 'Enter the full on-chain Coin Type (0x…::module::type) — the wallet reads its decimals and icon automatically.',
    },

    // ---- token security rating (local heuristic, no on-chain rating API exists) ----
    'token.risk.official': {
      'zh': '官方认证代币',
      'en': 'Officially verified token',
    },
    'token.risk.impersonation': {
      'zh': '冒用主流币符号，地址与官方不一致，高度疑似诈骗',
      'en': 'Impersonates a major symbol with a different address — likely a scam',
    },
    'token.risk.custom': {
      'zh': '手动添加的代币，发行方与合约未经校验',
      'en': 'Manually added token — issuer and contract unverified',
    },
    'token.risk.unverifiedWithInfo': {
      'zh': '未经验证的代币，链上元数据有限',
      'en': 'Unverified token with limited on-chain metadata',
    },
    'token.risk.unverified': {
      'zh': '未经验证的代币，发行方未知',
      'en': 'Unverified token — issuer unknown',
    },
    'token.risk.abnormalDecimals': {
      'zh': '代币精度异常，极可能是蜜罐或貔貅盘',
      'en': 'Abnormal token decimals — likely a honeypot',
    },
    'token.risk.label.low': {'zh': '低风险', 'en': 'Low risk'},
    'token.risk.label.medium': {'zh': '中风险', 'en': 'Medium risk'},
    'token.risk.label.high': {'zh': '高风险', 'en': 'High risk'},
    'token.risk.title': {'zh': '安全评级', 'en': 'Security rating'},
    'token.riskOfficial': {
      'zh': '官方认证代币',
      'en': 'Officially verified token',
    },
    'token.hiddenListHint': {
      'zh': '这里的代币不计入总资产，也不会出现在资产列表里。点「显示」即可恢复。',
      'en': 'Hidden tokens are excluded from your total and asset list. Tap "Show" to restore.',
    },
    'token.risk.explain': {
      'zh': 'Sui 链上暂无第三方安全评级 API，以下评级由钱包本地规则推导：官方认证、符号冒名、手动添加、元数据完整度。',
      'en': 'There is no third-party rating API for Sui yet. This rating is derived locally from official '
          'verification, symbol impersonation, manual additions and metadata completeness.',
    },

    // ---- v2: batch send ----
    'send.batch': {'zh': '批量转账', 'en': 'Batch transfer'},
    'send.batchHint': {
      'zh': '一笔交易转给多个地址，节省 Gas',
      'en': 'One transaction to many addresses — saves gas',
    },
    'send.addRecipient': {'zh': '添加收款人', 'en': 'Add recipient'},
    'send.recipientN': {'zh': '收款人 {n}', 'en': 'Recipient {n}'},
    'send.single': {'zh': '单笔', 'en': 'Single'},
    'send.multi': {'zh': '批量', 'en': 'Batch'},
    'send.newAddress': {'zh': '首次向该地址转账，请再次核对', 'en': 'First transfer to this address — double check'},
    'send.totalAmount': {'zh': '合计金额', 'en': 'Total amount'},
    'send.recipientCount': {'zh': '{n} 个收款人', 'en': '{n} recipients'},
    'send.memo': {'zh': '留言', 'en': 'Memo'},
    'send.duplicateAddress': {'zh': '收款地址重复了，请检查批量列表', 'en': 'Duplicate recipient address, please check the list'},
    'send.multiSuiOnly': {
      'zh': '批量转账仅支持 SUI，其他代币请分笔转账',
      'en': 'Batch transfers only support SUI — send other tokens separately',
    },
    'note.onChain': {'zh': '已上链', 'en': 'On-chain'},
    'note.localOnly': {'zh': '本地备注', 'en': 'Local note'},
    'detail.editMemo': {'zh': '编辑备注', 'en': 'Edit note'},
    'detail.deleteMemo': {'zh': '删除备注', 'en': 'Delete note'},
    'detail.deleteMemoSub': {
      'zh': '仅删除本地备注，链上留言不受影响。',
      'en': 'Only the local note is removed — on-chain memos stay.',
    },
    'send.memoHint': {'zh': '转账留言（可选）', 'en': 'Transfer memo (optional)'},
    'send.memoDesc': {
      'zh': '留言随交易写入链上（NoteSent 事件）。首次使用会先发布留言模块，额外消耗约 0.01–0.02 SUI',
      'en': 'Memo is written on-chain with the tx (NoteSent event). First use publishes the memo module — roughly 0.01–0.02 SUI extra',
    },
    'send.memoNotOnChain': {
      'zh': '留言没有上链，已保存为本机备注。原因：{reason}',
      'en': 'The memo did not reach the chain and is saved locally only. Reason: {reason}',
    },

    'swap.title': {'zh': '兑换', 'en': 'Swap'},
    'swap.subtitle': {'zh': '聚合全网流动性 · 自动最优报价', 'en': 'Aggregated liquidity · best-price routing'},
    'swap.youPay': {'zh': '支付', 'en': 'You pay'},
    'swap.youReceive': {'zh': '预计获得', 'en': 'You receive'},
    'swap.rate': {'zh': '汇率', 'en': 'Rate'},
    'swap.best': {'zh': '最优报价', 'en': 'Best price'},
    'swap.slippage': {'zh': '滑点容忍', 'en': 'Slippage tolerance'},
    'swap.gas': {'zh': '预估手续费', 'en': 'Est. network fee'},
    'swap.confirm': {'zh': '确认兑换', 'en': 'Confirm swap'},
    'swap.onchainConfirm': {'zh': '链上直接成交', 'en': 'Swap on-chain'},
    'swap.selectToken': {'zh': '选择代币', 'en': 'Select token'},
    'swap.insufficient': {'zh': '余额不足', 'en': 'Insufficient balance'},
    'swap.invalidAmount': {
      'zh': '金额无效，请勿超过该代币的小数精度',
      'en': 'Invalid amount — exceeds this token\'s decimal precision',
    },
    'swap.noPrice': {'zh': '暂无该币种报价', 'en': 'No price available'},
    'swap.routeVia': {'zh': '经 7K 聚合器执行最优路由', 'en': 'Best route via 7K aggregator'},
    'swap.routeNote': {
      'zh': '兑换由认证聚合器 7K 执行，自动选择最实惠路径，钱包只负责签名授权',
      'en': 'Swap executes via verified aggregator 7K for best routing; the wallet only signs',
    },
    'swap.history': {'zh': '交易记录', 'en': 'History'},
    'swap.recent': {'zh': '最近交易', 'en': 'Recent activity'},
    'swap.priceFailed': {'zh': '行情暂不可用，点击重试', 'en': 'Quotes unavailable, tap to retry'},
    'swap.enterAmount': {'zh': '输入数量', 'en': 'Enter amount'},

    // ---- swap screen ----
    'swap.venueQuoteUnavailable': {
      'zh': '聚合器报价不可用',
      'en': 'Aggregator quotes unavailable',
    },
    'swap.needAmount': {'zh': '输入数量后即可查看报价', 'en': 'Enter an amount to see quotes'},
    'swap.amountFormatInvalid': {
      'zh': '数量格式不正确，请重新输入',
      'en': 'Invalid amount format — check the value',
    },
    'swap.fetchingBestQuote': {'zh': '正在获取最优报价…', 'en': 'Fetching the best quote…'},
    'swap.maxSwappable': {
      'zh': '余额不足，最多可兑换 {amount} {symbol}',
      'en': 'Insufficient balance — up to {amount} {symbol}',
    },
    'swap.quoteFailedRetry': {
      'zh': '报价获取失败，请检查网络后重试',
      'en': 'Could not fetch quotes — check your connection and retry',
    },
    'swap.priceUnavailableRetry': {
      'zh': '行情暂不可用，请稍后重试',
      'en': 'Prices unavailable — try again later',
    },
    'swap.noRouteForAmount': {
      'zh': '当前数量暂无可用路由，请调整数量',
      'en': 'No route available for this amount — adjust the amount',
    },
    'swap.venueOffline': {
      'zh': '{venue} 当前网络不可用，请换一个提供方',
      'en': '{venue} is unreachable — pick another provider',
    },
    'swap.noOnchainRoute': {
      'zh': '链上暂无可用流动性池，请调整数量或换一组币',
      'en': 'No on-chain pool for this pair — adjust the amount or pick another pair',
    },
    'swap.noOnchainQuote': {
      'zh': '暂时拿不到链上报价，请稍后重试',
      'en': 'No on-chain quote right now — try again shortly',
    },
    'swap.signInAppHint': {
      'zh': '下一步输入密码签名，交易在链上直接成交，不会跳到网页',
      'en': 'Next: enter your password to sign — the trade settles on-chain, no redirect',
    },
    'swap.confirmTitle': {'zh': '确认兑换', 'en': 'Confirm swap'},
    'swap.confirmHint': {
      'zh': '核对以下信息后再继续，成交在提供方页面完成',
      'en': 'Review the details — the trade settles on the provider page',
    },
    'swap.payAmount': {'zh': '付出', 'en': 'You pay'},
    'swap.receiveAmount': {'zh': '得到', 'en': 'You receive'},
    'swap.minReceive': {'zh': '最少得到', 'en': 'Minimum received'},
    'swap.routeLabel': {'zh': '路由', 'en': 'Route'},
    'swap.providerLabel': {'zh': '提供方', 'en': 'Provider'},
    'swap.disclaimer': {
      'zh': '兑换由第三方聚合器在链上执行，Mizu 只提供签名授权；价格以提供方页面最终报价为准。',
      'en': 'The swap settles on-chain through a third-party aggregator; Mizu only signs. Final price is set by the provider page.',
    },
    'swap.disclaimerCheck': {
      'zh': '兑换由第三方聚合器在链上执行，Mizu 只提供签名授权；成交前请在该页面核对价格。',
      'en': 'The swap settles on-chain through a third-party aggregator; Mizu only signs. Check the price before you trade.',
    },
    'swap.confirmContinue': {'zh': '确认并继续', 'en': 'Confirm & continue'},
    'swap.selectProvider': {'zh': '选择提供方', 'en': 'Select a provider'},
    'swap.providerSortHint': {
      'zh': '按真实报价排序 · 灰色的是这次没拿到报价的线路',
      'en': 'Sorted by live quote · greyed routes had no quote',
    },
    'swap.bestTag': {'zh': '最优', 'en': 'Best'},
    'swap.noQuoteThisTime': {'zh': '这次没有拿到报价', 'en': 'No quote this time'},
    'swap.impactFeeEta': {
      'zh': '价格影响 {impact} · 网络费 {fee} · {eta}',
      'en': 'Price impact {impact} · fee {fee} · {eta}',
    },
    'swap.unavailable': {'zh': '不可用', 'en': 'Unavailable'},
    'swap.sellSide': {'zh': '卖出', 'en': 'Sell'},
    'swap.buySide': {'zh': '买入', 'en': 'Buy'},
    'swap.availableBalance': {'zh': '可用余额', 'en': 'Available balance'},
    'swap.estimatedFromBest': {
      'zh': '按当前最优报价估算',
      'en': 'Estimated from the best quote',
    },
    'swap.noBalanceToSwap': {'zh': '当前没有可兑换的余额', 'en': 'No balance available to swap'},
    'swap.gasShortfallHint': {
      'zh': '余额不足以支付 gas，还差 {missing}。请至少保留 {need} 用于支付链上手续费。',
      'en': 'Balance is not enough for gas, {missing} short. Keep at least {need} for the on-chain fee.',
    },
    'swap.gasBudgetFromChain': {
      'zh': 'Gas 预算按链上同类型交易估算（约 {amount}，基于 {samples} 笔真实交易）',
      'en': 'Gas budget estimated from on-chain transactions of the same type (about {amount}, from {samples} real transactions)',
    },
    'swap.gasBudgetFromSimulation': {
      'zh': 'Gas 预算约 {amount}（按本次链上模拟的实际消耗）',
      'en': 'Gas budget about {amount} (from this transaction\'s on-chain simulation)',
    },
    'swap.gasBudgetFallback': {
      'zh': 'Gas 预算约 {amount}（链上统计暂不可用，按实测安全值）',
      'en': 'Gas budget about {amount} (on-chain stats unavailable, using a measured safe value)',
    },
    'swap.fetchingQuote': {'zh': '正在获取报价…', 'en': 'Fetching quote…'},
    'swap.expectedReceive': {'zh': '预计到账', 'en': 'Estimated receive'},
    'swap.bestPrice': {'zh': '最优价', 'en': 'Best price'},
    'swap.enterAmountToSee': {
      'zh': '输入数量后显示可到账金额',
      'en': 'Enter an amount to see what you receive',
    },
    'swap.quoteStatus': {'zh': '报价状态', 'en': 'Quote status'},
    'swap.quoteFailed': {'zh': '获取失败', 'en': 'Failed'},
    'swap.priceImpact': {'zh': '价格影响', 'en': 'Price impact'},
    'swap.tradePath': {'zh': '交易路径', 'en': 'Trade path'},
    'swap.tradePreset': {'zh': '交易预设', 'en': 'Trade preset'},
    'swap.presetAuto': {'zh': '自动', 'en': 'Auto'},
    'swap.presetManual': {'zh': '手动', 'en': 'Manual'},
    'swap.slippageAutoSuffix': {'zh': ' · 自动', 'en': ' · Auto'},
    'swap.followQuote': {
      'zh': '跟随报价 {value}',
      'en': 'Follows quote {value}',
    },
    'swap.dynamicSlippage': {'zh': '动态 {value}', 'en': 'Dynamic {value}'},
    'swap.maxSlippage': {'zh': '最高 {value}', 'en': 'Max {value}'},
    'swap.fixedSlippage': {'zh': '固定 {value}', 'en': 'Fixed {value}'},
    'swap.priorityFee': {'zh': '优先费', 'en': 'Priority fee'},
    'swap.estimatedFee': {
      'zh': '预估网络费 ≈ {amount} SUI',
      'en': 'Est. network fee ≈ {amount} SUI',
    },
    'swap.priorityMarket': {'zh': '市场 0.001', 'en': 'Market 0.001'},
    'swap.priorityFast': {'zh': '快速 0.005', 'en': 'Fast 0.005'},
    'swap.priorityTurbo': {'zh': '极速 0.01', 'en': 'Turbo 0.01'},
    'swap.priorityCustom': {'zh': '自定义', 'en': 'Custom'},
    'swap.customBudget': {'zh': '自定义预算', 'en': 'Custom budget'},
    'swap.enterNumber': {'zh': '请输入数字', 'en': 'Enter a number'},
    'swap.slippageRange': {
      'zh': '滑点需在 0.01% – 50% 之间',
      'en': 'Slippage must be between 0.01% and 50%',
    },
    'swap.priorityRange': {
      'zh': '优先费需在 0 – 1 SUI 之间',
      'en': 'Priority fee must be between 0 and 1 SUI',
    },
    'swap.eta': {'zh': '约 3 秒到账', 'en': 'Settles in ~3s'},

    // ---- v2: multisig ----
    'ms.title': {'zh': '多签账户', 'en': 'Multisig accounts'},
    'ms.subtitle': {
      'zh': 'k-of-n 共同签名，单人无法动账',
      'en': 'k-of-n co-signing — no single point of control',
    },
    'ms.create': {'zh': '创建多签账户', 'en': 'Create multisig account'},
    'ms.empty': {'zh': '还没有多签账户', 'en': 'No multisig accounts yet'},
    'ms.emptyHint': {
      'zh': '把 2 个以上本机钱包组成多签，达到阈值才能签名转账',
      'en': 'Combine 2+ local wallets; transfers need enough member signatures',
    },
    'ms.name': {'zh': '多签名称', 'en': 'Multisig name'},
    'ms.members': {'zh': '成员钱包', 'en': 'Member wallets'},
    'ms.threshold': {'zh': '签名阈值', 'en': 'Signature threshold'},
    'ms.thresholdOf': {'zh': '{k}/{n} 签名生效', 'en': '{k} of {n} signatures required'},
    'ms.thresholdWeight': {'zh': '权重 {k}/{w} 生效', 'en': 'Weight {k} of {w} required'},
    'ms.weight': {'zh': '权重 ×{w}', 'en': 'Weight ×{w}'},
    'ms.weightTitle': {'zh': '{name} 的权重', 'en': 'Weight of {name}'},
    'ms.weightNotEnough': {'zh': '本机可用成员权重不足：需要 {k}，本机可用 {a}，请在成员设备上补签', 'en': 'Not enough weight on this device: need {k}, available {a}'},
    'ms.balance': {'zh': '余额 {b}', 'en': 'Balance {b}'},
    'ms.balanceFailed': {
      'zh': '余额加载失败，点此重试',
      'en': 'Failed to load balance — tap to retry',
    },
    'ms.history': {'zh': '多签交易记录', 'en': 'Multisig history'},
    'ms.noHistory': {'zh': '该多签地址还没有链上交易', 'en': 'No on-chain transactions yet'},
    'ms.selectMembers': {
      'zh': '选择 2-10 个本机钱包作为成员',
      'en': 'Select 2-10 local wallets as members',
    },
    'ms.verifyMembers': {
      'zh': '创建需要验证每个成员钱包的密码（仅本地派生公钥）',
      'en': 'Creating requires each member password (public keys derived locally)',
    },
    'ms.send': {'zh': '多签转账', 'en': 'Multisig transfer'},
    'ms.sendHint': {
      'zh': '达到阈值的成员逐个输入密码完成共同签名',
      'en': 'Members enter passwords one by one until the threshold is met',
    },
    'ms.signProgress': {'zh': '已收集 {k}/{n} 个签名', 'en': '{k} of {n} signatures collected'},
    'ms.signWith': {'zh': '用 {name} 签名', 'en': 'Sign with {name}'},
    'ms.confirmTitle': {'zh': '确认多签转账', 'en': 'Confirm multisig transfer'},
    'ms.confirmRecipient': {'zh': '收款地址', 'en': 'Recipient'},
    'ms.confirmSigners': {'zh': '已签名成员', 'en': 'Signers collected'},
    'ms.confirmSend': {'zh': '确认发送', 'en': 'Send'},
    'ms.notMember': {'zh': '不是成员', 'en': 'Not a member'},
    'ms.detail': {'zh': '多签详情', 'en': 'Multisig details'},
    'ms.remove': {'zh': '移除多签账户', 'en': 'Remove multisig account'},
    'ms.removeHint': {
      'zh': '仅移除本地记录，多签地址与链上资产不受影响',
      'en': 'Only the local record is removed; the address and funds stay on-chain',
    },
    'ms.feature': {
      'zh': 'Sui 原生多签 · Ed25519 · 阈值签名',
      'en': 'Native Sui multisig · Ed25519 · threshold signatures',
    },

    // ---- multisig screen ----
    'ms.listLoadFailed': {
      'zh': '多签列表加载失败',
      'en': 'Failed to load multisig accounts',
    },
    'ms.summaryLine': {
      'zh': '阈值 {threshold} / 总权重 {weight} · {count} 位成员 · 本机可用 {local} 位',
      'en': 'Threshold {threshold} / total weight {weight} · {count} members · {local} on this device',
    },
    'ms.removed': {'zh': '已移除「{name}」', 'en': 'Removed “{name}”'},
    'ms.removeFailed': {
      'zh': '移除失败：{reason}',
      'en': 'Failed to remove: {reason}',
    },
    'ms.defaultName': {'zh': '团队多签', 'en': 'Team multisig'},
    'ms.errNameRequired': {'zh': '请填写多签名称', 'en': 'Enter a name for the multisig'},
    'ms.errNeedTwoMembers': {
      'zh': '至少选择 2 个成员钱包（当前 {count} 个）',
      'en': 'Select at least 2 member wallets ({count} selected)',
    },
    'ms.errWeightTooLow': {'zh': '总权重至少为 1', 'en': 'Total weight must be at least 1'},
    'ms.errThresholdOverWeight': {
      'zh': '阈值 {threshold} 超过总权重 {weight}',
      'en': 'Threshold {threshold} exceeds total weight {weight}',
    },
    'ms.errThresholdTooLow': {'zh': '阈值至少为 1', 'en': 'Threshold must be at least 1'},
    'ms.weightOutOfRange': {
      'zh': '单个成员权重需在 1–15 之间',
      'en': 'Member weight must be between 1 and 15',
    },
    'ms.memberLimit': {
      'zh': '多签最多 10 个成员',
      'en': 'A multisig supports at most 10 members',
    },
    'ms.allWalletsUsed': {
      'zh': '本机钱包都已加入该多签',
      'en': 'All wallets on this device are already in the multisig',
    },
    'ms.addOwner': {'zh': '添加所有者', 'en': 'Add owner'},
    'ms.addOwnerHint': {
      'zh': '只能从本机钱包中选择：创建时需要逐个验证密码来派生公钥。',
      'en': 'Only wallets on this device can be used — each public key is derived after password verification.',
    },
    'ms.increase': {'zh': '增加', 'en': 'Increase'},
    'ms.decrease': {'zh': '减少', 'en': 'Decrease'},
    'ms.removeOwner': {'zh': '移除所有者', 'en': 'Remove owner'},
    'ms.weightLabel': {'zh': '权重', 'en': 'Weight'},
    'ms.weightPerMember': {'zh': '单人 1–15', 'en': '1–15 each'},
    'ms.ownersTitle': {'zh': '所有者 · {count}', 'en': 'Owners · {count}'},
    'ms.ownersHint': {
      'zh': '成员权重 1–15，阈值不得超过总权重',
      'en': 'Member weight 1–15; the threshold cannot exceed total weight',
    },
    'ms.noOwners': {'zh': '还没有添加所有者', 'en': 'No owners added yet'},
    'ms.needTwoWallets': {'zh': '至少需要 2 个本机钱包', 'en': 'At least 2 wallets on this device'},
    'ms.thresholdAccumulate': {
      'zh': '权重累计 ≥ {threshold} 即可执行 · 总权重 {weight}',
      'en': 'Executes once accumulated weight ≥ {threshold} · total weight {weight}',
    },
    'ms.adjustToTotal': {'zh': '调整为总额', 'en': 'Set to total'},
    'ms.verifyingMembers': {'zh': '正在验证成员…', 'en': 'Verifying members…'},
    'ms.collectedWeight': {
      'zh': '已收集权重 {collected} / {threshold}（{name} 权重 {weight}）',
      'en': 'Weight collected {collected} / {threshold} ({name} weight {weight})',
    },
    'ms.signWeight': {'zh': '签名权重', 'en': 'Signing weight'},
    'ms.txSubmitted': {'zh': '多签交易已提交上链', 'en': 'Multisig transaction submitted'},
    'ms.signProgressTitle': {'zh': '签名进度', 'en': 'Signing progress'},
    'ms.collectingSignatures': {
      'zh': '正在逐个收集成员签名…',
      'en': 'Collecting member signatures…',
    },
    'ms.weightSatisfied': {'zh': '权重已满足，可确认发送', 'en': 'Weight satisfied — ready to send'},
    'ms.weightShort': {
      'zh': '还差 {weight} 点权重',
      'en': '{weight} more weight needed',
    },
    'ms.signed': {'zh': '已签名', 'en': 'Signed'},
    'ms.pendingSign': {'zh': '待签名', 'en': 'Pending'},
    'ms.externalMember': {'zh': '外部成员', 'en': 'External'},
    'ms.memberWeight': {'zh': '权重 {weight}', 'en': 'Weight {weight}'},
    'ms.thresholdWeightSummary': {
      'zh': '阈值 {threshold} / 总权重 {weight}',
      'en': 'Threshold {threshold} / total weight {weight}',
    },
    'ms.copyAddress': {'zh': '复制地址', 'en': 'Copy address'},
    'ms.memberCountHint': {
      'zh': '{count} 位成员 · 累计权重达到 {threshold} 即可执行',
      'en': '{count} members · executes once weight reaches {threshold}',
    },
    'ms.local': {'zh': '本机', 'en': 'Local'},
    'ms.external': {'zh': '外部', 'en': 'External'},
    'ms.collecting': {
      'zh': '收集签名 {signed}/{threshold}',
      'en': 'Collecting {signed}/{threshold}',
    },
    'ms.waitingConfirm': {'zh': '等待确认…', 'en': 'Waiting for confirmation…'},
    'ms.signAndSend': {'zh': '签名并发送', 'en': 'Sign & send'},
    'ms.historyLoadFailed': {
      'zh': '交易记录加载失败',
      'en': 'Failed to load transactions',
    },
    'ms.noTransfersYet': {
      'zh': '这个多签地址还没有发生过转账。',
      'en': 'This multisig address has not made any transfers yet.',
    },

    // ---- v2: dapp browser ----
    'dapp.title': {'zh': '应用', 'en': 'DApps'},
    'dapp.nativeChrome': {'zh': '使用原生 Chrome 打开', 'en': 'Open in native Chrome'},
    'dapp.nativeChromeSub': {'zh': '系统级浏览器内核，最安全；关闭则用应用内钱包模式（可连接钱包签名）', 'en': 'System browser engine, most secure; turn off for in-app wallet mode (connect & sign)'},
    'dapp.walletMode': {'zh': '钱包注入模式（应用内）', 'en': 'Wallet mode (in-app)'},
    'dapp.walletModeSub': {'zh': '应用内打开并注入钱包，可直接连接和签名；关闭则用原生 Chrome', 'en': 'In-app with wallet injection for connect & sign; off = native Chrome'},
    'dapp.noBrowser': {'zh': '未找到浏览器，请安装 Chrome', 'en': 'No browser found — install Chrome'},
    'dapp.subtitle': {'zh': '内置浏览器 · 钱包直连', 'en': 'Built-in browser · wallet connect'},
    'dapp.searchHint': {'zh': '输入网址或搜索 DApp', 'en': 'Enter URL or search DApps'},
    'dapp.verified': {'zh': '认证应用', 'en': 'Verified'},
    'dapp.custom': {'zh': '自定义访问', 'en': 'Custom visit'},
    'dapp.riskTitle': {'zh': '未知网站风险提示', 'en': 'Unverified site warning'},
    'dapp.riskBody': {
      'zh': '「{host}」不在认证列表中。恶意网站可能诱导你签署转账交易。请确认：\n\n1. 网址拼写完全正确\n2. 你信任该站点\n3. 签名前仔细核对每笔交易内容',
      'en': '"{host}" is not in the verified list. Malicious sites may trick you into signing transfers. Please confirm:\n\n1. The URL spelling is exactly right\n2. You trust this site\n3. You review every transaction before signing',
    },
    'dapp.riskAgree': {'zh': '我已知晓风险，仍要访问', 'en': 'I understand the risks, continue'},
    'dapp.connectTitle': {'zh': '连接钱包', 'en': 'Connect wallet'},
    'dapp.connectBody': {
      'zh': '「{host}」请求连接当前钱包，仅会分享你的公开地址',
      'en': '"{host}" wants to connect. Only your public address is shared',
    },
    'dapp.signTitle': {'zh': '签名请求', 'en': 'Signature request'},
    'dapp.signTxBody': {
      'zh': '「{host}」请求签名一笔交易。签名前请确认你信任该操作',
      'en': '"{host}" asks you to sign a transaction. Make sure you trust this action',
    },
    'dapp.signMsgBody': {
      'zh': '「{host}」请求签名一条消息（不会花费 Gas）',
      'en': '"{host}" asks you to sign a message (no gas cost)',
    },
    'dapp.approve': {'zh': '授权', 'en': 'Approve'},
    'dapp.reject': {'zh': '拒绝', 'en': 'Reject'},
    'dapp.loadFailed': {'zh': '页面加载失败', 'en': 'Failed to load page'},
    'dapp.unparsableTx': {
      'zh': '无法解析该交易，已拒绝签名',
      'en': 'Could not parse the transaction — signature refused',
    },
    'dapp.intentTitle': {'zh': '本次签名内容', 'en': 'What you are signing'},
    'dapp.intentCall': {'zh': '合约调用', 'en': 'Call'},
    'dapp.intentRecipient': {'zh': '收款地址', 'en': 'Recipient'},
    'dapp.intentAmount': {'zh': '转账金额', 'en': 'Amount'},
    'dapp.intentUnknown': {'zh': '含未知指令', 'en': 'Unknown ops'},
    'dapp.intentUnknownHint': {
      'zh': '包含无法识别的链上指令，请谨慎确认',
      'en': 'Contains unrecognised on-chain instructions — check carefully',
    },
    'dapp.senderMismatch': {
      'zh': '交易发起地址与当前钱包不一致，已拒绝签名',
      'en': 'Transaction sender does not match this wallet — signature refused',
    },
    'dapp.rejected': {'zh': '用户拒绝了请求', 'en': 'Request rejected by user'},
    'dapp.signing': {'zh': '正在签名并上链…', 'en': 'Signing & submitting…'},
    'dapp.needPassword': {'zh': '输入支付密码完成签名', 'en': 'Enter payment password to sign'},
    'dapp.openExternal': {'zh': '在系统浏览器打开', 'en': 'Open in system browser'},
    'dapp.notConnected': {'zh': '未连接钱包', 'en': 'Wallet not connected'},
    'dapp.onlySui': {
      'zh': '仅支持 Sui 网络 DApp，其他链的交易请求会被拒绝',
      'en': 'Sui-only browser. Requests for other chains are rejected',
    },

    // ---- v2: explorer dashboard ----
    'explorer.dashboard': {'zh': '实时仪表盘', 'en': 'Live dashboard'},
    'explorer.validators': {'zh': '验证者', 'en': 'Validators'},
    'explorer.staked': {'zh': '质押率', 'en': 'Staked'},
    'explorer.tpsTrend': {'zh': 'TPS 趋势（近 30 Checkpoint）', 'en': 'TPS trend (last 30 checkpoints)'},
    'explorer.epochProgress': {'zh': 'Epoch 进度', 'en': 'Epoch progress'},

    // ---- explorer screen ----
    'explorer.loadMoreFailedDetail': {
      'zh': '加载更多失败：{reason}',
      'en': 'Failed to load more: {reason}',
    },
    'explorer.refreshStale': {
      'zh': '刷新失败，当前显示上一次的结果',
      'en': 'Refresh failed — showing the last result',
    },
    'explorer.connectingNode': {'zh': '正在连接 Sui 节点…', 'en': 'Connecting to a Sui node…'},
    'explorer.nodeConnectFailed': {'zh': '节点连接失败', 'en': 'Node connection failed'},
    'explorer.reconnectAction': {'zh': '重连', 'en': 'Reconnect'},
    'explorer.noTxTitle': {'zh': '暂时没有交易', 'en': 'No transactions yet'},
    'explorer.noTxMessage': {
      'zh': '节点没有返回最新的交易记录，稍后再刷新试试。',
      'en': 'The node returned no recent transactions. Try refreshing later.',
    },
    'explorer.pageTitle': {'zh': '区块浏览器', 'en': 'Block explorer'},
    'explorer.mainnetSubtitle': {
      'zh': 'Sui Mainnet · 实时区块与交易',
      'en': 'Sui Mainnet · Live blocks and transactions',
    },
    'explorer.networkSubtitle': {'zh': 'Sui {network}', 'en': 'Sui {network}'},
    'explorer.searchPlaceholder': {
      'zh': '搜索地址 / 交易哈希 / 区块高度',
      'en': 'Search address / tx digest / checkpoint',
    },
    'explorer.searchAction': {'zh': '搜索', 'en': 'Search'},
    'explorer.priceUnavailable': {'zh': '行情暂不可用', 'en': 'Price unavailable'},
    'explorer.metricTx24h': {'zh': '24h 交易笔数', 'en': '24h transactions'},
    'explorer.metricActive24h': {'zh': '24h 活跃地址', 'en': '24h active addresses'},
    'explorer.hintVsPrevDay': {'zh': '较前一日', 'en': 'vs. previous day'},
    'explorer.hintNoCompare': {
      'zh': '较前一日 · 暂无对比',
      'en': 'vs. previous day · no comparison',
    },
    'explorer.hintApproxSample': {
      'zh': '近似值 · 采样 {count} 笔',
      'en': 'Approx. · {count} sampled',
    },
    'explorer.hintApproxUnavailable': {
      'zh': '近似值 · 采样不可用',
      'en': 'Approx. · sampling unavailable',
    },
    'explorer.hintNoAverage': {'zh': '暂无近期均值', 'en': 'No recent average'},
    'explorer.hintRecentAverage': {
      'zh': '近期均值 {value}',
      'en': 'Recent average {value}',
    },
    'explorer.metricTotalTx': {'zh': '累计交易数', 'en': 'Total transactions'},
    'explorer.hintSuccessRate': {'zh': '成功率 {rate}', 'en': 'Success rate {rate}'},
    'explorer.validatorCount': {
      'zh': '验证人 {count}',
      'en': '{count} validators',
    },
    'explorer.latestBlocks': {'zh': '最新区块', 'en': 'Latest blocks'},
    'explorer.hintLatestLeft': {
      'zh': '最新在左 · 左右滑动',
      'en': 'Latest on the left · swipe',
    },
    'explorer.hintLatestTop': {'zh': '最新在上', 'en': 'Latest on top'},
    'explorer.switchToVertical': {'zh': '切换为竖排', 'en': 'Switch to list'},
    'explorer.switchToHorizontal': {'zh': '切换为横排', 'en': 'Switch to strip'},
    'explorer.showDetails': {'zh': '详细指标', 'en': 'Detailed metrics'},
    'explorer.hideDetails': {'zh': '收起指标', 'en': 'Hide metrics'},
    'explorer.loadingCheckpoints': {'zh': '正在加载区块…', 'en': 'Loading checkpoints…'},
    'explorer.checkpointUnavailable': {
      'zh': '区块数据暂不可用',
      'en': 'Checkpoint data unavailable',
    },
    'explorer.countTxFull': {'zh': '{count} 笔交易', 'en': '{count} txs'},
    'explorer.countTx': {'zh': '{count} 笔', 'en': '{count}'},
    'explorer.countTxUpdated': {
      'zh': '{count} 笔 · {time} 更新',
      'en': '{count} · updated at {time}',
    },
    'explorer.onchainOverview': {'zh': '链上概览', 'en': 'On-chain overview'},
    'explorer.hintNoOverview': {
      'zh': '暂未取到链上统计',
      'en': 'On-chain stats not available yet',
    },
    'explorer.hintScrollHint': {'zh': '横向滑动查看', 'en': 'Swipe to explore'},
    'explorer.txOverview': {'zh': '交易概览', 'en': 'Transactions'},
    'explorer.avgTxPerBlock': {'zh': '平均每块', 'en': 'Avg per checkpoint'},
    'explorer.txSuccessRate': {'zh': '交易成功率', 'en': 'Tx success rate'},
    'explorer.change24h': {'zh': '24h 变化', 'en': '24h change'},
    'explorer.addressOverview': {'zh': '地址概览', 'en': 'Addresses'},
    'explorer.activeAddresses': {'zh': '活跃地址', 'en': 'Active addresses'},
    'explorer.sampleCount': {'zh': '采样笔数', 'en': 'Sampled txs'},
    'explorer.sampleSuccessRate': {'zh': '采样成功率', 'en': 'Sampled success rate'},
    'explorer.tokenOverview': {'zh': '代币概览', 'en': 'Tokens'},
    'explorer.suiPrice': {'zh': 'SUI 价格', 'en': 'SUI price'},
    'explorer.change24hPrice': {'zh': '24h 涨跌', 'en': '24h change'},
    'explorer.gasPriceMetric': {'zh': 'Gas 价格', 'en': 'Gas price'},
    'explorer.copyTxDigest': {'zh': '复制交易哈希', 'en': 'Copy tx digest'},
    'explorer.systemTx': {'zh': '系统交易', 'en': 'System transaction'},

    // ---- common / shared ----
    'common.success': {'zh': '成功', 'en': 'Success'},
    'common.failedShort': {'zh': '失败', 'en': 'Failed'},
    'common.offline': {'zh': '离线', 'en': 'Offline'},
    'common.live': {'zh': '实时', 'en': 'Live'},
    'common.syncing': {'zh': '同步中', 'en': 'Syncing'},
    'common.system': {'zh': '系统', 'en': 'System'},
    'common.unknown': {'zh': '未知', 'en': 'Unknown'},
    'common.all': {'zh': '全部', 'en': 'All'},
    'common.back': {'zh': '后退', 'en': 'Back'},
    'common.forward': {'zh': '前进', 'en': 'Forward'},
    'common.home': {'zh': '主页', 'en': 'Home'},
    'common.stop': {'zh': '停止', 'en': 'Stop'},
    'common.refresh': {'zh': '刷新', 'en': 'Refresh'},
    'common.more': {'zh': '更多', 'en': 'More'},
    'common.copiedToClipboard': {'zh': '已复制到剪贴板', 'en': 'Copied to clipboard'},
    'common.autoClear': {'zh': '{message} · 60 秒后自动清除', 'en': '{message} · clears in 60s'},
    'common.loadingEllipsis': {'zh': '加载中…', 'en': 'Loading…'},
    'common.filter': {'zh': '筛选', 'en': 'Filter'},
    'common.reset': {'zh': '重置', 'en': 'Reset'},
    'common.delete': {'zh': '删除', 'en': 'Delete'},
    'common.save': {'zh': '保存', 'en': 'Save'},
    'common.edit': {'zh': '编辑', 'en': 'Edit'},
    'common.new': {'zh': '新建', 'en': 'New'},
    'common.transfer': {'zh': '转移', 'en': 'Transfer'},
    'common.receive': {'zh': '收款', 'en': 'Receive'},
    'common.qrCode': {'zh': '二维码', 'en': 'QR code'},
    'common.browser': {'zh': '浏览器', 'en': 'Browser'},
    'common.amountUnit': {'zh': '金额单位', 'en': 'Amount unit'},
    'common.precision': {'zh': '精度', 'en': 'Decimals'},
    'common.verified': {'zh': '已验证', 'en': 'Verified'},
    'common.unverified': {'zh': '未验证', 'en': 'Unverified'},
    'common.highRisk': {'zh': '高风险', 'en': 'High risk'},
    'common.priceSource': {'zh': '行情来源', 'en': 'Price source'},
    'common.noQuote': {'zh': '暂无报价', 'en': 'No quote'},
    'common.tokenInfo': {'zh': '代币信息', 'en': 'Token info'},
    'common.relatedTx': {'zh': '相关交易', 'en': 'Related transactions'},
    'common.change24h': {'zh': '24h 涨跌', 'en': '24h change'},
    'common.riskFlag': {'zh': '风险标记', 'en': 'Risk flag'},
    'common.txLoadFailed': {'zh': '交易加载失败', 'en': 'Failed to load transactions'},
    'common.txLoadFailedShort': {'zh': '交易数据加载失败', 'en': 'Failed to load transaction data'},
    'common.suiNativeToken': {'zh': 'Sui 原生代币', 'en': 'Sui native token'},
    'common.suiObject': {'zh': 'Sui 对象', 'en': 'Sui object'},
    'common.amountRange': {'zh': '金额区间（SUI）', 'en': 'Amount range (SUI)'},
    'common.min': {'zh': '最小', 'en': 'Min'},
    'common.max': {'zh': '最大', 'en': 'Max'},
    'common.approxValue': {'zh': '≈ 价值', 'en': '≈ value'},
    'common.totalDebit': {'zh': '总扣款', 'en': 'Total debit'},
    'common.timeUnknown': {'zh': '时间未知', 'en': 'Unknown time'},
    'common.today': {'zh': '今天', 'en': 'Today'},
    'common.yesterday': {'zh': '昨天', 'en': 'Yesterday'},
    'common.dateMonthDay': {'zh': '{m} 月 {d} 日', 'en': '{m}/{d}'},
    'common.dateYearMonthDay': {'zh': '{y} 年 {m} 月 {d} 日', 'en': '{y}/{m}/{d}'},
    'common.timeJustNow': {'zh': '刚刚', 'en': 'just now'},    'common.timeSecondsAgo': {'zh': '{n} 秒前', 'en': '{n}s ago'},
    'common.timeMinutesAgo': {'zh': '{n} 分钟前', 'en': '{n}m ago'},
    'common.timeHoursAgo': {'zh': '{n} 小时前', 'en': '{n}h ago'},

    // ---- tx kinds / move actions ----
    'tx.kind.programmable': {'zh': '可编程交易', 'en': 'Programmable tx'},
    'tx.kind.system': {'zh': '系统交易', 'en': 'System tx'},
    'tx.kind.genesis': {'zh': '创世交易', 'en': 'Genesis tx'},
    'tx.kind.consensusCommit': {'zh': '共识提交', 'en': 'Consensus commit'},
    'tx.kind.changeEpoch': {'zh': '换届交易', 'en': 'Epoch change'},
    'tx.kind.randomness': {'zh': '随机数更新', 'en': 'Randomness update'},
    'tx.kind.authenticator': {'zh': '认证状态更新', 'en': 'Authenticator update'},
    'tx.kind.endOfEpoch': {'zh': 'Epoch 结束', 'en': 'End of epoch'},
    'tx.kind.default': {'zh': '交易', 'en': 'Transaction'},
    'tx.action.swap': {'zh': '兑换', 'en': 'Swap'},
    'tx.action.mint': {'zh': '铸造', 'en': 'Mint'},
    'tx.action.deposit': {'zh': '存入', 'en': 'Deposit'},
    'tx.action.withdraw': {'zh': '取出', 'en': 'Withdraw'},
    'tx.action.borrow': {'zh': '借款', 'en': 'Borrow'},
    'tx.action.repay': {'zh': '还款', 'en': 'Repay'},
    'tx.action.transfer': {'zh': '转账', 'en': 'Transfer'},
    'tx.action.publish': {'zh': '发布合约', 'en': 'Publish package'},
    'tx.action.upgrade': {'zh': '升级合约', 'en': 'Upgrade package'},
    'tx.action.call': {'zh': '调用', 'en': 'Call'},
    'tx.action.swapToken': {'zh': '兑换 {symbol}', 'en': 'Swap {symbol}'},

    // ---- errors (core 层错误码 → UI 文案) ----
    'error.pageBroken': {'zh': '这个页面出了点问题', 'en': 'Something went wrong on this page'},
    'error.pageBrokenHint': {
      'zh': '不是你的操作问题，返回后重新进入即可。若反复出现，请把错误详情反馈给开发者。',
      'en': 'This is not your fault — go back and reopen the page. If it keeps happening, send the details to the developer.',
    },
    'error.showDetails': {'zh': '查看详情', 'en': 'Show details'},
    'error.hideDetails': {'zh': '收起详情', 'en': 'Hide details'},
    'error.nodeBusy': {'zh': '节点请求较频繁，请稍后重试', 'en': 'Node is rate limited, try again shortly'},
    'error.nodeUnavailable': {'zh': '节点暂时不可用，已自动切换', 'en': 'Node unavailable, switched automatically'},
    'error.nodeVersionMismatch': {
      'zh': '节点版本不一致，请刷新或切换节点',
      'en': 'Node version mismatch, refresh or switch node',
    },
    'error.nodeQuotaLimited': {
      'zh': '节点查询配额受限，已自动切换节点',
      'en': 'Node query quota exceeded, switched node',
    },
    'error.connectionTimeout': {
      'zh': '连接超时，请检查网络或切换节点',
      'en': 'Connection timed out, check your network or switch node',
    },
    'error.networkInterrupted': {'zh': '网络连接中断，请稍后重试', 'en': 'Network connection interrupted, try again'},
    'error.coinTypeNoMetadata': {
      'zh': '该 Coin Type 暂无链上元数据，可能不是有效的代币类型',
      'en': 'No on-chain metadata for this coin type — it may not be a valid token',
    },
    'error.invalidGraphQLUrl': {
      'zh': '请输入名称和有效的 HTTPS GraphQL 地址',
      'en': 'Enter a name and a valid HTTPS GraphQL endpoint',
    },
    'error.sharedObjectVersion': {'zh': '共享对象 · v{version}', 'en': 'Shared object · v{version}'},
    'error.explorerQuery': {'zh': '请输入地址、交易哈希或区块高度', 'en': 'Enter an address, transaction digest or checkpoint height'},
    'error.txNotFound': {'zh': '没有找到这笔交易', 'en': 'Transaction not found'},
    'error.checkpointNotFound': {'zh': '没有找到这个区块', 'en': 'Checkpoint not found'},
    'error.objectNotFound': {'zh': '没有找到这个对象', 'en': 'Object not found'},
    'error.mnemonicLength': {'zh': '仅支持 12 或 24 个助记词', 'en': 'Only 12 or 24 word mnemonics are supported'},
    'error.passwordTooShort': {'zh': '密码至少需要 8 个字符', 'en': 'Password must be at least 8 characters'},
    'error.vaultCorrupted': {'zh': '支付密码不正确或钱包数据已损坏', 'en': 'Wrong payment password or corrupted wallet data'},
    'error.vaultDefaultName': {'zh': 'Sui 钱包', 'en': 'Sui Wallet'},
    'error.msNeedTwoMembers': {'zh': '多签至少需要 2 个成员钱包', 'en': 'A multisig needs at least 2 member wallets'},
    'error.msThresholdRange': {'zh': '阈值必须在 1 到总权重 {total} 之间', 'en': 'Threshold must be between 1 and total weight {total}'},
    'error.msMemberWeightRange': {'zh': '成员权重必须在 1 到 15 之间', 'en': 'Member weight must be between 1 and 15'},
    'error.msInvalidRecipient': {'zh': '收款地址格式不正确', 'en': 'Invalid recipient address'},
    'error.msAmountTooSmall': {'zh': '转账金额必须大于 0', 'en': 'Transfer amount must be greater than 0'},
    'error.msNeedSignature': {'zh': '至少需要 1 个成员签名', 'en': 'At least 1 member signature is required'},
    'error.msNotMember': {'zh': '钱包 {address} 不是该多签的成员', 'en': 'Wallet {address} is not a member of this multisig'},
    'error.msLegacyAccount': {
      'zh': '该多签账户为旧版本创建，缺少成员公钥信息，请重建后再试',
      'en': 'This multisig was created by an older version and lacks member public keys — recreate it',
    },
    'error.msAccountMissing': {
      'zh': '这个多签账户已经不存在了，请返回重新选择',
      'en': 'This multisig no longer exists — go back and pick another',
    },
    'error.msTooManyMembers': {
      'zh': '多签最多 10 个成员，请减少成员后再创建',
      'en': 'A multisig supports at most 10 members — remove some and try again',
    },
    'error.msDuplicateMember': {
      'zh': '同一个钱包不能重复加入多签：那样一个私钥就能凑满阈值，多签形同虚设',
      'en': 'The same wallet cannot join twice: one key would satisfy the threshold, defeating the multisig',
    },
    'error.msBadThreshold': {
      'zh': '多签阈值无效，请重新创建该多签账户',
      'en': 'Invalid multisig threshold — please recreate this account',
    },
    'error.msMemberMismatch': {'zh': '成员组合与多签账户不一致', 'en': 'Member set does not match the multisig account'},
    'error.msWeightInsufficient': {
      'zh': '签名权重不足：需要 {need}，当前已收集 {have}（可再解锁权重更高的成员钱包）',
      'en': 'Not enough signature weight: need {need}, collected {have} (unlock a higher-weight member wallet)',
    },
    'error.msExecFailed': {'zh': '多签交易执行失败：{reason}', 'en': 'Multisig transaction failed: {reason}'},
    'error.msNotOnChain': {'zh': '多签交易未能上链：{reason}', 'en': 'Multisig transaction was not submitted: {reason}'},
    'error.unknownReason': {'zh': '未知错误', 'en': 'Unknown error'},
    'error.commandIndex': {'zh': '（第 {index} 条指令）', 'en': '(instruction {index})'},
    'error.compilerAppDir': {'zh': '无法读取应用目录', 'en': 'Cannot read the app directory'},
    'error.compilerUnsupportedArch': {
      'zh': '当前 CPU 架构未随包分发 Move 编译器',
      'en': 'The Move compiler is not bundled for this CPU architecture',
    },
    'error.compilerUnavailable': {'zh': '编译器不可用', 'en': 'Compiler unavailable'},
    'error.moveLintExtraBrace': {'zh': '多了一个 `}`', 'en': 'Extra `}`'},
    'error.moveLintMissingBraces': {'zh': '缺少 {n} 个 `}`', 'en': 'Missing {n} `}`'},
    'error.moveLintMissingParen': {'zh': '缺少 {n} 个 `)`', 'en': 'Missing {n} `)`'},
    'error.moveLintMissingBracket': {'zh': '缺少 {n} 个 `]`', 'en': 'Missing {n} `]`'},
    'error.moveLintUnclosedComment': {'zh': '块注释 /* 没有闭合', 'en': 'Block comment /* is not closed'},
    'error.moveLintMissingModule': {
      'zh': '缺少 `module 包名::模块名 { ... }` 声明',
      'en': 'Missing `module package::name { ... }` declaration',
    },
    'error.moveLintMissingAbilities': {
      'zh': '结构体 `{name}` 缺少 `has key, store` 等能力声明',
      'en': 'Struct `{name}` is missing ability declarations such as `has key, store`',
    },
    'error.moveLintMissingParams': {'zh': '函数声明缺少参数列表 `()`', 'en': 'Function declaration is missing its parameter list `()`'},
    'error.moveLintMissingBody': {'zh': '函数缺少函数体 `{ ... }`', 'en': 'Function is missing its body `{ ... }`'},
    'error.moveLintSelfCase': {'zh': '`self::` 应写成 `Self::`', 'en': '`self::` should be `Self::`'},
    'error.moveLintGenericCheck': {
      'zh': '确认泛型 `T` 已在当前模块 import 或定义',
      'en': 'Confirm the generic `T` is imported or defined in this module',
    },

    // ---- wallet / vault errors ----
    'error.mnemonicInvalid': {'zh': '助记词校验失败，请检查后重试', 'en': 'Mnemonic checksum failed, please check it and retry'},
    'error.watchNoMnemonic': {'zh': '观察钱包没有助记词', 'en': 'This watch-only wallet has no mnemonic'},
    'error.duplicateWalletName': {'zh': '已有同名钱包，请换一个名字', 'en': 'A wallet with that name already exists'},
    'error.invalidSuiAddress': {'zh': '请输入有效的 Sui 地址', 'en': 'Enter a valid Sui address'},
    'error.watchCannotSend': {'zh': '观察钱包不能发起转账', 'en': 'Watch-only wallets cannot send transactions'},
    'error.msUseMultisigPage': {'zh': '多签账户请在多签页发起转账', 'en': 'Send from the multisig page instead'},
    'error.needRecipient': {'zh': '请至少添加一个收款人', 'en': 'Add at least one recipient'},
    'error.walletNotFound': {'zh': '未找到当前钱包', 'en': 'Current wallet not found'},
    'error.txExecFailed': {'zh': '交易执行失败：{reason}', 'en': 'Transaction failed: {reason}'},
    'error.txNotOnChain': {'zh': '交易未能上链：{reason}', 'en': 'Transaction was not submitted: {reason}'},
    'error.memberPasswordWrong': {'zh': '成员钱包 {name} 的密码不正确', 'en': 'Wrong password for member wallet {name}'},
    'error.unlockOneMember': {'zh': '请至少解锁一个多签成员钱包', 'en': 'Unlock at least one multisig member wallet'},
    'error.memberMustBeLocal': {'zh': '成员必须是本机钱包', 'en': 'Members must be local wallets'},
    'error.memberWalletNotFound': {'zh': '未找到成员钱包', 'en': 'Member wallet not found'},
    'error.watchCannotPublish': {'zh': '观察钱包不能发布合约', 'en': 'Watch-only wallets cannot publish packages'},
    'error.msUseMultisigPageAction': {'zh': '多签账户请在多签页操作', 'en': 'Do this from the multisig page instead'},
    'error.needBytecode': {'zh': '请先粘贴编译后的模块字节码', 'en': 'Paste the compiled module bytecode first'},
    'error.publishFailed': {'zh': '发布失败：{reason}', 'en': 'Publish failed: {reason}'},
    'error.packageNotOnChain': {'zh': '合约未能发布：{reason}', 'en': 'Package was not published: {reason}'},
    'error.watchCannotCall': {'zh': '观察钱包不能调用合约', 'en': 'Watch-only wallets cannot call contracts'},
    'error.incompleteTarget': {'zh': '合约、模块或函数名不完整', 'en': 'Package, module or function name is incomplete'},
    'error.badNumberArg': {'zh': '数字参数格式不正确', 'en': 'Invalid number argument'},
    'error.badAddressArg': {'zh': '地址参数格式不正确', 'en': 'Invalid address argument'},
    'error.badObjectArg': {'zh': '对象 ID 格式不正确', 'en': 'Invalid object ID argument'},
    'error.callFailed': {'zh': '调用失败：{reason}', 'en': 'Call failed: {reason}'},
    'error.callNotOnChain': {'zh': '合约调用未上链：{reason}', 'en': 'Contract call was not submitted: {reason}'},
    'error.invalidRecipient': {'zh': '收款地址格式不正确', 'en': 'Invalid recipient address'},
    'error.amountTooSmall': {'zh': '转账金额必须大于 0', 'en': 'Transfer amount must be greater than 0'},
    'error.noCoinBalance': {'zh': '未找到可用的代币余额', 'en': 'No spendable coin balance found'},
    'wallet.myWallet': {'zh': '我的钱包', 'en': 'My Wallet'},
    'wallet.watchWallet': {'zh': '观察钱包', 'en': 'Watch-only'},
    'wallet.defaultName': {'zh': 'Sui 钱包', 'en': 'Sui Wallet'},
    'wallet.multisigName': {'zh': '多签账户', 'en': 'Multisig account'},

    // ---- contract templates ----
    'contract.template.nft.name': {'zh': 'NFT 合集', 'en': 'NFT collection'},
    'contract.template.nft.tagline': {
      'zh': '每个地址都能铸造，资产自动出现在 NFT 页',
      'en': 'Mintable by any address — assets show up in the NFT tab',
    },
    'contract.template.nft.description': {
      'zh': '一次性发布，之后任意地址调用 mint 即可铸造，铸造出的对象带 name / description / image_url，'
          '钱包会自动识别为 NFT 并显示在「NFT」标签页。',
      'en': 'Publish once, then any address can call mint to create objects carrying name / description / '
          'image_url. The wallet recognises them as NFTs and lists them under the NFT tab.',
    },
    'contract.template.coin.name': {'zh': '代币（Coin）', 'en': 'Token (Coin)'},
    'contract.template.coin.tagline': {
      'zh': '发行自己的 Sui 代币，可增发',
      'en': 'Issue your own Sui token with mintable supply',
    },
    'contract.template.coin.description': {
      'zh': '基于 0x2::coin 标准发行代币，发布后立即获得 TreasuryCap（增发权限）与 CoinMetadata，'
          '钱包「添加代币」输入 Coin Type 即可显示余额。',
      'en': 'Issue a token on the 0x2::coin standard. Publishing immediately grants a TreasuryCap '
          '(minting rights) and CoinMetadata — add the Coin Type in the wallet to see balances.',
    },
    'contract.template.counter.name': {'zh': '共享计数器', 'en': 'Shared counter'},
    'contract.template.counter.tagline': {
      'zh': '最简单的共享对象 + 写入函数',
      'en': 'The simplest shared object with a write function',
    },
    'contract.template.counter.description': {
      'zh': '发布时创建一个共享 Counter 对象，任何人都能调用 increment 让它 +1。'
          '适合验证「部署 → 调用 → 读状态」整条链路。',
      'en': 'Publishing creates a shared Counter object anyone can call increment to bump by 1. '
          'Ideal for validating the whole deploy → call → read flow.',
    },
    'contract.template.guestbook.name': {'zh': '链上留言板', 'en': 'On-chain guestbook'},
    'contract.template.guestbook.tagline': {
      'zh': '把文字永久写进链上共享对象',
      'en': 'Write text permanently into a shared on-chain object',
    },
    'contract.template.guestbook.description': {
      'zh': '共享 Board 对象保存所有留言。每次 write 都会追加一条带作者与时间戳的记录，'
          '内容不可篡改，可在浏览器里查证。',
      'en': 'A shared Board object stores every message. Each write appends a record with author and '
          'timestamp — immutable and verifiable in the explorer.',
    },
    'contract.template.multisig.name': {'zh': '多签钱包', 'en': 'Multisig wallet'},
    'contract.template.multisig.tagline': {
      'zh': '多个 owner 凑齐批准才能转出资金',
      'en': 'Funds move out only after enough owners approve',
    },
    'contract.template.multisig.description': {
      'zh': '共享 Multisig 对象保存 owner 列表、批准记录与托管余额。'
          '每个 owner 调用 approve 记一次批准，批准数达到阈值后任何人调用 execute 即可把余额转给指定地址。',
      'en': 'A shared Multisig object holds the owner list, the approval log and the custodied balance. '
          'Each owner calls approve once; once approvals reach the threshold anyone can call execute '
          'to transfer the balance out.',
    },
    'contract.template.vault.name': {'zh': '金库 / 托管', 'en': 'Vault / custody'},
    'contract.template.vault.tagline': {
      'zh': 'owner 独占的余额对象，只有它能取款',
      'en': 'An owner-only balance object — nobody else can withdraw',
    },
    'contract.template.vault.description': {
      'zh': 'Vault 对象由单个 owner 独占。deposit 往里存币，withdraw 只有 owner 调用才生效，'
          '取出的币自动转回 owner 地址。币种通过类型参数指定，例如 0x2::sui::SUI。',
      'en': 'A Vault object is owned by a single address. deposit adds coins, withdraw only works when '
          'called by the owner, and the withdrawn coins are transferred back to the owner. The coin '
          'type is chosen through a type argument, e.g. 0x2::sui::SUI.',
    },
    'contract.template.staking.name': {'zh': '质押池', 'en': 'Staking pool'},
    'contract.template.staking.tagline': {
      'zh': '存币计息，随时取回自己的份额',
      'en': 'Stake coins, unstake your own share any time',
    },
    'contract.template.staking.description': {
      'zh': '共享 Pool 对象记录每个人的质押量与开始质押的 epoch。stake 存入，unstake 取回，'
          '取回时把经过的 epoch 数计入累计奖励统计。',
      'en': 'A shared Pool object records each staker’s amount and the epoch they started at. stake '
          'deposits, unstake withdraws, and the epochs elapsed are counted into the reward tally.',
    },
    'contract.template.escrow.name': {'zh': '托管交易', 'en': 'Escrow trade'},
    'contract.template.escrow.tagline': {
      'zh': '买方锁资，卖方确认放款，超时可退款',
      'en': 'Buyer locks funds, seller releases, buyer refunds on timeout',
    },
    'contract.template.escrow.description': {
      'zh': '买方把资金锁进一笔托管，卖方调用 release 确认后资金转给卖方；'
          '超过 deadline 仍未确认，买方可以调用 refund 原路退回。放款与退款只能二选一。',
      'en': 'The buyer locks funds into an escrow. The seller calls release to pay out; if the '
          'deadline passes first the buyer can call refund to get the funds back. Release and refund '
          'are mutually exclusive.',
    },
    'contract.template.message_board.name': {'zh': '留言板 + 点赞', 'en': 'Message board + likes'},
    'contract.template.message_board.tagline': {
      'zh': '留言板升级版，每条留言都能点赞',
      'en': 'An upgraded message board where every post can be liked',
    },
    'contract.template.message_board.description': {
      'zh': '共享 MessageBoard 对象保存所有留言。每条留言额外记录点赞数与点赞人列表，'
          '同一个地址对同一条留言只能点赞一次，适合做社区互动看板。',
      'en': 'A shared MessageBoard object stores every message. Each post additionally tracks a like '
          'count and the list of likers, and one address can only like a given post once — handy for '
          'community boards.',
    },
    'contract.template.lottery.name': {'zh': '抽奖', 'en': 'Lottery'},
    'contract.template.lottery.tagline': {
      'zh': '买票参与，链上随机数开奖',
      'en': 'Buy tickets, draw with on-chain randomness',
    },
    'contract.template.lottery.description': {
      'zh': '参与者购买彩票（每个地址可持票），到点后用 sui::random 生成的链上随机数'
          '按票数权重抽出赢家，奖池自动转给中奖地址。随机性由验证者共同产生，'
          '发起人无法预测结果。',
      'en': 'Participants buy tickets (each address may hold several). At draw time, the winner is '
          'picked by ticket weight using on-chain randomness from sui::random, generated jointly by '
          'validators so the organiser cannot predict it. The pot is transferred to the winner.',
    },
    'contract.template.auction.name': {'zh': '拍卖', 'en': 'Auction'},
    'contract.template.auction.tagline': {
      'zh': '公开出价，结束自动结算',
      'en': 'Public bidding with automatic settlement',
    },
    'contract.template.auction.description': {
      'zh': '创建一场公开拍卖，出价者不断提高价格并托管货款，'
          '到期后由 anyone 调用结算把货款交给拍卖方。适合 NFT、域名等物品的二级交易。',
      'en': 'Create a public auction where bidders raise the price and escrow the payment. '
          'After the end time anyone can settle, releasing the proceeds to the seller. '
          'Useful for NFT and domain name resale.',
    },
    'contract.template.vesting.name': {'zh': '锁仓 / 线性释放', 'en': 'Vesting (linear release)'},
    'contract.template.vesting.tagline': {
      'zh': '按时间比例解锁资产',
      'en': 'Unlock assets linearly over time',
    },
    'contract.template.vesting.description': {
      'zh': '资金锁进合约后不能立刻取走，只能等时间到期并按已过时间线性释放。'
          '这是团队代币解锁、预售分批解锁的标准模型，也防止项目方直接把代币抽走。',
      'en': 'Locked funds cannot be withdrawn immediately; they unlock linearly as time passes. '
          'This is the standard model for team token vesting and pre-sale unlocks, and it stops '
          'a project from draining the tokens outright.',
    },
    'contract.template.allowlist.name': {'zh': '白名单', 'en': 'Allow list'},
    'contract.template.allowlist.tagline': {
      'zh': '只有名单内地址能参与',
      'en': 'Only listed addresses can participate',
    },
    'contract.template.allowlist.description': {
      'zh': '只有被加入名单的地址才能执行核心操作，适合做预售、限时活动、名额限制。'
          '管理者可以随时增删成员，每个成员的可参与次数也有配额上限。',
      'en': 'Only addresses on the list can execute the core action — useful for presales, '
          'limited-time events or capped allocations. The admin can add and remove members at any '
          'time, and each member has a quota on how many times they may participate.',
    },
    'contract.template.split_payment.name': {'zh': '分账', 'en': 'Split payment'},
    'contract.template.split_payment.tagline': {
      'zh': '一笔收款按比例自动拆分',
      'en': 'Split one payment by ratio automatically',
    },
    'contract.template.split_payment.description': {
      'zh': '一笔钱进来后按预设比例自动拆给多个地址，常见于团队分成、平台抽成。'
          '比例用「万分比」表示（10000 = 100%），避免浮点误差；除不尽的零头退回发送方。',
      'en': 'One payment is automatically split between several addresses by preset ratios — '
          'common for team revenue splits and platform fees. Ratios use ten-thousandths '
          '(10000 = 100%) to avoid floating point; the remainder goes back to the sender.',
    },
    'contract.template.subscription.name': {'zh': '订阅', 'en': 'Subscription'},
    'contract.template.subscription.tagline': {
      'zh': '按期付费，到期失效',
      'en': 'Pay per period, expires when due',
    },
    'contract.template.subscription.description': {
      'zh': '用户按周期付费换取服务资格，订阅到期后需要续费。'
          '每期价格与周期写在共享对象里，只有管理者能改，适合做会员、算力、API 配额。',
      'en': 'Users pay per period to get service access; the subscription must be renewed when it '
          'expires. Price and period live in a shared object that only the admin can change — '
          'useful for memberships, compute or API quotas.',
    },
    'contract.template.nft_market.name': {'zh': 'NFT 一级市场', 'en': 'NFT marketplace'},
    'contract.template.nft_market.tagline': {
      'zh': '挂单卖出，链上付款成交',
      'en': 'List and sell, settle on-chain',
    },
    'contract.template.nft_market.description': {
      'zh': '卖家把 NFT 挂到市场上，买家付款后订单标记为已成交，货款直接进卖家账户。'
          '按 Sui 的对象模型，挂单和成交都靠对象转移完成，不存在「订单被覆盖」的竞态。',
      'en': 'Sellers list an NFT on the market; when a buyer pays, the order is marked filled and '
          'the proceeds go straight to the seller. Following Sui object semantics, listing and '
          'settlement are both object transfers, so there is no order-overwrite race.',
    },
    'contract.template.field.moduleName': {'zh': '模块名', 'en': 'Module name'},
    'contract.template.field.namePrefix': {'zh': '名称前缀', 'en': 'Name prefix'},
    'contract.template.field.symbol': {'zh': '符号', 'en': 'Symbol'},
    'contract.template.field.name': {'zh': '名称', 'en': 'Name'},
    'contract.template.field.decimals': {'zh': '精度', 'en': 'Decimals'},

    // ---- swap venues / quotes ----
    'swap.venue.kind.aggregator': {'zh': '聚合器', 'en': 'Aggregator'},
    'swap.venue.kind.dex': {'zh': 'DEX', 'en': 'DEX'},
    'swap.venue.kind.orderbook': {'zh': '订单簿', 'en': 'Order book'},
    'swap.quote.httpStatus': {'zh': '接口返回 {code}', 'en': 'API returned {code}'},
    'swap.quote.badFormat': {'zh': '返回格式异常', 'en': 'Unexpected response format'},
    'swap.quote.noLiquidity': {'zh': '没有可用流动性', 'en': 'No liquidity available'},
    'swap.quote.noPairLiquidity': {'zh': '该币对没有可用流动性', 'en': 'No liquidity for this pair'},
    'swap.quote.aggregatedRoute': {'zh': '聚合路由', 'en': 'Aggregated route'},
    'swap.quote.route': {'zh': '路径 {path}', 'en': 'Route {path}'},
    'swap.quote.noPair': {'zh': '没有这个交易对', 'en': 'No market for this pair'},
    'swap.quote.indexerUnavailable': {'zh': '索引器暂时不可用', 'en': 'Indexer temporarily unavailable'},
    'swap.quote.noTradePrice': {'zh': '该交易对没有成交价', 'en': 'No trade price for this pair'},
    'swap.quote.orderBookRef': {'zh': '订单簿参考价 · 手续费 0.2%', 'en': 'Order book reference · 0.2% fee'},

    // ---- chart ranges / price sources ----
    'chart.range.h1': {'zh': '1时', 'en': '1H'},
    'chart.range.d1': {'zh': '1天', 'en': '1D'},
    'chart.range.w1': {'zh': '1周', 'en': '1W'},
    'chart.range.m1': {'zh': '1月', 'en': '1M'},
    'chart.range.y1': {'zh': '1年', 'en': '1Y'},
    'chart.range.all': {'zh': '全部', 'en': 'All'},
    'chart.high': {'zh': '最高', 'en': 'High'},
    'chart.low': {'zh': '最低', 'en': 'Low'},
    'chart.noData': {'zh': '暂无 K 线数据', 'en': 'No candlestick data yet'},
    // 「没有交易对」和「这次没拉到」是两件事：前者重试一万次也没用。
    'chart.noPair': {
      'zh': '该代币在已接入的交易所没有 USDT 交易对，因此没有 K 线',
      'en': 'No USDT market for this token on supported exchanges, so there is no chart',
    },
    // ---- 无效合约地址 ----
    'asset.invalid.title': {
      'zh': '这个合约地址在链上不存在',
      'en': 'This coin type does not exist on-chain',
    },
    'asset.invalid.body': {
      'zh': '查不到任何 CoinMetadata —— 整个合约包都不存在。余额、报价、K 线因此永远不可能出现。'
          '它多半是旧版本写入的错误地址，建议直接移除。',
      'en': 'No CoinMetadata could be found — the package itself is missing, so balances, quotes and charts can never load. '
          'It is most likely a wrong address written by an older version. Removing it is recommended.',
    },
    'asset.invalid.remove': {'zh': '从列表移除', 'en': 'Remove from list'},
    'asset.invalid.removed': {'zh': '已移除', 'en': 'Removed'},
    'price.source.pegged': {'zh': '锚定', 'en': 'Pegged'},
    'price.source.onchainDex': {'zh': '链上 DEX', 'en': 'On-chain DEX'},
    'price.source.bySymbol': {'zh': '按符号匹配', 'en': 'Symbol match'},

    // ---- publish sheet ----
    'publish.title': {'zh': '发布到链上', 'en': 'Publish on-chain'},
    'publish.intro': {
      'zh': '发布会把字节码写进 Sui 链，不可撤销。发布后得到一个 Package ID，'
          '以后调用 mint / write 等入口函数都用它。',
      'en': 'Publishing writes the bytecode to the Sui chain and cannot be undone. You get a Package ID, '
          'which is the address used to call entry functions such as mint / write later.',
    },
    'publish.modules': {'zh': '模块', 'en': 'Modules'},
    'publish.bytecode': {'zh': '字节码', 'en': 'Bytecode'},
    'publish.dependencies': {'zh': '第三方依赖', 'en': 'Third-party deps'},
    'publish.noDependencies': {'zh': '无（框架为链上系统包）', 'en': 'None (framework is an on-chain system package)'},
    'publish.gasBudget': {'zh': 'Gas 预算（SUI）', 'en': 'Gas budget (SUI)'},
    'publish.gasNote': {
      'zh': '超出预算的交易会直接失败，不会被链上打包。',
      'en': 'Transactions that exceed the budget fail outright and are never included on-chain.',
    },
    'publish.gasInvalid': {'zh': 'Gas 预算要填一个大于 0 的数', 'en': 'Enter a gas budget greater than 0'},
    'publish.nextSign': {'zh': '下一步：签名', 'en': 'Next: sign'},
    'publish.published': {'zh': '已发布到链上', 'en': 'Published on-chain'},
    'publish.txDigest': {'zh': '交易摘要', 'en': 'Transaction digest'},

    // ---- contract editor ----
    'editor.title': {'zh': '合约编辑器', 'en': 'Contract editor'},
    'editor.titleFromTemplate': {'zh': '基于「{name}」编辑', 'en': 'Editing from "{name}"'},
    'editor.insertSnippet': {'zh': '插入模板片段', 'en': 'Insert snippet'},
    'editor.clear': {'zh': '清空', 'en': 'Clear'},
    'editor.moduleHint': {'zh': '模块名', 'en': 'Module name'},
    'editor.charCount': {'zh': '{count} 字符', 'en': '{count} chars'},
    'editor.result': {'zh': '结果', 'en': 'Result'},
    'editor.noResult': {
      'zh': '还没有编译结果。写完源码点下面的「编译」。',
      'en': 'No build result yet. Write the source and tap Compile below.',
    },
    'editor.publishedNote': {
      'zh': '到「合约工坊 → 我的合约」刷新即可看到它，点进去能直接调用入口函数。',
      'en': 'Refresh “My contracts” in the workshop to see it and call its entry functions.',
    },
    'editor.buildOk': {
      'zh': '编译通过 · {modules}',
      'en': 'Build succeeded · {modules}',
    },
    'editor.bytecode': {
      'zh': '字节码 {size} KB',
      'en': 'Bytecode {size} KB',
    },
    'editor.bytecodeDeps': {
      'zh': '字节码 {size} KB · 依赖 {count} 个',
      'en': 'Bytecode {size} KB · {count} dependencies',
    },
    'editor.buildFailed': {'zh': '编译失败', 'en': 'Build failed'},
    'editor.issueLine': {'zh': '第 {line} 行 · {message}', 'en': 'Line {line} · {message}'},
    'editor.compile': {'zh': '编译', 'en': 'Compile'},
    'editor.compiling': {'zh': '编译中', 'en': 'Compiling'},
    'editor.publish': {'zh': '发布', 'en': 'Publish'},
    'editor.publishing': {'zh': '发布中', 'en': 'Publishing'},
    'editor.compilerUnsupportedArch': {
      'zh': '当前 CPU 架构没有内置编译器，只做了结构检查',
      'en': 'No bundled compiler for this CPU architecture — only a structural check ran',
    },
    'editor.compilerInitFailed': {
      'zh': '编译器初始化失败：{reason}',
      'en': 'Compiler failed to initialize: {reason}',
    },
    'editor.unknownReason': {'zh': '未知原因', 'en': 'unknown reason'},
    'editor.passwordTitle': {'zh': '输入支付密码', 'en': 'Enter payment password'},
    'editor.passwordSubtitle': {
      'zh': '发布合约需要签名并支付 gas',
      'en': 'Publishing signs the package and pays gas',
    },
    'editor.confirmPublish': {'zh': '确认发布', 'en': 'Publish'},
    'editor.onChainPending': {
      'zh': '已上链，稍后到「我的合约」刷新可见',
      'en': 'On-chain — refresh “My contracts” to see it',
    },
    'editor.publishOk': {'zh': '发布成功：{id}', 'en': 'Published: {id}'},
    'editor.snippetTitle': {'zh': '插入片段', 'en': 'Insert snippet'},
    'editor.snippetSharedObject': {'zh': '共享对象', 'en': 'Shared object'},
    'editor.clearTitle': {'zh': '清空源码？', 'en': 'Clear the source?'},
    'editor.clearHint': {
      'zh': '当前编辑器里的内容会被全部删除，无法撤销。',
      'en': 'Everything in the editor will be deleted. This cannot be undone.',
    },

    // ---- fiat currencies ----
    'currency.usd': {'zh': '美元', 'en': 'US Dollar'},
    'currency.cny': {'zh': '人民币', 'en': 'Chinese Yuan'},
    'currency.eur': {'zh': '欧元', 'en': 'Euro'},
    'currency.gbp': {'zh': '英镑', 'en': 'British Pound'},
    'currency.jpy': {'zh': '日元', 'en': 'Japanese Yen'},
    'currency.krw': {'zh': '韩元', 'en': 'South Korean Won'},
    'currency.hkd': {'zh': '港币', 'en': 'Hong Kong Dollar'},
    'currency.sgd': {'zh': '新加坡元', 'en': 'Singapore Dollar'},
    'currency.aud': {'zh': '澳元', 'en': 'Australian Dollar'},
    'currency.cad': {'zh': '加元', 'en': 'Canadian Dollar'},
    'currency.twd': {'zh': '新台币', 'en': 'New Taiwan Dollar'},
    'common.unit.tenThousand': {'zh': '万', 'en': 'K'},
    'common.unit.hundredMillion': {'zh': '亿', 'en': 'B'},

    // ---- address detail ----
    'address.title': {'zh': '地址详情', 'en': 'Address details'},
    'address.myAddress': {'zh': '我的地址', 'en': 'My address'},
    'address.currentWallet': {'zh': '当前钱包地址', 'en': 'Current wallet address'},
    'address.onChain': {'zh': '链上地址', 'en': 'On-chain address'},
    'address.loadFailed': {'zh': '地址数据加载失败', 'en': 'Failed to load address data'},
    'address.totalValue': {'zh': '总价值', 'en': 'Total value'},
    'address.counts': {
      'zh': '{tokens} 种代币 · {objects} 个对象',
      'en': '{tokens} tokens · {objects} objects',
    },
    'address.copyAddress': {'zh': '复制地址', 'en': 'Copy address'},
    'address.addressCopied': {'zh': '地址已复制', 'en': 'Address copied'},
    'address.receiveQr': {'zh': '收款二维码', 'en': 'Receive QR code'},
    'address.addressQr': {'zh': '地址二维码', 'en': 'Address QR code'},
    'address.openInBrowser': {'zh': '在浏览器中打开', 'en': 'Open in browser'},
    'address.refreshFailed': {
      'zh': '刷新失败，当前显示上一次的数据',
      'en': 'Refresh failed — showing the last known data',
    },
    'address.tabAssets': {'zh': '资产', 'en': 'Assets'},
    'address.noTokens': {'zh': '该地址暂无代币', 'en': 'No tokens on this address'},
    'address.noTokensHint': {
      'zh': '这个地址还没有任何链上代币余额。',
      'en': 'This address holds no on-chain token balances yet.',
    },
    'address.byCollection': {'zh': '按合集', 'en': 'By collection'},
    'address.uncategorized': {'zh': '未分类', 'en': 'Uncategorized'},
    'address.noObjects': {'zh': '暂无 NFT / 对象', 'en': 'No NFTs or objects'},
    'address.noObjectsHint': {
      'zh': '该地址没有可展示的链上对象。',
      'en': 'This address has no displayable on-chain objects.',
    },
    'address.objectCount': {'zh': '{n} 个对象', 'en': '{n} objects'},
    'address.txCount': {'zh': '共 {n} 笔', 'en': '{n} total'},
    'address.timeRange': {'zh': '时间范围', 'en': 'Time range'},
    'address.range24h': {'zh': '24 小时', 'en': '24h'},
    'address.range7d': {'zh': '7 天', 'en': '7 days'},
    'address.range30d': {'zh': '30 天', 'en': '30 days'},
    'address.amountRange': {'zh': '金额区间（SUI）', 'en': 'Amount range (SUI)'},
    'address.rangeInvalid': {
      'zh': '最小值不能大于最大值',
      'en': 'The minimum cannot be greater than the maximum',
    },
    'address.netChangeHint': {
      'zh': '按每笔交易的 SUI 净变动比较',
      'en': 'Compared by each transaction’s net SUI change',
    },
    'address.filteredSummary': {
      'zh': '共 {n} 笔 · 合计 {total} SUI',
      'en': '{n} transactions · {total} SUI total',
    },
    'address.noMatch': {'zh': '没有符合条件的交易', 'en': 'No matching transactions'},
    'address.noMatchHint': {
      'zh': '当前时间或金额条件下没有交易，可以清空筛选后再看。',
      'en': 'No transactions match the current time or amount filters — clear them to see more.',
    },
    'address.noTx': {'zh': '暂无交易', 'en': 'No transactions yet'},
    'address.noTxHint': {
      'zh': '该地址还没有链上交易记录。',
      'en': 'This address has no on-chain transactions yet.',
    },
    'address.clearFilters': {'zh': '清空筛选', 'en': 'Clear filters'},

    // ---- dapp catalog ----
    'dapp.category.dex': {'zh': 'DEX', 'en': 'DEX'},
    'dapp.category.lending': {'zh': '借贷', 'en': 'Lending'},
    'dapp.category.perps': {'zh': '合约', 'en': 'Derivatives'},
    'dapp.category.storage': {'zh': '存储', 'en': 'Storage'},
    'dapp.category.domain': {'zh': '域名', 'en': 'Domains'},
    'dapp.category.staking': {'zh': '质押', 'en': 'Staking'},
    'dapp.category.trading': {'zh': '交易', 'en': 'Trading'},
    'dapp.category.data': {'zh': '数据', 'en': 'Data'},
    'dapp.category.infra': {'zh': '基础设施', 'en': 'Infrastructure'},
    'dapp.category.gaming': {'zh': '游戏', 'en': 'Gaming'},
    'dapp.catalog.cetus.description': {
      'zh': 'Sui 头部去中心化交易所，兑换与流动性',
      'en': 'Top decentralized exchange on Sui — swaps and liquidity',
    },
    'dapp.catalog.navi.description': {'zh': 'Sui 原生借贷市场', 'en': 'Native lending market on Sui'},
    'dapp.catalog.suilend.description': {
      'zh': 'Solend 团队的 Sui 借贷协议',
      'en': 'Lending protocol on Sui by the Solend team',
    },
    'dapp.catalog.bluefin.description': {
      'zh': '去中心化永续合约交易',
      'en': 'Decentralized perpetual futures trading',
    },
    'dapp.catalog.turbos.description': {
      'zh': '集中流动性 DEX',
      'en': 'Concentrated liquidity DEX',
    },
    'dapp.catalog.scallop.description': {'zh': 'Sui 货币市场', 'en': 'Money market on Sui'},
    'dapp.catalog.walrus.description': {
      'zh': '去中心化存储网络',
      'en': 'Decentralized storage network',
    },
    'dapp.catalog.suins.description': {'zh': '.sui 链上域名', 'en': 'On-chain .sui domains'},
    'dapp.catalog.aftermath.description': {
      'zh': 'AMM 与流动性质押一体',
      'en': 'AMM with liquid staking in one app',
    },
    'dapp.catalog.haedal.description': {
      'zh': 'SUI 流动性质押（haSUI）',
      'en': 'SUI liquid staking (haSUI)',
    },
    'dapp.catalog.volo.description': {'zh': '流动性质押（vSUI）', 'en': 'Liquid staking (vSUI)'},
    'dapp.catalog.deepbook.description': {
      'zh': 'Sui 原生链上订单簿',
      'en': 'Native on-chain order book for Sui',
    },
    'dapp.catalog.bucket.description': {
      'zh': '以 SUI 抵押铸造稳定币',
      'en': 'Mint stablecoins against SUI collateral',
    },
    'dapp.catalog.kriya.description': {
      'zh': '现货与永续合约',
      'en': 'Spot and perpetual markets',
    },
    'dapp.catalog.flowx.description': {
      'zh': '集中流动性做市商，路由里的常客',
      'en': 'Concentrated liquidity market maker, a routing favorite',
    },
    'dapp.catalog.magma.description': {
      'zh': '流动性聚合与一键兑换',
      'en': 'Liquidity aggregation and one-click swaps',
    },
    'dapp.catalog.alphafi.description': {
      'zh': '聚合撮合与流动性管理',
      'en': 'Aggregated matching and liquidity management',
    },
    'dapp.catalog.suiscan.description': {
      'zh': '区块、交易、代币与地址画像',
      'en': 'Blocks, transactions, tokens and address profiles',
    },
    'dapp.catalog.suivision.description': {
      'zh': '可视化分析交易与 Gas 消耗',
      'en': 'Visual analytics for transactions and gas usage',
    },
    'dapp.catalog.suiExplorer.description': {
      'zh': 'Mysten Labs 官方区块浏览器',
      'en': 'Official block explorer by Mysten Labs',
    },
    'dapp.catalog.brevis.description': {
      'zh': 'zk 证明与可验证计算',
      'en': 'zk proofs and verifiable compute',
    },
    'dapp.catalog.chainbase.description': {
      'zh': 'Sui 全链数据索引与 API',
      'en': 'Full-chain data indexing and APIs for Sui',
    },
    'dapp.catalog.seal.description': {
      'zh': '以 SUI 做抵押的固定利率借贷',
      'en': 'Fixed-rate lending backed by SUI collateral',
    },
    'dapp.catalog.typus.description': {
      'zh': '链上永续合约与杠杆交易',
      'en': 'On-chain perpetuals and leverage trading',
    },
    'dapp.catalog.suiplay.description': {
      'zh': '链上小游戏与 NFT 互动',
      'en': 'On-chain mini games and NFT interactions',
    },

    // ---- dapp browser ----
    'dapp.urlEmpty': {'zh': '请输入网址', 'en': 'Enter a URL'},
    'dapp.urlMissingHostHttp': {
      'zh': '网址不完整，缺少域名',
      'en': 'Incomplete URL — missing host',
    },
    'dapp.urlMissingHostHttps': {
      'zh': '网址不完整，缺少域名',
      'en': 'Incomplete URL — missing host',
    },
    'dapp.urlInvalidHost': {'zh': '域名无效：{host}', 'en': 'Invalid host: {host}'},
    'dapp.urlUpgradedToHttps': {
      'zh': '已自动切换到 https 加密连接',
      'en': 'Upgraded to an encrypted https connection',
    },
    'dapp.urlUnsupportedScheme': {
      'zh': '不支持的协议：{scheme}',
      'en': 'Unsupported scheme: {scheme}',
    },
    'dapp.urlInvalidAddress': {'zh': '地址无效：{value}', 'en': 'Invalid address: {value}'},
    'dapp.addressHint': {'zh': '搜索或输入网址', 'en': 'Search or enter URL'},
    'dapp.connectGuideTitle': {'zh': '连接钱包', 'en': 'Connect your wallet'},
    'dapp.connectStep1': {
      'zh': '在目标 dApp 点击「连接钱包」',
      'en': 'Tap “Connect wallet” on the target dApp',
    },
    'dapp.connectStep2': {
      'zh': '确认授权范围，选择要连接的钱包',
      'en': 'Review the permissions and pick the wallet to connect',
    },
    'dapp.connectStep3': {
      'zh': '签名或交易时在下方确认',
      'en': 'Confirm the signature or transaction below',
    },
    'dapp.connectGuideNote': {
      'zh': '连接前请核对域名，避免连到钓鱼站点',
      'en': 'Check the domain before connecting to avoid phishing sites',
    },
    'dapp.verifiedOnlyHint': {
      'zh': '仅显示已认证的 dApp',
      'en': 'Showing verified dApps only',
    },
    'dapp.searchEmpty': {
      'zh': '没有匹配的应用，回车直接用浏览器打开',
      'en': 'No matching apps — press enter to open in browser',
    },
    'dapp.linkCopied': {'zh': '链接已复制', 'en': 'Link copied'},
    'dapp.linkCopiedToBrowser': {
      'zh': '已复制到剪贴板，可在系统浏览器打开',
      'en': 'Copied — open it in your browser',
    },
    'dapp.copyCurrentLink': {'zh': '复制当前链接', 'en': 'Copy current link'},
    'dapp.copyToSystemBrowser': {
      'zh': '复制并在系统浏览器打开',
      'en': 'Copy and open in system browser',
    },
    'dapp.clearCache': {'zh': '清除缓存', 'en': 'Clear cache'},
    'dapp.exitBrowser': {'zh': '退出浏览器', 'en': 'Exit browser'},
    'dapp.cacheCleared': {'zh': '缓存已清除', 'en': 'Cache cleared'},
    'dapp.requestAuth': {'zh': '该网站请求授权访问钱包', 'en': 'This site requests wallet access'},
    'dapp.txExecFailed': {'zh': '交易执行失败', 'en': 'Transaction failed'},
    'dapp.insecureWarning': {
      'zh': '未加密连接（http）· 不要在此页输入助记词、密码或私钥',
      'en': 'Unencrypted (http) — never enter your seed phrase, password or private key here',
    },
    'dapp.pageUnavailable': {'zh': '网页打不开', 'en': 'Page unavailable'},
    'dapp.retryInsecure': {
      'zh': '改用 http 重试（不安全）',
      'en': 'Retry over http (insecure)',
    },
    'dapp.homeTitle': {'zh': '浏览 Sui 生态', 'en': 'Browse the Sui ecosystem'},
    'dapp.homeSubtitle': {
      'zh': '输入网址会自动补全 https，也可以直接搜索',
      'en': 'https is added automatically — or search directly',
    },
    'dapp.popularDapps': {'zh': '常用 dApp', 'en': 'Popular dApps'},
    'dapp.verifiedCount': {'zh': '{count} 个已认证', 'en': '{count} verified'},
    'dapp.verifiedOnlyNote': {
      'zh': '只有「已认证」站点会跳过安全确认，其余域名首次打开会先警告。',
      'en': 'Only verified sites skip the safety prompt; other domains warn you on first visit.',
    },
    'dapp.stopLoading': {'zh': '停止加载', 'en': 'Stop loading'},
    'dapp.errCleartext': {
      'zh': '网站拒绝了不安全的连接，请改用 https。',
      'en': 'The site refused an insecure connection. Try https instead.',
    },
    'dapp.errHostNotFound': {
      'zh': '找不到该域名，请检查网络或地址。',
      'en': 'Host not found. Check your connection or the address.',
    },
    'dapp.errTimeout': {'zh': '连接超时，请稍后再试。', 'en': 'Connection timed out. Try again later.'},
    'dapp.errNoNetwork': {
      'zh': '网络不可用，请检查连接。',
      'en': 'No network available. Check your connection.',
    },
    'dapp.errRefused': {
      'zh': '连接被拒绝，可能是站点拒绝了访问。',
      'en': 'Connection refused — the site may have blocked the request.',
    },
    'dapp.errCert': {
      'zh': '证书校验失败，连接不安全。',
      'en': 'Certificate validation failed — the connection is not secure.',
    },
    'dapp.errNotFound': {'zh': '页面不存在（404）。', 'en': 'Page not found (404).'},
    'dapp.errServer': {
      'zh': '服务器出错，请稍后再试。',
      'en': 'Server error. Please try again later.',
    },
    'dapp.errLoadFailed': {
      'zh': '页面加载失败，请稍后再试。',
      'en': 'Failed to load the page. Please try again later.',
    },
    'dapp.errWithCode': {'zh': '错误代码：{code}', 'en': 'Error code: {code}'},
  };
}

class _AppLocalizationsDelegate extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => AppLocalizations.supportedLocales
      .any((supported) => supported.languageCode == locale.languageCode);

  @override
  Future<AppLocalizations> load(Locale locale) {
    // 同步当前语言，core 层（无 BuildContext）据此取文案。
    // 用 SynchronousFuture 让语言切换在一帧内完成，
    // 避免 core 层与 widget 层出现「一半新一半旧」的语言。
    return SynchronousFuture<AppLocalizations>(AppLocalizations.updateCurrent(locale));
  }

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

extension L10nContext on BuildContext {
  String tr(String key) => AppLocalizations.of(this).t(key);

  /// 带占位符的翻译，`args` 的键对应文案里的 `{name}` 形式的占位符。
  String trArgs(String key, Map<String, String> args) =>
      AppLocalizations.of(this).tArgs(key, args);

  /// 当前界面语言代码（'zh' / 'en'），供纯 Dart 格式化函数做语言切换。
  String get langCode => AppLocalizations.of(this).locale.languageCode;
}

/// Convenience formatter for keys that contain a `{n}` placeholder.
String trN(BuildContext context, String key, int n) =>
    AppLocalizations.of(context).t(key).replaceAll('{n}', '$n');
