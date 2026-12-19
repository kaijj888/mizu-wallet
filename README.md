# Mizu · Sui 自托管钱包

[![License](https://img.shields.io/badge/license-MIT-3b82f6.svg)](LICENSE)
[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Android APK](https://img.shields.io/badge/Android-APK%20download-3DDC84?logo=android&logoColor=white)](https://github.com/kaijj888/mizu-wallet/releases/latest)
[![Version](https://img.shields.io/badge/version-4.9.22-5aa0ff.svg)](https://github.com/kaijj888/mizu-wallet/releases)

**简体中文** · [English](README.en.md)

![Mizu — Sui 自托管钱包](docs/images/hero.png)

**Mizu**（日语「水」，与 Sui 同源）是一个面向 Android / iOS 的**非托管 Sui 钱包**，同时内置**原生区块浏览器**、**Move 合约工坊**、**SuiNS 域名管理**、**Cetus 兑换**和新币板块（打狗，开发中）。

密钥始终留在你自己的设备上；读写链走 Sui 官方 GraphQL / gRPC，行情与成交直接取自链上事件。不接管资产、不保存助记词、不伪造数据。

> Self-custodial Sui wallet with a native explorer and Move contract workshop. Keys never leave your device.

当前版本：**4.9.22**（versionCode 67） · 许可证：[MIT](LICENSE) · 开发者文档：[架构](docs/ARCHITECTURE.zh-CN.md) / [贡献指南](CONTRIBUTING.md)

---

## 目录

- [下载安装](#下载安装)
- [功能状态](#功能状态)
- [界面预览](#界面预览)
- [功能特性](#功能特性)
- [数据来源与外部服务](#数据来源与外部服务)
- [开发者文档](#开发者文档)
- [技术栈](#技术栈)
- [项目结构](#项目结构)
- [关键文件速查](#关键文件速查)
- [快速开始](#快速开始)
- [测试](#测试)
- [安全模型](#安全模型)
- [未完成功能与已知限制](#未完成功能与已知限制)
- [赞助](#赞助)
- [许可证](#许可证)
- [贡献](#贡献)

---

## 下载安装

无需自行编译，直接下载预构建 APK：

**[前往 Releases 下载 APK](https://github.com/kaijj888/mizu-wallet/releases/latest)**

| 文件 | 架构（ABI） | 大小 | 适合谁 |
|---|---|---|---|
| `Mizu-4.9.22-android-arm64-v8a.apk` | arm64-v8a | 29.1 MB | **推荐**：绝大多数近年安卓手机 |
| `Mizu-4.9.22-android-universal.apk` | 全架构（arm64-v8a + armeabi-v7a + x86_64） | 73 MB | 不确定自己设备架构时选它，一个包通吃 |
| `Mizu-4.9.22-android-armeabi-v7a.apk` | armeabi-v7a（32 位） | 27.6 MB | 较老的 32 位安卓设备 |
| `Mizu-4.9.22-android-x86_64.apk` | x86_64 | 30.9 MB | 安卓模拟器 / x86 平板 |

- 包名：`com.mizu.mizu_wallet` · versionName `4.9.22`（universal versionCode 67；ABI 分包由构建工具加架构前缀）
- 签名证书 SHA-256：`7c51af4b0989ad45ac1273d7ad891725fcbe793a07c073a8207764f98e1e4ffd`（四个包使用同一张证书 `CN=Mizu Wallet`）
- 安装方式：允许浏览器/文件管理器「安装未知应用」；首次安装可能出现 Play Protect 的「未知开发者」提示，这是自签名 APK 的正常现象，可先核对上面的证书指纹
- 每个 Release 页面附带对应 APK 的 SHA-256 校验值
- 应用**没有**应用内自动更新；新版本请回到 Releases 下载覆盖安装（同一签名可保留数据）
- 这是自托管钱包：安装后请立刻备份助记词，**不要**向任何人泄露

---

## 功能状态

先回答最实际的问题：**现在能做什么、什么还没做**。

> 真机状态：除**新币板块（打狗）仍在开发中**外，钱包、转账、收款、兑换、SuiNS、多签、区块浏览器、Move 工坊、DApp 浏览器均已由维护者在真机测试，可正常使用。

- ✅ 已实现：可以直接使用
- ⚠️ 部分实现 / 有明确边界
- ❌ 未实现：已明确不提供，或尚未开发

### ✅ 已实现

| 模块 | 现在可以做什么 |
|---|---|
| 钱包管理 | 创建钱包、导入助记词（BIP39 + SLIP-0010 ed25519）、观察地址；多钱包切换；切换或自动上锁时销毁签名器并关闭已打开页面 |
| 签名与解锁 | Android 原生层 Ed25519 签名，私钥不进入 Dart 堆；指纹 / 图案是**解密因子**；安全键盘、敏感剪贴板处理、root / 越狱风险告知 |
| 转账与收款 | SUI 与任意代币转账、扫码识别、收款码；可直接用 SuiNS 域名当收款地址；链上留言（`mizu::note`）；优先费与 gas 估算 |
| 兑换 | 基于 Cetus 池的报价与下单：多池选优、滑点设置、价格影响提示 |
| 资产与行情 | 总资产曲线、代币列表（价格 / 24h 涨跌）、代币详情（简介、行情卡、Cetus 流动池明细）、本地资料缓存（6 小时 TTL） |
| 实时成交 | 订阅 Cetus `SwapEvent`，**8 秒轮询**；打开详情页先回填该池最近 50 笔链上成交 |
| SuiNS 域名 | 域名列表与详情、链上实时报价（读 `PricingConfig`）、解析地址设置、反向解析、主域名、域名转账；注册 / 续费入口（付款跳转官方页） |
| 多签 | 设备内 k-of-n 多签账户创建与多签转账：成员钱包需已在本机导入，可设成员权重与阈值 |
| 区块浏览器 | 最新区块流、全网概览，交易 / 对象 / 地址 / 合约包 / Checkpoint 查询（本项目原生实现，非第三方网页套壳） |
| Move 合约工坊 | 模板起步 → 编译 → 发布 → 调用；内置 Move 编译器（arm64-v8a / armeabi-v7a / x86_64） |
| DApp 浏览器 | 内置 DApp 目录；WebView 注入 Wallet Standard 与旧版 `window.suiWallet`；签名请求区分来源（防 iframe 钓鱼） |
| 网络与体验 | 主网 / 测试网 / 开发网切换、自定义节点与测速；中文 / 英文；深色主题设计系统 |

### ⚠️ 部分实现 / 开发中

| 功能 | 当前边界 |
|---|---|
| **新币板块（打狗 / Launchpad）** | **开发中，未定稿**：列表、详情、简易曲线、最近成交与买卖面板已有草稿，但尚在迭代，不保证可用或数据完整；日常使用请先不依赖这一模块 |
| SuiNS 注册与续费 | 能查链上价格、选年限、查是否可注册；**付款**要跳转 SuiNS 官方页面，应用内不代付 |
| 多签 | 只能在本机完成：需要把达到阈值的成员钱包导入本机后收集签名并发送；**没有**跨设备提案和远程收集签名 |
| 价格图表 | 简易价格曲线（拖动读数、自动降采样）；历史 K 线来自打包行情快照，只有最新成交实时并入，**没有**专业指标与缩放手势 |
| 流动性 / 深度 | 只统计 **Cetus 的 SUI 计价池**，不是全链深度 |
| Move 编译器 | x86 等未内置 ABI 的架构自动退回「结构自检」，不能在机内编译 |
| iOS | 仓库包含 `ios/` 工程，但未经过完整真机验证 |

### ❌ 尚未实现

| 功能 | 说明 |
|---|---|
| 应用内 SuiNS 注册 / 续费付款 | 两阶段 PTB（`init_registration` → `finalize_payment` → `register`）尚未封装，只做报价与跳转 |
| 跨设备多签提案 | 没有链上提案对象、二维码收集签名、异步联合签名流程 |
| 多级子域名（如 `a.b.sui`） | 官方 GraphQL 不解析多级名字，界面会明确提示不支持 |
| 专业 K 线与指标 | MA / EMA / BOLL / VOL / MACD、拖拽缩放未接入当前页面；旧的 `launch_candlestick.dart` 保留但未被页面使用 |
| 历史 K 线自动更新 | 历史数据是打包时的快照 `assets/onchain/markets.json`，不会自动更新 |
| WebSocket 实时推送 | 成交、最新价、新币列表均为 HTTP 轮询（8 秒 / 20 秒），不是逐笔推送 |
| 持有人数 / 市值 / 社交数据 | 没有做：Sui 上缺少可靠统计口径，宁可不显示也不估算 |
| 更多 DEX 与计价池 | 未接入 Bluefin、Turbos 及 USDC 等非 SUI 计价池 |
| 首页代币列表的流动性列 | 未做：列表只展示余额、价格、24h 涨跌；流动池深度在代币详情页 |
| WalletConnect | 未做：DApp 交互仅限内置 WebView（Wallet Standard） |
| 硬件钱包 | 未做：仅软件钱包 |
| 云备份 / 助记词找回 | 不做：非托管设计，不上传、不托管助记词 |
| x86 Move 编译器 | 未提供：`libmovec.so` 仅内置 arm64-v8a / armeabi-v7a / x86_64 |
| 应用内自动更新 | 未提供：通过 GitHub Releases 手动下载新版覆盖安装 |

---

## 界面预览

![界面预览：兑换、区块浏览器、打狗平台（开发中）、DApp 浏览器](docs/images/showcase.png)

> 截图使用示例数据，仅展示界面；实际数值以链上为准。

<p>
<img src="docs/images/suins.png" alt="SuiNS 域名详情" width="270">
<img src="docs/images/token-market.png" alt="代币市场深度（Cetus 流动池）" width="270">
</p>

左：SuiNS 域名详情（解析地址、主域名、转账） · 右：代币详情里的 Cetus 多池市场深度（按储备排序，可展开）

---

## 功能特性

### 钱包与安全
- **创建 / 导入 / 观察**：助记词（BIP39 + SLIP-0010 ed25519）导入、新建钱包、只读观察地址
- **多钱包**：同时管理多个钱包，随时切换；切钱包或自动上锁时销毁签名器并关闭所有已打开的页面
- **原生签名**：私钥在 Android 原生层完成签名，不进入 Dart 堆；平台通道不可用时退回可清零的内存签名器
- **指纹 / 图案解锁**：指纹与图案不是「UI 门禁」，而是**解密密钥**——没有它解不开本地加密的助记词
- **安全加固**：root / 越狱检测（只告知不锁死）、安全键盘、敏感剪贴板处理、明文流量禁用
- **自定义代币与隐藏代币**：按 Coin Type 添加任意 Sui 代币，可隐藏不想看的资产

### 资产与行情
- 资产总览、24h 涨跌、法币折算（跟随全局法币设置）
- 代币详情：简介与元数据、行情卡、**Cetus 流动性池明细**（按储备排序、可展开、干涸池单列）、简易价格曲线
- **实时成交**：订阅 Cetus 池的 `SwapEvent`，最近成交与最新价跟随链上更新（8 秒轮询 + 打开时回填最近 50 笔）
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
- 注册 / 续费**付款**跳转官方页面完成，应用内不代付（见[功能状态](#功能状态)）

### 多签（Multisig）
- **设备内多签**：由已导入本机的成员钱包 Ed25519 公钥按权重合成 k-of-n 多签账户
- 多签转账：按成员收集分签名，凑齐阈值后合成并上链；可调成员权重与阈值
- 不支持跨设备提案 / 远程收集签名

### 新币板块（Launchpad / 打狗）— 开发中
- 新币列表与详情：价格、涨跌、阶段、池子信息（草稿）
- 简易价格曲线、链上最近成交回填与实时增量（草稿）
- 买卖面板（金额、滑点、报价、签名确认）（草稿）
- **状态：开发中，未完成**，见[功能状态](#功能状态)

### 区块浏览器
- 最新区块流（实时）、全网概览（SUI 价格、TPS、交易量）
- 交易 / 对象 / 地址 / 合约包 / Checkpoint 查询与详情

### Move 合约工坊
- 模板起步 → 编译 → 发布 → 调用
- **内置 Move 编译器**（`libmovec.so`，随包分发，离线可用，内置 Sui / MoveStdlib 框架源码）
- 编译器不可用时自动退回结构自检，并给出下一步

### DApp 浏览器
- 内置 DApp 目录，WebView 打开
- 注入 Wallet Standard 钱包接口（兼容旧版 `window.suiWallet`），签名请求区分来源（防 iframe 钓鱼）
- 不支持 WalletConnect 与外部浏览器连接

### 体验
- 深色主题设计系统、中 / 英文双语（`zh` / `en`）
- 支持主网 / 测试网 / 开发网切换；节点测速与自定义节点
- 页面转场只做水平位移，Tab 切换零缩放

---

## 数据来源与外部服务

| 数据 | 来源 | 说明 |
|---|---|---|
| 链上读写 | Sui 官方 GraphQL（`graphql.{mainnet,testnet,devnet}.sui.io`）、gRPC / 全节点 | 可切换网络与自定义节点 |
| Cetus 池子、报价、成交 | Cetus 链上 Pool 对象与 `SwapEvent` | 列表按池子储备排序；下单按活跃流动性；成交 8 秒轮询 |
| SuiNS | SuiNS 链上记录、`PricingConfig`、GraphQL `nameRecord` / `address(name:)` | 解析目标为空时回落到 NFT 持有人 |
| 历史 K 线 / 池子快照 | `assets/onchain/markets.json` | **发布时抓取的快照，非实时** |
| 代币参考价 | Binance、Gate.io、CoinGecko 公共接口 | 只作 USD 参考价，界面按全局法币换算；拿不到时退回链上 SUI 计价 |
| 代币图标、元数据 | 链上 `coinMetadata`、TrustWallet assets、jsDelivr 镜像 | 本地缓存 |
| 法币汇率 | `open.er-api.com`、jsDelivr 的 `currency-api` 两个公开源（任一可达即用） | 断网时退回 SUI 原生计价，不造假汇率 |
| Move 编译器 | 随包 `libmovec.so` | 由 [MystenLabs/sui](https://github.com/MystenLabs/sui) 的 Move 工具链（Apache-2.0）交叉编译 |

第三方组件的许可说明见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。所有外部接口都只读取公开数据，不需要 API Key 或账号。

---

## 开发者文档

| 文档 | 内容 |
|---|---|
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) · [中文版](docs/ARCHITECTURE.zh-CN.md) | 架构总览、模块职责、签名/解锁流程、链上数据流、扩展点 |
| [CONTRIBUTING.md](CONTRIBUTING.md) | 开发环境、构建、测试、代码约定、PR 检查清单 |
| [docs/DEVLOG.md](docs/DEVLOG.md) | 逐版本改动、根因分析与踩坑记录（中文） |
| [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) | 第三方组件与许可 |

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
| 测试 | `flutter_test`（121 个测试文件，840 条用例通过） |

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
│   │   │   launchpad_indicators.dart 等                               # 新币板块（开发中）
│   │   ├── move_compiler.dart / move_lint.dart / contracts.dart       # Move 合约工坊
│   │   ├── multisig.dart            # 设备内多签
│   │   ├── note_module.dart         # 链上留言（mizu::note Move 模块）
│   │   ├── currency.dart / price_notation.dart / slippage.dart        # 法币与价格显示
│   │   ├── tx_intent.dart / tx_kinds.dart / gas_estimate.dart /
│   │   │   priority_fee.dart                                          # 交易与 gas
│   │   └── onchain/                 # 链上数据层
│   │       ├── market_snapshot.dart     # 打包的 DEX 行情快照
│   │       ├── dex_market_repository.dart  # 行情仓储
│   │       └── live_swap_feed.dart      # Cetus SwapEvent 实时成交流（轮询）
│   ├── screens/                     # 页面（钱包、发送、收款、兑换、域名、多签、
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
├── ios/                             # iOS 工程（未经充分验证）
├── test/                            # 121 个测试文件 / 840 条用例
├── tool/                            # 开发与校验脚本
│   ├── live_probe.dart              # 主网真机探针
│   ├── preview/                     # 预览出图脚本（含 readme_shots_preview.dart）
│   ├── gen_readme_images.py         # README 头图 / 展示墙 / 赞助图生成
│   ├── probe/ / signer_vectors/     # 链上与签名向量校验
│   ├── release.sh / build_apk_by_abi.sh / build_movec.sh
│   └── gen_brand.py 等
├── docs/
│   ├── ARCHITECTURE.md / ARCHITECTURE.zh-CN.md  # 架构文档（英文 / 中文）
│   ├── DEVLOG.md                    # 开发日志（中文）
│   └── images/                      # README 配图（hero / showcase / sponsor 等）
├── .github/                         # Issue / PR 模板
├── README.md / README.en.md         # 中文 / 英文说明
├── CONTRIBUTING.md                  # 贡献指南
├── THIRD_PARTY_NOTICES.md           # 第三方组件与许可说明
├── pubspec.yaml                     # 依赖与版本（当前 4.9.22+67）
├── analysis_options.yaml
└── LICENSE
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
| 新币（打狗）详情（开发中） | `lib/core/launchpad_*.dart`、`lib/screens/launch_detail_screen.dart` |
| Move 合约工坊 | `lib/core/move_compiler.dart`、`lib/screens/contract_*.dart` |
| 区块浏览器 | `lib/screens/explorer_screen.dart`、`detail_screen.dart` |
| 链上留言 | `lib/core/note_module.dart` |
| 多签 | `lib/core/multisig.dart`、`lib/screens/multisig_screen.dart` |
| DApp 注入 | `lib/core/dapps.dart`、`lib/screens/dapp_screen.dart` |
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

# 全量测试（121 个文件 / 840 条通过）——不访问外网
flutter test

# 主网真实探针（需要网络，会真实请求 Sui 主网）
flutter test tool/live_probe.dart
```

> 截图 golden 用例默认跳过，仅在 `flutter test --update-goldens` 时运行。

测试覆盖：钱包加密与签名、SuiNS 定价、Cetus 池解析与实时成交流、行情快照、图表几何（头像轮廓与品牌 logo 逐点比对）、界面布局（含 320dp + 1.3x 字号不溢出）、性能回归等。

`tool/preview/` 下是预览出图脚本（`flutter test tool/preview/xxx.dart --update-goldens`）；`tool/preview/readme_shots_preview.dart` 生成 README 截图；`tool/gen_readme_images.py` 合成头图与赞助图。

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

详细的签名与解密流程见 [docs/ARCHITECTURE.zh-CN.md](docs/ARCHITECTURE.zh-CN.md)。

---

## 未完成功能与已知限制

完整的「已实现 / 部分实现 / 未实现」清单见前面的[功能状态](#功能状态)。这里补充使用边界与原因：

- **新币板块（打狗）开发中**：相关页面与数据逻辑仍在迭代，可能不完整或变动，不属于当前可依赖的功能
- **SuiNS 付款**：应用只做链上报价、年限与可注册性检查；注册 / 续费付款需跳转 SuiNS 官方页面
- **多级子域名**（如 `a.b.sui`）无解析支持，界面会明确提示
- **多签是设备内多签**：成员钱包必须都已导入本机才能收集签名，不支持跨设备提案
- **图表**：历史 K 线来自打包快照，跨版本不会自动更新；实时成交只并入曲线尾部；不提供 MA / BOLL / MACD 指标或拖拽缩放
- **实时性是轮询**：成交与最新价每 8 秒轮询一次，新币列表每 20 秒一次，不是 WebSocket 推送
- **持有人数、市值、社交数据**：Sui 上没有可靠口径，不显示、不估算
- **流动性统计**只覆盖 Cetus 的 SUI 交易对，Bluefin / Turbos / USDC 计价池未接入
- **第三方接口依赖**：参考价、图标、汇率来自公开接口；不可用时退回链上 SUI 原生计价或显示「暂无报价」，不伪造数据
- **Move 编译器**：仅随包分发 arm64-v8a / armeabi-v7a / x86_64，其余架构自动退回结构自检
- **iOS**：工程目录保留，但尚未经过完整验证，可能需要自行补齐平台配置
- **发布方式**：通过 GitHub Releases 手动下载 APK，无应用内自动更新；仓库不含签名密钥，自建请使用自己的 keystore
- 本仓库不提供任何投资建议或收益承诺

---

## 赞助

如果 Mizu 对你有帮助，欢迎通过 **Sui 主网（SUI）** 赞助：

![赞助 Mizu / Sponsor Mizu](docs/images/sponsor.png)

地址（可复制）：

<h3><code>0x243b9802c44cd41024dfa3082e72681e9736d7b4338de9890d78d1aabdbae1a3</code></h3>

```text
0x243b9802c44cd41024dfa3082e72681e9736d7b4338de9890d78d1aabdbae1a3
```

- 网络：**Sui Mainnet**
- 币种：**仅 SUI**
- 上方二维码内容与地址完全一致（生成脚本自带解码校验）
- 转账前请再次核对地址（链上转账不可撤销）；请勿发送其他网络或其他币种的资产

---

## 许可证

本项目基于 [MIT License](LICENSE) 开源。第三方组件与商标归各自所有者，详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

---

## 贡献

欢迎提交 Issue 和 Pull Request，参与前请阅读 [CONTRIBUTING.md](CONTRIBUTING.md)：

1. Fork 本仓库并创建分支
2. 修改后运行 `flutter analyze` 与 `flutter test`，确保全部通过
3. 提交 PR 并说明改动目的与验证方式

安全相关问题请勿直接在公开 Issue 中披露利用细节；可先通过私下渠道联系维护者。
