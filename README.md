# Mizu · Sui 自托管钱包

**Mizu**（日语「水」，与 Sui 同源）是一个面向 Android / iOS 的**非托管 Sui 钱包**，同时内置**原生区块浏览器**、**Move 合约工坊**、**SuiNS 域名管理**、**Cetus 兑换**和**新币行情（打狗）**。

密钥始终留在你自己的设备上；读写链走 Sui 官方 GraphQL / gRPC，行情与成交直接取自链上事件。不接管资产、不保存助记词、不伪造数据。

> Self-custodial Sui wallet with a native explorer and Move contract workshop. Keys never leave your device.

---

## 目录

- [功能特性](#功能特性)
- [技术栈](#技术栈)
- [项目结构](#项目结构)
- [关键文件速查](#关键文件速查)
- [快速开始](#快速开始)
- [测试](#测试)
- [安全模型](#安全模型)
- [已知限制](#已知限制)
- [免责声明](#免责声明)
- [赞助](#赞助)
- [许可证](#许可证)
- [贡献](#贡献)

---

## 功能特性

### 钱包与安全
- **创建 / 导入 / 观察**：助记词（BIP39 + SLIP-0010 ed25519）导入、新建钱包、只读观察地址
- **多钱包**：同时管理多个钱包，随时切换；切钱包或自动上锁时销毁签名器并关闭所有已打开的页面
- **原生签名**：私钥在 Android 原生层完成签名，不进入 Dart 堆；平台通道不可用时退回可清零的内存签名器
- **指纹 / 图案解锁**：指纹与图案不是"UI 门禁"，而是**解密密钥**——没有它解不开本地加密的助记词
- **安全加固**：root / 越狱检测（只告知不锁死）、安全键盘、敏感剪贴板处理、明文流量禁用
- **自定义代币与隐藏代币**：按 Coin Type 添加任意 Sui 代币，可隐藏不想看的资产

### 资产与行情
- 资产总览、24h 涨跌、法币折算（跟随全局法币设置）
- 代币详情：简介与元数据、行情卡、**Cetus 流动性池明细**（按储备排序、可展开、干涸池单列）、K 线 / 简易价格曲线
- **实时成交**：订阅 Cetus 池的 `SwapEvent`，最近成交与最新价跟随链上更新
- 本地资料缓存（`ProfileCache`，6 小时 TTL），二次打开秒开

### 转账与收款
- SUI 与任意代币转账、扫码识别、收款二维码
- **SuiNS 域名解析**：可直接把域名当收款地址
- **链上留言**：通过 `mizu::note` 模块把留言作为交易事件写上链（首次使用自动发布模块）
- 优先费与 gas 估算、交易确认与失败原因提示

### 兑换（Swap）
- 基于 Cetus 池子的兑换报价与下单
- 聚合多池选择最优深度、滑点设置、价格影响提示

### SuiNS 域名
- 域名列表与详情、**链上实时报价**（读取 `PricingConfig`，3 位 / 4 位 / 5+ 位不同年费）、注册与续费入口
- 域名转账、解析地址设置、反向解析与主域名

### 多签（Multisig）
- 创建多签钱包、发起提案、联合签名与执行

### 新币板块（Launchpad / 打狗）
- 新币列表与详情：价格、涨跌、阶段、池子信息
- 简易价格曲线（与资产详情同款交互）、**链上最近成交**回填与实时增量
- 买卖面板（金额、滑点、报价、签名确认）

### 区块浏览器
- 最新区块流（实时）、全网概览（SUI 价格、TPS、交易量）
- 交易 / 对象 / 地址 / 合约包 / Checkpoint 查询与详情

### Move 合约工坊
- 模板起步 → 编译 → 发布 → 调用
- **内置 Move 编译器**（`libmovec.so`，arm64 随包分发，离线可用，内置 Sui / MoveStdlib 框架源码）
- 编译器不可用时自动退回结构自检，并给出下一步

### DApp 浏览器
- 内置认证 DApp 目录，WebView 打开
- 钱包注入与签名请求来源区分（防 iframe 钓鱼）

### 体验
- 深色主题设计系统、中 / 英文双语（`zh` / `en`）
- 支持主网 / 测试网 / 开发网切换；节点测速与自定义节点
- 页面转场只做水平位移，Tab 切换零缩放

---

## 技术栈

| 类别 | 选型 |
|---|---|
| 框架 | Flutter（Dart SDK `>=3.10.0 <4.0.0`） |
| Sui SDK | `sui_dart`（GraphQL / gRPC / 密码学） |
| 本地存储 | `flutter_secure_storage`、`shared_preferences` |
| 生物识别 | `local_auth` |
| 网络 | `http` |
| 扫码 / 二维码 | `mobile_scanner`、`qr_flutter` |
| 浏览器 | `webview_flutter`、`url_launcher` |
| 密码学 | `crypto`、`pointycastle`、`bip39_plus` |
| 测试 | `flutter_test`（121 个测试文件，840 条通过） |

---

## 项目结构

```text
mizu/
├── lib/                             # 应用源码（约 116 个 Dart 文件）
│   ├── main.dart                    # 入口：崩溃日志、强制竖屏、加载配置
│   ├── app.dart                     # 根 Widget：引导 / 解锁 / 主页三态切换
│   ├── state/
│   │   └── wallet_controller.dart   # 钱包状态机：钱包列表、锁定、网络、资产
│   ├── core/                        # 纯逻辑与链上交互（不依赖 Widget）
│   │   ├── sui_api.dart             # Sui GraphQL / gRPC 客户端与节点池
│   │   ├── signer.dart              # 签名抽象：原生签名 / 内存兜底
│   │   ├── secure_wallet.dart       # 钱包加密存储与解锁
│   │   ├── biometric.dart / biometric_vault.dart / pattern_lock.dart  # 指纹 / 图案解密
│   │   ├── suins.dart / suins_domain.dart / suins_pricing.dart        # SuiNS 解析与定价
│   │   ├── cetus_pools.dart / cetus_swap.dart / swap_quotes.dart /
│   │   │   swap_settings.dart / slippage.dart                         # 兑换与滑点
│   │   ├── price_history.dart / price_service.dart / onchain_price.dart  # 行情与 K 线
│   │   ├── token_meta_service.dart / token_profile.dart /
│   │   │   profile_cache.dart / coin_inspect.dart                     # 代币资料与缓存
│   │   ├── launchpad_models.dart / launchpad_repository.dart /
│   │   │   launchpad_quote.dart / launchpad_pricing.dart /
│   │   │   launchpad_indicators.dart 等                               # 新币板块数据与指标
│   │   ├── move_compiler.dart / move_lint.dart / contracts.dart       # Move 合约工坊
│   │   ├── multisig.dart            # 多签
│   │   ├── note_module.dart         # 链上留言（mizu::note Move 模块）
│   │   ├── currency.dart / price_notation.dart / slippage.dart        # 法币与价格显示
│   │   ├── tx_intent.dart / tx_kinds.dart / gas_estimate.dart /
│   │   │   priority_fee.dart                                          # 交易与 gas
│   │   └── onchain/                 # 链上数据层
│   │       ├── market_snapshot.dart     # 打包的 DEX 行情快照
│   │       ├── dex_market_repository.dart  # 行情仓储
│   │       └── live_swap_feed.dart      # Cetus SwapEvent 实时成交流
│   ├── screens/                     # 页面（首屏、发送、收款、兑换、域名、多签、
│   │                                #   浏览器、合约工坊、DApp、设置等 20+ 页面）
│   ├── widgets/                     # 通用组件与图表
│   │   ├── common.dart / sheets.dart / motion.dart / liquid_tabs.dart
│   │   ├── price_chart.dart         # 简易价格曲线（拖动读数、降采样）
│   │   ├── token_info_cards.dart    # 代币行情与流动池卡片
│   │   ├── launch_simple_chart.dart # 新币页价格曲线
│   │   ├── launch_candlestick.dart  # 专业 K 线（保留，页面暂未使用）
│   │   └── wallet_avatar.dart       # 品牌水滴头像
│   ├── l10n/                        # 中英文文案表
│   │   ├── app_localizations.dart
│   │   ├── strings_extra.dart
│   │   └── strings_launchpad.dart
│   └── theme/                       # 设计系统（颜色、字体、间距、动效）
├── assets/
│   ├── app_icon.png / app_icon_foreground.png / brand/   # 图标与品牌素材
│   ├── coins/                       # 代币图标
│   ├── fonts/                       # 下标数字子集字体
│   ├── move/                        # 内置 Move 编译器使用的框架源码
│   └── onchain/markets.json         # DEX 行情快照（历史 K 线与池子）
├── android/                         # Android 工程
│   ├── app/src/main/kotlin/.../MainActivity.kt   # 平台通道：签名、指纹、Keystore
│   ├── app/src/main/java/.../SuiKeySigner.java   # 原生 Ed25519 签名器（种子可清零）
│   ├── app/src/main/jniLibs/<abi>/libmovec.so    # 内置 Move 编译器（约 71MB）
│   └── app/build.gradle.kts         # 签名配置（缺 key 时 fail-closed）
├── ios/                             # iOS 工程（未经充分验证，见「已知限制」）
├── test/                            # 121 个测试文件 / 840 条用例
├── tool/                            # 开发与校验脚本
│   ├── live_probe.dart              # 主网真机探针
│   ├── preview/                     # 预览出图脚本与 golden
│   ├── probe/ / signer_vectors/     # 链上与签名向量校验
│   ├── release.sh / build_apk_by_abi.sh / build_movec.sh
│   └── gen_brand.py 等
├── docs/DEVLOG.md                   # 开发日志：逐版本改动、根因与踩坑记录
├── Mizu_任务模板.md                  # 内部迭代模板（开发辅助，可忽略）
├── pubspec.yaml                     # 依赖与版本（当前 4.9.22+67）
├── analysis_options.yaml
├── LICENSE
└── README.md
```

---

## 关键文件速查

| 想改什么 | 看这里 |
|---|---|
| 应用入口与启动流程 | `lib/main.dart`、`lib/app.dart` |
| 钱包状态、锁定、切换网络 | `lib/state/wallet_controller.dart` |
| 链上读写（GraphQL / gRPC、节点） | `lib/core/sui_api.dart` |
| 交易签名 | `lib/core/signer.dart`、`android/.../SuiKeySigner.java`、`MainActivity.kt` |
| 指纹 / 图案解密 | `lib/core/biometric_vault.dart`、`pattern_lock.dart`、`lib/screens/pattern_setup_page.dart` |
| 助记词加密与钱包存储 | `lib/core/secure_wallet.dart` |
| SuiNS 域名与报价 | `lib/core/suins*.dart`、`lib/screens/domains_screen.dart`、`domain_register_screen.dart` |
| 兑换与 Cetus 池 | `lib/core/cetus_pools.dart`、`cetus_swap.dart`、`lib/screens/swap_screen.dart` |
| 代币详情与实时成交 | `lib/screens/asset_detail_screen.dart`、`lib/core/onchain/live_swap_feed.dart` |
| 图表 | `lib/widgets/price_chart.dart`、`launch_simple_chart.dart` |
| 新币（打狗）详情 | `lib/core/launchpad_*.dart`、`lib/screens/launch_detail_screen.dart` |
| Move 合约工坊 | `lib/core/move_compiler.dart`、`lib/screens/contract_*.dart` |
| 区块浏览器 | `lib/screens/explorer_screen.dart`、`detail_screen.dart` |
| 链上留言 | `lib/core/note_module.dart` |
| 多签 | `lib/core/multisig.dart`、`lib/screens/multisig_screen.dart` |
| 多语言文案 | `lib/l10n/` |
| 设计系统 | `lib/theme/` |
| 版本改动与踩坑记录 | `docs/DEVLOG.md` |

---

## 快速开始

### 环境要求

- Flutter SDK（含 Dart `>= 3.10.0`）
- Android SDK（compileSdk 36）与 JDK 17
- 主要面向 **Android**；iOS 工程在仓库中，但需自行配置并验证

### 拉取依赖并运行

```bash
flutter pub get
flutter run
```

### 打包 Release APK

仓库**不包含** release 签名密钥。需要先在本机生成自己的 keystore：

```bash
keytool -genkey -v -keystore mizu-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias mizu
```

然后在 `android/key.properties` 写入（该文件已被 `.gitignore` 忽略）：

```properties
storePassword=你的store密码
keyPassword=你的key密码
keyAlias=mizu
storeFile=/绝对路径/mizu-release.jks
```

之后构建：

```bash
flutter build apk --release
# 或按 ABI 分包（仓库自带 libmovec.so 较大，推荐）：
flutter build apk --release --split-per-abi
```

> 缺少 keystore 时构建会明确失败（fail-closed），不会偷偷回退到 debug 签名。
> 签名密钥、`android/key.properties`、`android/local.properties` 都不要提交到仓库。

仓库根目录的 `android/local.properties` 是本机路径配置，已被忽略，请按自己的 Flutter / Android SDK 路径生成（`flutter pub get` 或 `flutter run` 会自动处理）。

---

## 测试

```bash
# 静态检查
flutter analyze

# 全量测试（121 个文件 / 840 条通过，28 条按环境跳过）——不访问外网
flutter test

# 主网真实探针（需要网络，会真实请求 Sui 主网）
flutter test tool/live_probe.dart
```

测试覆盖：钱包加密与签名、SuiNS 定价、Cetus 池解析与实时成交流、行情快照、图表几何（头像轮廓与品牌 logo 逐点比对）、界面布局（含 320dp + 1.3x 字号不溢出）、性能回归等。

`tool/preview/` 下是预览出图脚本（`flutter test tool/preview/xxx.dart --update-goldens`）；`tool/probe/` 下是针对主网的验证脚本。

---

## 安全模型

- **非托管**：助记词 / 私钥只存在设备本地（加密存储），不会上传任何服务器
- **原生签名**：私钥在原生层使用，Dart 侧只拿到签名结果；解锁 / 切钱包 / 上锁时销毁签名器
- **指纹 / 图案是解密因子**：本地加密的密钥材料需要生物识别或图案派生的密钥才能解开，不是简单的界面开关
- **明文流量禁用**：Android 侧禁止 cleartext 请求
- **剪贴板**：敏感内容（助记词、私钥）复制后自动清理
- **DApp 签名请求区分来源**，防止 iframe 钓鱼
- **root / 越狱检测**：只做风险告知，不锁死应用

> 任何钱包软件都无法防御已完全控制你设备的人。请从官方渠道下载安装包，并妥善备份助记词。

---

## 已知限制

- **应用内域名付款注册未实现**：SuiNS 注册 / 续费页给出链上实时报价并跳转官方页面完成付款
- **多级子域名**（如 `a.b.sui`）暂无解析支持，界面会明确提示
- **持有人数、市值、社交数据**：Sui 上没有可靠口径，不显示、不估算
- **流动性统计**只覆盖 Cetus 的 SUI 交易对，Bluefin / Turbos / USDC 计价池未接入
- **历史 K 线**来自打包行情快照，跨版本不会自动更新；实时成交会并入曲线尾部
- **Move 编译器**仅随包分发部分 ABI（见 `android/app/src/main/jniLibs/`），其余架构自动退回结构自检
- **iOS** 工程目录保留，但尚未经过完整验证，可能需要自行补齐平台配置
- 本仓库不提供任何投资建议或收益承诺

---

## 免责声明

本项目是**开源自托管钱包软件**，按「现状」提供，不附带任何明示或暗示的担保。

- 你对自己的助记词、私钥和链上资产负全部责任；请勿向任何人泄露助记词或私钥
- 使用测试网 / 开发网时不要导入主网主力资产
- 新币、兑换、域名等链上操作均有风险，请自行研究并确认交易内容后再签名
- 本项目不是投资、法律或税务建议

---

## 赞助

如果 Mizu 对你有帮助，可以通过 **Sui 主网（SUI）** 赞助：

```text
0x243b9802c44cd41024dfa3082e72681e9736d7b4338de9890d78d1aabdbae1a3
```

- 网络：**Sui Mainnet**
- 币种：**仅 SUI**
- 转账前请再次核对地址（链上转账不可撤销）；请勿发送其他网络或其他币种的资产

---

## 许可证

本项目基于 [MIT License](LICENSE) 开源。

---

## 贡献

欢迎提交 Issue 和 Pull Request：

1. Fork 本仓库并创建分支
2. 修改后运行 `flutter analyze` 与 `flutter test`，确保全部通过
3. 提交 PR 并说明改动目的与验证方式

安全相关问题请勿直接在公开 Issue 中披露利用细节；可先通过私下渠道联系维护者。
