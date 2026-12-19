# 架构说明

Mizu 是 Flutter（Dart）应用，加一层很薄的 Android 原生签名。所有链上访问、行情与交易构造都在 `lib/core/` 的纯 Dart 代码里；页面只负责渲染状态并调用 `WalletController` 或核心服务。

> 本文对应 **4.9.22** 的代码。新币板块（打狗 / Launchpad）仍在开发中，见 [功能状态](../README.md#功能状态)。

## 1. 分层

```mermaid
flowchart TD
  subgraph UI["界面层（lib/screens、lib/widgets、lib/theme、lib/l10n）"]
    Screens[20+ 个页面]
    Widgets[通用组件与图表]
  end

  subgraph STATE["状态层（lib/state）"]
    WC[WalletController<br/>钱包 · 当前地址 · 网络 · 锁定状态]
  end

  subgraph CORE["核心逻辑（lib/core）— 纯 Dart，不依赖 Widget"]
    Signer[signer.dart<br/>原生签名 / 内存兜底]
    Vault[secure_wallet.dart<br/>biometric_vault · pattern_lock]
    Tx[tx_intent · tx_kinds · gas_estimate · priority_fee]
    Swap[cetus_pools · cetus_swap · swap_quotes · slippage]
    NS[suins · suins_domain · suins_pricing]
    Mkt[price_history · price_service · token_meta_service · profile_cache]
    LP[launchpad_*（开发中）]
    Tools[move_compiler · move_lint · contracts · multisig · note_module]
  end

  subgraph DATA["链上与数据（lib/core/onchain、lib/core/sui_api.dart）"]
    API[SuiApi<br/>GraphQL · gRPC · 节点池]
    DEX[DexMarketRepository<br/>打包的 markets.json 快照]
    Live[LiveSwapHub<br/>Cetus SwapEvent 轮询]
    Meta[coinMetadata / 代币图标]
  end

  subgraph NATIVE["Android 原生"]
    Main[MainActivity.kt<br/>MethodChannel]
    KeySigner[SuiKeySigner.java<br/>Ed25519，种子可清零]
    Store[Android Keystore / 安全存储]
  end

  Screens --> WC
  Screens --> CORE
  Widgets --> Screens
  WC --> Signer
  WC --> Vault
  Vault --> Store
  Signer --> Main --> KeySigner
  Tx --> API
  Swap --> API
  NS --> API
  Mkt --> API
  Mkt --> Live
  Mkt --> DEX
  LP --> Live
  LP --> API
  Tools --> API
```

- `lib/core/` 刻意不依赖 Widget，方便用纯 Dart + MockClient 做单元测试
- `lib/state/wallet_controller.dart` 是钱包列表、当前地址、网络与锁定状态的唯一来源
- `lib/l10n/` 有三张文案表（`app_localizations.dart`、`strings_extra.dart`、`strings_launchpad.dart`）。**新增文案必须同时加到 `zh` 和 `en`**，漏 key 会把 key 原文直接显示在界面上

## 2. 钱包生命周期与签名

1. **创建 / 导入**：助记词经 BIP39 + SLIP-0010（ed25519）派生 Sui 账户；助记词由 `secure_wallet.dart` 加密保存。指纹 / 图案是解开本地加密材料的**密钥因子**（`biometric_vault.dart`、`pattern_lock.dart`），不是单纯的界面开关
2. **会话**：`WalletController` 持有当前钱包与签名器。切换钱包或上锁会销毁签名器：原生种子清零，Dart 侧签名器回到锁定状态，已打开页面全部关闭
3. **签名**：交易先抽象为意图（`tx_intent.dart` / `tx_kinds.dart`），由 `gas_estimate.dart` / `priority_fee.dart` 估算费用，再通过 `MainActivity.kt` 的平台通道交给原生 `SuiKeySigner` 签名。私钥不进入 Dart 堆；平台通道不可用时（如测试环境）退回可清零的内存 Ed25519 签名器
4. **提交**：`SuiApi` 执行已签名交易并返回 digest；失败时展示节点返回的原因

```mermaid
sequenceDiagram
  participant UI as 页面
  participant WC as WalletController
  participant Core as tx_intent / gas_estimate
  participant S as signer.dart
  participant N as MainActivity.kt + SuiKeySigner.java
  participant API as SuiApi (GraphQL/gRPC)

  UI->>Core: 构造交易意图（类型、币种、金额、gas）
  Core->>WC: 需要签名
  WC->>S: sign(bytes)
  alt 原生通道可用
    S->>N: MethodChannel 签名
    N-->>S: 签名字节
  else 兜底
    S->>S: 可清零内存签名器
  end
  S-->>WC: 签名
  WC->>API: executeTransaction(已签名交易)
  API-->>UI: digest / 失败原因
```

## 3. 链上访问（`lib/core/sui_api.dart`）

- 统一封装 Sui GraphQL 与 gRPC / 全节点调用，带节点池与按网络自定义节点（`mainnet` / `testnet` / `devnet`）
- 网络切换在 `WalletController` 中校验并持久化
- 测试通过 `SuiApi.instance.clientForTest = MockClient(...)` 注入响应（夹具在 `test/sui_fixtures.dart`），生产代码不依赖测试夹具
- 区块浏览器页面（`explorer_screen.dart`、`detail_screen.dart`、`address_screen.dart`、`checkpoint_screen.dart`）直接走 `SuiApi`，是原生 UI，不是 WebView 套壳

## 4. 行情、缓存与实时成交

| 职责 | 文件 | 行为 |
|---|---|---|
| 打包行情快照 | `onchain/market_snapshot.dart`、`assets/onchain/markets.json` | 历史 K 线、池子指标和初始新币列表；构建时抓取，**非实时** |
| 行情仓储 | `onchain/dex_market_repository.dart` | 向新币板块与行情组件提供快照数据；测试夹具在 `launchpad_demo_data.dart` |
| 实时成交 | `onchain/live_swap_feed.dart`（`LiveSwapHub`） | 登记 Cetus 池子，每 **8 秒**轮询 `SwapEvent` 并提供按池子的流；打开详情页时用 GraphQL `transactions(last: 50, filter: {affectedObject: pool})` 回填最近成交 |
| 代币参考价 | `price_service.dart` | Binance / Gate.io / CoinGecko 公开接口给出 USD 参考价与 24h 涨跌；拿不到时退回链上 SUI 计价 |
| 代币资料 | `token_meta_service.dart` | 链上 `coinMetadata`、TrustWallet assets、jsDelivr 图标镜像 |
| 资料缓存 | `profile_cache.dart`（`ProfileCache`） | SharedPreferences 落盘，6 小时 TTL，最多 80 条，支持先显示旧数据再刷新 |
| 法币汇率 | `currency.dart` | `open.er-api.com` 与 jsDelivr `currency-api`，哪个可达用哪个 |

详情页（`screens/asset_detail_screen.dart`）先用缓存渲染，刷新时显示骨架/进度卡，并把实时成交并入打包 K 线的尾部。图表组件 `widgets/price_chart.dart` 是轻量自绘曲线，带自动降采样与拖动读数。

## 5. 兑换与 Cetus 池

- `cetus_pools.dart` 按 Coin Type 查询 Cetus Pool 对象（`allFor(coinType)`）。这里故意保留两套排序口径：
  - **列表展示**按 `reserveSui` 降序（人看着合理）
  - **下单路由**按活跃 `liquidity` 取最大，并跳过已干涸的池子（`isEmpty`）
- `cetus_swap.dart` / `swap_quotes.dart` 构造兑换 PTB，滑点来自 `swap_settings.dart` / `slippage.dart`，并给出价格影响提示
- 目前只接入 Cetus 的 SUI 计价池；要加别的 DEX，需要实现同样的报价/构交易接口并扩展池子注册表

## 6. SuiNS

- `suins.dart` / `suins_domain.dart` 通过 SuiNS GraphQL（`nameRecord`、`address(name:)`）解析域名；解析地址为空时回落到 NFT 持有人
- `suins_pricing.dart` 读取链上 `PricingConfig` 对象（缓存 10 分钟），按域名长度返回年费与状态（`available` / `reclaimable` / `taken` / `unsupported` / `invalid`）
- 注册 / 续费页面（`domain_register_screen.dart`、`domains_screen.dart`）显示实时报价并跳转 SuiNS 官方页面完成付款；**应用内付款未实现**
- 多级域名（`a.b.sui`）明确提示不支持

## 7. 多签、链上留言与 Move 工坊

- **多签**（`multisig.dart`）：由本机已导入成员钱包的 Ed25519 公钥按权重合成 k-of-n 多签账户；转账时在本机收集分签名，凑够阈值后合成并发送。不是链上提案系统
- **链上留言**（`note_module.dart`）：发布并调用 `mizu::note` Move 模块，把留言记成交易事件；首次使用时自动发布模块
- **Move 工坊**：
  - `move_compiler.dart` 从应用的 native library 目录加载随包 `libmovec.so`，校验 ABI，并用 `assets/move/` 里的框架源码编译
  - 可用性用枚举表示（`MoveCompilerAvailability`：ready / unsupported / archUnsupported / failed）；不支持的架构退回结构自检（`move_lint.dart`）
  - `screens/contract_screen.dart`、`contract_editor.dart`、`contract_detail.dart` 覆盖 模板 → 编译 → 发布 → 调用，发布 gas 按真实 publish 交易估算
  - 编译器由 `tool/build_movec.sh` 构建（上游：MystenLabs/sui 的 `move-cli`，Apache-2.0；32 位补丁在 `tool/patch_move_32bit.py`）

## 8. DApp 浏览器

- `dapps.dart` 保存内置 DApp 目录并生成注入脚本
- `screens/dapp_screen.dart` 承载 WebView，注册 `MizuBridge` JS 通道，并注入：
  - Wallet Standard 钱包（`wallet-standard:register-wallet`、`standard:connect`、`standard:disconnect`、`sui:signAndExecuteTransaction`、`sui:signTransaction`、`sui:signPersonalMessage`）
  - 旧版全局对象 `window.mizuWallet` 与 `window.suiWallet`
- 签名请求先校验来源再弹出确认，防止 iframe 钓鱼；不支持 WalletConnect 与外部浏览器

## 9. 测试与验证工具

- `test/` 下 **121 个测试文件 / 840 条用例通过**，`flutter test` 全程离线（HTTP 通过 `clientForTest` 注入 mock）
- 重点护栏：钱包加密与签名、SuiNS 定价、Cetus 池解析与排序、`LiveSwapHub` 轮询与回填、行情快照、图表几何（`test/avatar_outline_test.dart` 按品牌 logo 采样比对头像轮廓）、320dp + 1.3× 字号布局不溢出、性能回归
- 截图脚本在 `tool/preview/`，默认跳过，需加 `--update-goldens`；`readme_shots_preview.dart` 用真实深色主题和真实字体渲染 README 截图
- 主网真机探针：`tool/live_probe.dart`、`tool/probe/`，会真实请求 Sui 主网，手动运行
- `tool/gen_readme_images.py` 合成 README 头图 / 展示墙 / 赞助图，并校验赞助二维码解码结果等于 README 里的地址

## 10. 常见扩展点

| 想做什么 | 从哪里入手 |
|---|---|
| 加一个参考价来源 | `lib/core/price_service.dart` + 用 `MockClient` 写测试 |
| 加一个链上查询 | `lib/core/sui_api.dart`（并在 `test/sui_fixtures.dart` 加夹具） |
| 加一个页面 | `lib/screens/`，再从 `home_shell.dart` 或所属页面跳转 |
| 加界面文案 | `lib/l10n/` 对应表，`zh` 和 `en` 都要加 |
| 改主题变量 | `lib/theme/` |
| 改新币板块数据源 | `lib/core/onchain/dex_market_repository.dart`、`lib/core/launchpad_*.dart` |
| 出安装包 | `tool/build_apk_by_abi.sh` / `tool/release.sh`，再挂到 GitHub Release |

## 11. 当前已知缺口

以 README 的[未完成功能与已知限制](../README.md#未完成功能与已知限制)为准：新币板块开发中、SuiNS 应用内付款、跨设备多签、专业 K 线指标、DEX 覆盖不全、轮询而非 WebSocket、iOS 未验证等。
