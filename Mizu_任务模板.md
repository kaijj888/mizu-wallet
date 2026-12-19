# Mizu · Sui 钱包 — 任务模板（v4.8.2，与代码一一对应）

> 本文件是「SuiWallet_任务模板.md」的**第九版**，与 `lib/` 下的实际代码逐条对应。
>
> **v4.8.0 整理说明**：此前多轮由不同模型接力，出现过「后轮推翻前轮却未标注」的混乱。
> 本次整理立两条纪律：**历史验收记录不改写**（§14–§27 原样保留）；
> **被后轮取代的条目，在原节顶部加横幅指明接替者**（目前仅 §27 有横幅）。
> 当前轮次见 §28；当前产物见文末「构建与产物（v4.8.0 · 当前）」。
>
> **版本沿革**
>
> | 版本 | 主要内容 |
> |---|---|
> | v4.2 | Java/Termux/SQLCipher 方案换 Flutter；DApp 目录扩到 25 条；重画品牌 Logo |
> | v4.3 | 区块浏览器四段节点；合约工坊链上发布；图标重做为卡通脸 |
> | v4.4 | 区块详情页可点；链上直兑；涨跌色可配置；扫一扫 |
> | v4.4.1 | 扫一扫移到顶栏最右；区块浏览器顶部高度压缩到 ≤100px |
> | v4.4.2 | `extractNativeLibs=true`；三架构带 `libmovec.so`；区块显示全部交易；GraphQL 字段用 introspection 核对 |
> | **v4.5** | **总资产走势图 / 隐藏代币 / 交易详情分区 / gas 预算阶梯与口径修正** |
> | **v4.6** | **底栏由 4 Tab 改 5 Tab（新增「打狗」Launchpad），区块浏览器移出底栏；地址规范化工具 `sui_address.dart`；节点干跑与快捷金额/滑点** |
> | **v4.7 / v4.7.1 / v4.7.2** | **打狗平台真实化：官方包血缘判定、链上探测、真实报价、协议费率集中化、三态安全校验；地址溢出修复；草稿整份 JSON 落盘** |
> | **v4.8.0** | **打狗页真数据化：GeckoTerminal（Sui 热门池 + OHLCV）+ Sui GraphQL（持仓抽样 / 池子成交 / 元数据），列表页「平台发射 / 真实行情」双数据源；图表重做（删右侧拖轴手柄、GMGN 下标价格 `0.0₄4`、指标按全量序列计算）；兑换页滑点三模式直出；详情页 OKX 分区（图表 / 基础信息 / 流动性 / 动态 + 底部驻扎买卖条 + 半屏下单 + 安全校验折叠）** |
>
> v4.4.2 及之前的验收项原文保留在 §14–§19（历史记录不改写）；
> §20–§28 是 v4.5 之后逐轮追加的验收项，**只增不改**；被推翻处在该节顶部标注。

---

## 0. 一句话目标

做一个**安全、可离线自托管、功能完整的 Sui 钱包 App**（品牌名 **Mizu**），
同一套 Dart 代码同时支持 **Android 与 iOS**：

- **底部五个 Tab（悬浮胶囊导航）**：钱包 / 兑换 / **打狗（Launchpad）** / 应用 / 设置。
  区块浏览器是钱包自带工具，**不再占底栏 Tab**，移到「应用」页顶部与「连接钱包」并列。
- 能创建 / 导入多钱包、观察钱包、查看资产与 NFT、链上转账（含批量与留言）、**聚合兑换 Swap**、
  **多签**、原生链上搜索与浏览、内置 DApp 浏览器、节点测速与自动切换、用户加熵、导出助记词、
  **纯黑 / 纯白主题**、**中英多语言**、**打狗平台（发币）**。
- 私钥与助记词全程本地加密、不联网；链上数据接入 Sui 官方 GraphQL / gRPC，不依赖第三方区块站。

---

## 1. 工程环境与硬性参数

| 项 | 值 |
|---|---|
| 应用名 / 品牌 | Mizu（中文名「水」） |
| 包名 / applicationId | `com.mizu.mizu_wallet` |
| 技术栈 | Flutter 3.47.9 · Dart 3.13.7（跨平台，一套代码跑双端） |
| 构建栈 | AGP 9.1.0 · Kotlin 2.4.0 · Gradle 9.3.1 · JDK 17 |
| minSdk | 24（Android 7.0） |
| targetSdk / compileSdk | 36（Android 16） |
| 版本号 | versionName `4.8.0` / versionCode `35` |
| iOS | 15+ |
| 主题 | Material 3 · 纯黑 / 纯白双主题 + Sui 蓝点缀，自绘界面，无原生蓝色按钮 |
| 底部导航 | 悬浮胶囊，椭圆切换动画（钱包 / 兑换 / 打狗 / 应用 / 设置） |
| 联网权限 | 仅 `INTERNET`，全程 HTTPS |
| 多语言 | 简体中文（zh）+ English（en），可扩展 |
| 链上数据源 | Sui 官方 GraphQL（读）/ gRPC（签名广播） |
| 行情源 | Binance 全量 ticker + Gate.io 全量 ticker（并行）· CoinGecko 仅作补充 · 链上 DEX 报价兜底 · **打狗真实行情（v4.8.0）：GeckoTerminal Sui 热门池 + OHLCV；Sui GraphQL 持仓抽样 / 池子成交 / 元数据** |
| 计价货币 | 全局 11 种法币（USD/CNY/EUR/GBP/JPY/KRW/HKD/SGD/AUD/CAD/TWD），设置页切换 |
| DApp 目录 | 25 条（`lib/core/dapps.dart`），名称与域名不重复 |

**交付物**：可安装的签名 APK + 完整源码 + README + 本任务模板。

---

## 2. 必须满足的体验要点

1. **杜绝白屏**：每个页面都有内容态 / 加载态 / 错误态（含重试）/ 空状态。
2. **GraphQL 健壮性**：根级查询 + 内联片段，错误收敛为中文短句，不抛原始 GraphQL 报错。
3. **图标**：品牌水滴吉祥物图标（深墨蓝底 + 亮蓝渐变水滴 + 大眼 + 微笑 + 顶部高光，可爱高级感）。
4. **按钮反馈**：统一主题 `primary` 色 + 按压缩放反馈，不使用原生蓝色按钮。
5. **不伪造**（v4.7 起的总原则）：没跑的检查标「未执行」而不是绿勾；没部署的链上包标「离线预览」而不是「实时」。
   数据源必须在 UI 上如实分层，丢弃了多少条链上事件也要说清楚。

---

## 3. 架构分层（服务 iOS 移植）

- **core/**：纯 Dart，无任何平台 import —— 数据模型、格式化、密码学（熵工厂 + AES-GCM）、
  GraphQL 客户端、行情服务、安全存储封装。**打狗平台（Launchpad）整块也在这里**。
- **state/**：`WalletController`（ChangeNotifier 状态机：`onboarding / locked / ready`，
  主题、语言、网络、多钱包、转账、涨跌色）。
- **theme / widgets / screens/**：UI 层，原生 Widget 渲染。
- **l10n/**：多语言资源，三层兜底：主表 → `strings_extra.dart` → `strings_launchpad.dart`。

> 同一套 Dart 在 Android 与 iOS 上直接复用，无需重写核心逻辑。

---

## 4. 安全模型

1. **支付密码 + AES-GCM**：PBKDF2-HMAC-SHA256 **210,000 轮**（`core/secure_wallet.dart`），
   每钱包独立随机 16B salt，派生 32B 密钥，AES-256-GCM（12B 随机 IV，128bit tag），
   AEAD 附加数据固定为 `suiro-wallet-v1`。
2. **多钱包独立加密**：地址索引存 `SharedPreferences`（key `suiro_wallet_index_v1`），
   密文存 `flutter_secure_storage`（key `suiro_wallet_v1_<address>`）。
3. **平台保护**：`flutter_secure_storage`（Android Keystore / iOS Keychain）再保护。
4. **防截屏**：密码 / 助记词 / 创建导入页设置 `FLAG_SECURE`，离开后清除。
   由自实现原生 MethodChannel（`core/secure_flag.dart` + `MainActivity.kt`）实现。
5. **随机性**：系统 CSPRNG + 用户触摸熵 + 二次系统随机数，经 SHA-512 混合生成 BIP-39 熵。
6. **私钥永不联网**：节点请求仅含公开查询与已签名交易。
7. **转账强制确认**：预览 → 确认（接收方 / 金额 / Gas / 总扣款）+ 支付密码 → 本地 Ed25519 签名 → 广播。
8. **签名算法**：Ed25519，SLIP-10 全硬化路径 `44'/784'/0'/0'/0'`。
9. **失败节流**（`core/attempt_guard.dart`）：连续失败 5 次锁 30s，之后每多错 3 次再加 30s，上限 5 分钟；
   计数与截止时间持久化，杀进程重启仍生效。
10. **打狗平台 fail-closed**（v4.7 起）：未配置官方 core 包 → 一笔真实交易都签不出去。

---

## 5. 节点管理

- 官方节点 + 自定义 GraphQL 节点（HTTPS 校验），内置不可删。
- 测速显示 ms，单次超时 3.5s；自动选最快健康节点，失败回退官方节点。
- **故障转移链**（`core/sui_api.dart`）：选中节点 → 官方节点 → 内置公共节点 → 自定义节点。
- 手动模式锁定节点；配置存 `SharedPreferences`，与加密钱包存储严格分离。
- 全部异步，UI 线程无网络操作。

---

## 6. 钱包创建与「用户加熵」

欢迎页 → 创建 / 导入 / 观察 → 选 12/24 词 → **熵收集页（自由滑动）** → 设置支付密码（两次确认）
→ 备份助记词 → 校验 3 个词 → 进入主页。

- 熵进度 0–100%，达标才可继续；触摸坐标 / 时间戳 / 增量被采集并混入 SHA-512。
- 助记词按序号展示，安全复制提示风险；页面 FLAG_SECURE。

---

## 7. 页面规格

`lib/screens/` 共 27 个文件 / 28842 行（v4.8.0 实测）。

| 页面 | 文件 | 说明 |
|---|---|---|
| HomeShell | `home_shell.dart` | 底栏容器，`IndexedStack` 保持 5 个 Tab 的页面状态 |
| Onboard | `onboarding_screen.dart` | 创建 / 导入 / 观察，含熵收集、密码、备份、校验 |
| Unlock | `unlock_screen.dart` | 应用内安全键盘 + 指纹 / 面容 / 图案解锁（观察钱包直接进入） |
| Wallet | `wallet_screen.dart` | Hero 总资产（法币 + 24h 加权涨跌）、收款 / 转账 / 兑换 / 合约四动作、代币列表、最近活动、NFT 网格、**总资产走势图（默认收起，可展开 1天/1周/1月/1年/全部）** |
| WalletsSheet | `wallets_sheet.dart` | 多钱包切换 / 重命名 / 滑动删除 / 三道防线删除 |
| AssetDetail | `asset_detail_screen.dart` | 代币精度 / Coin Type / USD 价格 / 24h 涨跌 / 7 日价格折线 / 相关交易 |
| TokenDetail | `token_detail_screen.dart` | 代币维度详情，Coin Type 用 `CopyableText` 短显示 |
| HiddenTokens | `hidden_tokens_screen.dart` | 隐藏代币管理（恢复显示 / 继续隐藏） |
| Receive | `receive_screen.dart` | 本地二维码 + 地址复制 |
| Send | `send_screen.dart` | 单笔 / 批量转账、转账留言、确认弹窗、安全键盘、本地签名、广播、成功回执 |
| Scan | `scan_screen.dart` | 扫一扫：扫到地址进转账页并自动填入、扫到网址进 DApp 浏览器、其它内容一键复制 |
| Swap | `swap_screen.dart` | 聚合最优报价、滑点、Gas 预估、**链上直兑（提供方列表第一项）**、经聚合器执行、内置交易记录 |
| Activity | `activity_screen.dart` | 本地址流水、筛选、游标分页、静默刷新 |
| Multisig | `multisig_screen.dart` | 创建 k-of-n 多签、多签账户列表、成员签名合成上链 |
| Explorer | `explorer_screen.dart` | 搜索、统计网格、倒序区块流、交易流、12s 增量轮询、**顶部 ≤100px + 抽屉展开详细指标** |
| DApp | `dapp_screen.dart` | **顶部放区块浏览器入口与「连接钱包」**，下面是 25 条认证目录、三步引导、真 WebView 浏览器 |
| Address | `address_screen.dart` | 任意地址主页：资产 / NFT / 交易三 Tab、可复制地址、二维码、公开可分享 |
| Contract | `contract_screen.dart` / `contract_detail.dart` / `contract_editor.dart` | 合约工坊：Move 模板生成源码 → 编译 → 发布到链上 → 我的合约 → 按函数签名生成参数表单调用 |
| Detail | `detail_screen.dart` | 交易（Gas 明细 + 余额变动 + 留言 + 指令清单）/ Checkpoint / 地址 / 对象 |
| Node | `node_screen.dart` | 节点测速 / 自动切换 / 自定义节点 |
| Settings | `settings_screen.dart` | 网络、主题、语言、计价货币、节点、安全、备份、删除钱包 |
| **Launchpad 列表** | `launchpad_screen.dart` | 打狗首页：**「平台发射 / 真实行情」双数据源切换**（离线仓库默认真实行情，选择落盘）、20s 静默轮询 + 下拉刷新、搜索、排序、加载/错误/空四态 |
| **Launchpad 创建** | `launch_create_screen.dart` | 发币表单，**整份配置按 JSON 落盘草稿**，逐字段回填 |
| **Launchpad 详情** | `launch_detail_screen.dart` | 顶层四分类**图表 / 基础信息 / 流动性 / 动态**；图表下子标签**我的持仓 / 持币地址 / 盈利地址 / 交易活动**；底部驻扎买卖条 + 半屏下单弹层（买卖分段滑块、**安全校验默认折叠**）；价格⇄市值切换；**三态安全校验** |

---

## 8. 原生 Sui 链上浏览器（非 WebView）

- **入口**：应用页顶部（不再占底栏 Tab），与「连接钱包」并列。
- 统一搜索框：64 位 hex → 地址 / 对象；Base58 digest → 交易；纯数字 → Checkpoint。
- 网络统计：Checkpoint / Epoch / 参考 Gas / 累计交易 / 实时 TPS / 出块速度。
- 列表游标分页 + 触底增量加载；**分页必须显式写 `first:`**（GraphQL 默认页大小 20）。
- 全部字段 null 保护；owner 等易漂移字段用内联片段。
- 窄屏护栏：320 / 360 / 412dp 三档断言 `takeException() == null`。

---

## 9. UI / 视觉规范

- 简约现代，大字号大留白：主余额 36sp，页面标题 20–22sp，卡片圆角 20–30dp，主按钮 52–58dp。
- 悬浮胶囊底部导航，椭圆滑动切换动画，高度 64px。
- 浅色 / 深色两套完整调色板，即时生效。
- 每个页面必备四态。

配色（深色主基调）：ink `07111F`，card `0E1C2B`，mint `72F1D1`，blue `7BA7FF`，
danger `FF7D8A`，warning `FFC876`；浅色 bg `F3F6FA`。

**地址显示规范**：所有地址一律 `shortSuiAddress(...)` 短显示（`0x123456…abcdef`，head 6 / tail 4），
复制按钮里存的仍是**完整地址**。

---

## 10. 关键常量

- `1 SUI = 1,000,000,000 MIST`。
- **Gas 净口径**（`core/gas_estimate.dart`）：`net = computationCost + storageCost − storageRebate`。
  旧版写死的「转账固定 2,000,000 MIST」**不可靠** —— 真实 Cetus swap 净成本约 3,733,784 MIST。
  现在用实测 P90：拉最近 8 个 checkpoint × `transactions(first: 20)` ≈ 640 笔，按交易特征指纹分组取 p90，
  样本不足 3 笔时退化为全体 p90。
- 链上 gas 硬约束：最小 2000 MIST，最大 50 SUI。
- 派生路径 `44'/784'/0'/0'/0'`（Ed25519）。

---

## 11. 依赖清单（真实使用）

| 依赖 | 用途 |
|---|---|
| flutter / flutter_localizations | UI + 本地化 |
| sui_dart | Sui Ed25519 / SLIP-10 / BCS / gRPC 签名广播 |
| bip39_plus | BIP-39 助记词 |
| pointycastle | PBKDF2 + AES-GCM |
| crypto | SHA-256 / SHA-512 |
| http | GraphQL 与行情请求 |
| flutter_secure_storage | Keystore / Keychain 钱包容器 |
| shared_preferences | 偏好、节点配置、余额缓存、转账留言、Launchpad 草稿/配置 |
| qr_flutter | 本地二维码 |
| intl | 数字 / 时间格式化 |
| local_auth | 指纹 / 面容解锁 |
| webview_flutter | 内置 DApp 浏览器（真 WebView） |
| url_launcher | 外部跳转 |
| mobile_scanner | 扫一扫 |
| flutter_launcher_icons | 图标生成（dev） |

> 防截屏由自实现原生 MethodChannel（`core/secure_flag.dart` + `MainActivity.kt`）实现，
> 已移除与 AGP 9 不兼容的 `flutter_windowmanager`。

---

## 12. 验收标准（Definition of Done）

1. 源码零编译错误，`flutter analyze` 无 error，`flutter test` 全部通过。
2. `flutter build apk --release` 产出可安装 APK。
3. 链上查询（资产 / 流水 / 交易 / 概览 / 对象）用真实 GraphQL 验证通过。
4. 节点管理能测速、自动切换、添加 / 删除自定义节点。
5. 钱包创建含用户加熵；助记词本地加密、不联网；敏感页防截屏；转账有完整确认。
6. 每个页面四态齐全，无白屏；不使用原生蓝按钮。
7. 中英多语言可即时切换；浅色 / 深色主题正常。
8. 包名 / SDK 版本 / 权限与 §1 一致。
9. **打狗平台**：未配置官方 core 包时 fail-closed；已配置时链上事件、Registry、报价、安全校验全部走真实链上数据。
10. **真实行情（v4.8.0）**：数据源失败显示错误态并保留旧数据；真实行情币禁用发射台交易并如实提示走「兑换」；持币地址抽样超 100 显示 `100+`；DEX 事件解析不了的记录丢弃不伪造。

---

## 13. 禁止事项

- 禁止上传 / 联网发送私钥、助记词或其可还原数据。
- 禁止在 UI 线程执行网络 / 加密等阻塞操作。
- 禁止用 WebView 加载第三方区块站冒充原生浏览器。
- 禁止返回半成品 / 碎片化建议；做不到的项明确列出原因与影响。
- 禁止多链；只做 Sui。
- 禁止删除 / 覆盖用户文件或钱包数据。
- **禁止把「没跑」画成「跑过」**：安全检查三态必须如实区分通过 / 未通过 / **未执行**；
  离线预览数据必须显式标注，禁止冒充链上实时。
- **禁止真实行情模式下伪造数据（v4.8.0）**：拉不到就是拉不到（错误态 / 空态 / 保留旧数据），
  禁止用演示数据顶包；盈利地址这类拿不到的数据源**不展示也不编造**。

---

## 14. v4.2 增量验收项

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| G1 | 桌面图标与页面 Logo 是同一颗卡通水滴（有眼、腮红、微笑） | 装机查看 + `assets/brand/logo.png` |
| G2 | `python3 tool/gen_brand.py` 可一键重出全部品牌资源 | 命令行 |
| G3 | 钱包页头部、设置页当前钱包卡片都显示专属头像 | 人工 |
| G4 | 两个不同地址的头像长得不一样，同一地址每次都一样 | `v42_ui_test.dart` |
| H1 | 主网内置节点全部实测可用，且分「官方直连 / 公共网关」两段 | `v42_test.dart` + 节点页测速 |
| H2 | 兑换提供方有 4 个，且每个都是真实报价 | 兑换页输入数量 → 选提供方 |
| H3 | 拿不到报价的提供方置灰并写明原因，不会让用户点了才发现 | 断网后打开提供方列表 |
| H4 | 报价里能看到交易路径、预估网络费、价格影响 | 兑换页报价卡 |
| I1 | 合约工坊首页有「写自己的合约」入口 | 人工 |
| I2 | 自由编辑器能编译并发布，拿到 Package ID | 人工：写计数器 → 编译 → 发布 |
| I3 | 模板详情页编译成功后能直接「发布到链上」 | 人工 |
| I4 | 发布前能改 gas 预算 | 人工 |
| J1 | DApp 目录 ≥ 25 条，名称与域名不重复 | `v42_test.dart` |
| K1 | `flutter analyze` 零问题、`flutter test` 115 个全绿 | 命令行 |

## 15. v4.1 增量验收项

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| A1 | 图案设置画完第二遍，出现转圈时标题变为「正在安全保存」 | 人工：进入设置 → 图案解锁 → 连画两遍 |
| A2 | 转圈期间按系统返回键不离开页面，弹出「正在安全保存…」 | 人工：保存瞬间连按返回 |
| A3 | 图案画错时轨迹变红并停留约 0.7s 抖动后淡出 | 人工：解锁页故意画错 |
| A4 | 图案哈希为 `v2$30000$盐$哈希` 格式，旧 v1 首次解锁后升级 | 单元测试 + 首启日志 |
| A5 | 连续错 5 次进入 30s 冷却，杀进程重启仍冷却 | 人工 + `AttemptGuard` 单测 |
| B1 | 资产详情 / 代币详情 / 首页迷你线都能出走势 | 人工：断网时显示上次缓存而非空白 |
| B2 | 走势切换 1时/1天/1周/1月/1年不闪白 | 人工 |
| B3 | 拖动曲线出现十字线与价格气泡 | 人工 |
| C1 | `flutter test test/adaptation_test.dart` 20 个用例全绿 | 命令行 |
| D1 | 助记词复制后 60s 剪贴板被清空 | 人工：复制 → 等 60s → 粘贴 |
| D2 | 云备份 / 换机迁移均不含钱包密文 | 检查 `data_extraction_rules.xml` |
| E1 | 桌面图标为深墨蓝底 + 蓝色水滴 | 装机查看 |
| F1 | 合约页「检查」能对内置 4 个模板全部通过 | `test/move_lint_test.dart` 6 个用例 |

## 16. v4.3 增量验收项

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| A1 | 合约工坊首页显示「Move 编译器已就绪」状态条 | 人工：钱包 → 合约工坊，看顶部状态条 |
| A2 | 32 位设备不再提示「当前 CPU 没有内置编译器」 | 装机：armeabi-v7a 包内含 libmovec.so |
| A3 | 编译器状态不可用时显示**具体原因**而非笼统文案 | 人工：卸载 assets/move 后启动 |
| B1 | 桌面图标为「圆角方底 + 白色卡通脸 + 大眼 + 微笑」 | 装机查看，与皮皮虾/QQ 同类观感 |
| B2 | 图标主体几何居中，不偏上 | 装机查看 + `tool/gen_brand.py` 复算 |
| B3 | 48px 缩略仍可辨识为一张脸 | `tool/gen_brand.py` 输出预览 |
| C1 | 节点页分四段：官方直连 / 公共网关 / 需 API Key / 自定义 | 人工：设置 → 节点 |
| C2 | 需 Key 的服务商可点「注册」直接跳官网 | 人工：点任一需 Key 条目 |
| C3 | 切换到国际网关时不再 403（请求带 User-Agent） | `flutter test` + 实际请求 |
| D1 | 切到英文后界面**无中文残留** | 人工：设置 → 语言 English，逐页翻 |
| D2 | 异常提示也走 i18n（core 层错误码 + UI 层翻译） | 人工：断网后触发请求失败 |
| E1 | App 内深色背景只有一套，不出现色阶断层 | 逐页对比背景色 |
| E2 | 浅色主题下代码编辑器用浅色底 | 人工：合约编辑器 + 浅色主题 |
| F1 | 模板详情页编译成功后出现「发布到链上」主按钮 | 人工：选模板 → 编译 |
| F2 | 发布后显示 Package ID，可复制、可跳浏览器核验 | 人工：发布一次 |
| F3 | 钱包页顶部能直接进合约工坊（不再只有底部小按钮） | 人工：首页 |
| F4 | 模板库含 multisig / vault / staking / escrow / message_board | 人工：工坊模板列表 |
| G1 | 钱包头像由地址哈希决定，各钱包互不相同 | 人工：钱包管理页 |
| G2 | 钱包名自动加 1/2/3 后缀且全局不重复 | 人工：连续建 3 个钱包 |
| G3 | 每个钱包显示总余额（含观察/多签） | 人工：钱包管理页 |
| H1 | 区块浏览器最新块在左，横竖可切换 | 人工：浏览器页 |
| H2 | 指标卡有红绿与 24h 增量箭头 | 人工：浏览器页 |
| I1 | 地址详情 NFT 有「按合集/按全部」开关 | 人工：地址详情 |
| I2 | 交易支持时间与金额区间筛选 | 人工：地址详情 |
| I3 | 代币可点进详情页 | 人工：地址详情 |
| J1 | DApp 地址栏自动补 http，右下角按钮可改址且足够大 | 人工：浏览器 |
| J2 | 首页按钮回到无网址空白页（同 Chrome） | 人工：浏览器 |
| K1 | `flutter analyze` 零问题、`flutter test` 全部通过 | 命令行 |
| L1 | 三个 ABI 包各自带对应 libmovec.so | `unzip -l` 检查 |

## 17. v4.4 增量验收项

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| A1 | 点区块能进详情页（此前完全无反应） | 人工：浏览器 → 点任意区块 |
| A2 | 区块详情含父块摘要 / 内容摘要 / 制品摘要，且每项可复制 | 人工 |
| A3 | 区块详情含验证者与签名列表（名称 / 质押量 / 已签名徽标） | 人工 |
| A4 | Epoch 时间线有进度条与剩余时间 | 人工 |
| A5 | 首页显示当前链高度与出块速度（秒/块），数值真实 | 人工 + 真实节点比对 |
| A6 | 区块列表横排/竖排都显示交易数、区块大小、签名验证者数 | 人工 |
| B1 | 兑换页「确认兑换」直接走链上，不跳网页 | 人工：兑换 → 确认 → 签名 → 上链 |
| B2 | 滑点保护值确实作为 minAmountOut 传给链上 | 代码审查 + dryRun |
| B3 | 多签钱包下兑换被正确拦截并提示去多签页 | 人工 |
| B4 | 链上直兑是提供方列表**第一项**，且标注「链上可成交」 | 人工 |
| B5 | 报价来自节点 `simulateTransaction` dry-run 的 balanceChanges，非本地公式 | `VERIFY_SWAP=1 flutter test` |
| B6 | 滑点保护两条路径都验证：正常通过 / 不足时整笔 abort | `VERIFY_SWAP=1 flutter test`（min=999999999 用例） |
| B7 | 返佣对象自动选 `ref_fee_rate=0` 的，不多付手续费 | 同上，断言 partner.refFeeRate == 0 |
| B8 | 兑换成功后余额实时刷新，不必手动下拉 | 人工 |
| C1 | 设置 → 外观 → 行情配色可切换，全 App 涨跌色同步 | 人工：切换后看资产/行情/兑换 |
| C2 | 切成绿涨红跌后，错误提示仍是红、成功仍是绿 | 人工 |
| C3 | 设置在重启后仍然生效 | 人工：杀进程重开 |
| D1 | 钱包页右上角有扫一扫 | 人工 |
| D2 | 扫到地址直接进转账页并自动填入地址 | 人工 |
| D3 | 扫到网址直接进 DApp 浏览器 | 人工 |
| D4 | 扫到其它内容可一键复制 | 人工 |
| E1 | 合约工坊模板卡片用单色图标，不再是彩色 emoji 图片 | 人工 |
| E2 | 「合约」与「合约工坊」两个入口指向同一页面 | 人工 |
| F1 | 交易详情含「指令清单」，按链上原始顺序列出 MoveCall / SplitCoins / TransferObjects | 人工：看一笔转账 |
| G1 | 切到英文后界面无 key 裸露、无中文残留 | 人工：逐页翻 |
| H1 | `flutter analyze` 零问题、`flutter test` 148 个全绿 | 命令行 |
| I1 | arm64-v8a APK 内含 `libmovec.so`，架构真机可编译 | 人工：麒麟 / 骁龙 / 天玑 / iPhone |
| I2 | x86_64 APK 内含 `libmovec.so`，模拟器可编译 | 人工：Android Studio 模拟器 |

## 18. v4.4 链上直兑实现约束（代码级）

| 约束 | 取值 | 理由 |
|---|---|---|
| swap 入口 | `0xf023e3b3f684fc037a990e5f67e55aa5dfc3eb586916582f670a97e78fca464e::cetus::swap_a2b` / `swap_b2a` | 旧 `0x3a5aa90f::router::swap` 主网最后调用 2024-11 且状态 FAILURE，已废弃 |
| 函数签名 | `swap_a2b<Ty0,Ty1>(config:&GlobalConfig, pool:&mut Pool<Ty0,Ty1>, partner:&mut Partner, coin:Coin<Ty0>, clock:&Clock, ctx): Coin<Ty1>` | **只返回 1 个值**；无 `amount` 参数（数量=输入 coin 面额） |
| typeArguments 顺序 | 必须与池子 `Pool<A,B>` 同序 | 不能按「输入币在前」重排，否则 `TypeMismatch` |
| GlobalConfig | `0xdaa46292632c3c4d8f31f23ea0f9b36a28ff3677e9684980e4438403a67a3d8f`，initialSharedVersion **1574190** | shared 对象必须用 `initialSharedVersion`，用当前 `version` 报 `TypeMismatch` |
| Clock | `0x6`，initialSharedVersion **1** | — |
| Partner | 必传；优先 `ref_fee_rate = 0` | 少付手续费 |
| 池子发现 | `objects(filter:{type:"…::pool::Pool<USDC,SUI>"})` | 聚合器 `path[].id` **不是链上对象 id**，multiGetObjects 查出来是 null |
| 滑点保护 | `0x2::coin::split(&mut Coin<T>, minAmountOut)`，切不动 `abort code 2` | 链上强制「到手不足即拒收」，不依赖前端 |
| 尾款处理 | `tx.transferObjects([output, guard], addr)` | 否则链上 `UnusedValueWithoutDrop` |
| public_transfer | typeArgument 必须是 `0x2::coin::Coin<T>` 而非 `T` | 否则 `VMVerificationOrDeserializationError` |
| 报价来源 | `grpc.simulateTransaction` + `TransactionIncludeOptions(effects:true, balanceChanges:true)` | dry-run 读 `balanceChanges` 得净增量，是链上真值 |

## 19. v4.4.1 / v4.4.2 验收项（用户实测反馈驱动）

用户反馈原文：「扫描按钮不应该在右边吗？」「区块浏览器都被你搞崩了」
「我的麒麟990 的处理器什么什么的用不了啊当前设备未随包啥的了」
「钱包上面的二维码和旁边那个选择网络的，怎么跑中间了」
「之前让你修复的头像你没有修复啊…logo 也很丑，重新做吧」
「合约工坊怎么有2个，删掉第三个不行吗？」
「区块浏览器里面的那些内容还是显示拿不到数据啊」
「每个区块的那些最新块你确定里面只有20笔交易吗？」

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| J1 | 钱包页扫一扫按钮在顶栏**最右侧** | 护栏：`home_shell_test.dart` 断言「Mainnet」文字右边界 < 扫一扫左边界 |
| J2 | 区块浏览器打开后**首屏就能看到区块** | 护栏：`explorer_screen_test.dart` 断言「最新区块」`dy < 视口高 × 72%` |
| J3 | 区块浏览器顶部高度 ≤ 100px | 代码：`_statusStrip` 替代「价格卡 + 四宫格 + 链状态卡」三块 |
| J4 | 四宫格指标与价格卡收进可展开抽屉 | 人工：点「详细指标」能展开/收起 |
| J5 | 区块详情页顶部区块高度**不溢出屏幕** | 护栏：360/320/412dp 三档断言 `takeException() == null` |
| J6 | 区块浏览器窄屏不溢出 | 护栏：360/320/412dp 三档断言 `takeException() == null` |
| J7 | 每条新护栏都做过**反向验证** | 手工：退回旧代码后测试必须报红 |
| J8 | 新增 i18n key 双语齐全 | 护栏：`explorer.showDetails` / `explorer.hideDetails` zh/en 都有 |
| K0 | **APK 的 extractNativeLibs=true**（最关键） | `aapt2 dump xmltree --file AndroidManifest.xml <apk> \| grep extractNativeLibs` → `=true` |
| K1 | **32 位设备能内置 Move 编译器** | 装 armeabi-v7a 包 → 「内置编译器已就绪」；`lib/armeabi-v7a/libmovec.so` 存在且为 ELF32 |
| K2 | 三种架构都带编译器 | `unzip -Z1 <apk> \| grep -qx lib/<abi>/libmovec.so` |
| K3 | 交易详情页能正常加载 | 打开一笔交易 → 不再报 `Field "amounts" ... must have a selection` |
| K4 | 区块浏览器「拿不到数据」消失 | 打开区块浏览器 + 区块详情 → 内容正常渲染 |
| K5 | 每个区块显示**全部**交易 | 实测某区块 29 笔 → 页面应显示 29 而不是 20 |
| K6 | 顶栏扫码和网络标识贴右边缘 | 护栏：右边距 < 40dp |
| K7 | 钱包头像身体不跑出画布 | `test/shots/avatars.png` 九宫格目视 |
| K8 | 头像各维度随机 | 同上：9 个种子外观互不相同 |
| K9 | Logo 重做为「水滴精灵」 | `assets/brand/logo.png` 目视：深蓝身体 + 白肚皮 + 大眼 |
| K10 | 钱包页合约工坊入口唯一 | 护栏：`Icons.code_rounded` 不存在，`Icons.construction_rounded` 唯一 |
| K11 | 合约工坊页面无重复入口 | 目视：hero 按钮 + 模板库 + 我的合约，无第三个重复入口 |
| K12 | 全部 GraphQL 查询可用 | `python3 tool/verify_graphql.py` → 19/19 PASS |
| K13 | 构建配置护栏 | `flutter test test/build_config_test.dart` → 5 条全过 |

### 本轮固化的工程纪律

1. **GraphQL 字段必须靠 introspection 核对，不能凭记忆写**。
   两个致命 bug（`on Result` 应为 `on TxResult`、变量塞在字符串字面量里）都是「看起来对但 schema 里不存在」。
2. **分页一定要显式写 `first:`**。GraphQL 默认页大小是 20，不写就静默截断。
3. **Row 里「左自适应 + 右贴边」要用 `Expanded`，不要用 `Flexible`**。
4. **Canvas 里的路径坐标一律用 `w/2` `h/2`，绝不能写字面量**。
5. **32 位不是「架构不支持」，先查清楚是不是只有一行 `compile_error!` 守着**。
6. **「设备未随包分发」先查 APK 的 extractNativeLibs**。这是打包配置问题，不是设备问题。

---

## 20. v4.5 验收项（资产页与 Gas 口径）

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| A1 | 钱包页总资产区块**默认收起**，右侧有迷你曲线和「展开」入口 | `portfolio_chart_test.dart` |
| A2 | 展开后出现「我的总资产走势」标题与 1天/1周/1月/1年/全部 五个周期 | `portfolio_chart_test.dart` |
| A3 | 展开后的周期选择会落盘，收起后依然保留 | `portfolio_chart_test.dart` |
| A4 | 总资产区块任何时刻都有明确状态，不留白 | `portfolio_chart_test.dart` |
| A5 | 总资产读数按当前计价货币显示，余额收敛到两位小数 | `portfolio_chart_test.dart` |
| A6 | **隐藏的代币不计入总资产** | `portfolio_chart_test.dart` |
| B1 | 隐藏代币可恢复显示 / 继续隐藏，动作链路完整 | `hidden_tokens_recovery_test.dart`、`token_hide_action_test.dart` |
| B2 | 自定义代币可见性正确（不因未知类型被误隐藏） | `custom_token_visible_test.dart` |
| C1 | 交易详情含分区（指令清单 / 转账双方 / 对象洞察） | `tx_detail_sections_test.dart`、`tx_object_insight_test.dart`、`tx_transfer_parties_test.dart` |
| C2 | 兑换签名链路完整 | `swap_signing_flow_test.dart` |
| D1 | **Gas 预算阶梯**（gas_budget_ladder / fine / rule / e2e 四组）全部通过 | `flutter test` |
| D2 | Gas 估算口径 = `computation + storage − storage_rebate`，不返回负数 | `gas_estimate_test.dart` |
| D3 | 固定写死的 2,000,000 MIST 预算已被实测 P90 取代 | 代码审查 `core/gas_estimate.dart` |

## 21. v4.6 验收项（底栏重构与打狗平台落地）

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| A1 | 底栏为 **5 个入口**：钱包 / 兑换 / **打狗** / 应用 / 设置 | `home_shell_test.dart` |
| A2 | 区块浏览器**不再是底栏 Tab**，入口移到应用页顶部 | 代码审查 `floating_nav.dart` + `dapp_screen.dart` |
| A3 | 第三个 Tab 的文案是「打狗 / Launch」 | `strings_launchpad.dart` 的 `nav.launchpad` |
| B1 | 打狗平台有独立列表页与安全策略 | `launchpad_screen_test.dart`、`launchpad_security_test.dart` |
| B2 | 打狗定价与曲线口径独立成模块 | `launchpad_pricing_test.dart` |
| B3 | K 线组件窄屏不溢出 | `launch_candlestick_test.dart` |
| B4 | 创建页分区与代币选择器可用 | `launch_create_sections_test.dart`、`token_picker_test.dart` |
| B5 | 打狗页面窄屏适配 | `launchpad_adaptation_test.dart` |
| C1 | **地址规范化**统一走 `sui_address.dart`（短写 `0x2` ≡ 补零地址） | `sui_address_test.dart`、`object_kind_address_test.dart` |
| C2 | 快捷金额可增删可重置并落盘 | `launchpad_prefs_test.dart` |
| C3 | 节点干跑只采信节点返回值，失败返回 null 不伪造 | `launchpad_simulation_test.dart` |
| D1 | `flutter analyze` 零问题、`flutter test` 全部通过 | 命令行 |

## 22. v4.7 / v4.7.1 / v4.7.2 验收项（打狗平台真实化）

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| A1 | 官方 core 包 **运行时可配置 + 持久化**，不是编译期常量 | `launchpad_config_test.dart` |
| A2 | 未配置官方包时 **fail-closed**，真实链上路径不生效 | `launchpad_config_test.dart`、`launchpad_security_test.dart` |
| A3 | 官方包血缘判定走 `linkage.originalId` + `typeOrigins[].definingId` | `launchpad_lineage_test.dart` |
| A4 | 保存包配置后自动链上探测（包在不在 / Registry 在不在 / 事件类型能否查） | `launchpad_verify_test.dart` |
| A5 | Registry 判据用 `object?.asMoveObject != null`，不是 `object != null` | `launchpad_verify_test.dart` |
| A6 | 报价由链上 Curve 状态量推导，**不再用现价反推虚拟储备** | `launchpad_quote_test.dart` |
| A7 | 卖出报价按 `10^decimals` 换算到最小单位 | `launchpad_quote_test.dart` |
| A8 | 报价来源标签如实区分「链上曲线状态 / 本地预览数据」 | `launchpad_quote_test.dart` |
| B1 | **三态安全检查**：通过 / 未通过 / **未执行**（灰色），没跑不画绿勾 | `launchpad_security_test.dart`、`launch_detail_real_test.dart` |
| B2 | 链上事件字段缺失 → **丢弃该事件并计数**，UI 如实告知跳过了几条 | `launchpad_repository_test.dart` |
| B3 | GraphQL 事件字段用 `contents { type { repr } }` + `transactionModule { name package { address } }` | `launchpad_schema_test.dart` |
| B4 | `MovePackage.linkage` 按 **列表** 解析（不是 Map） | `launchpad_lineage_test.dart` |
| B5 | 协议费率集中到 `launchpad_protocol.dart`，UI 标注「协议默认费率 · core 包部署后以链上实际扣费为准」 | 代码审查 |
| C1 | **发射配置草稿整份 JSON 落盘**（`launchpad.draft.v1`），逐字段回填，脏数据逐项兜底 | `launch_draft_json_test.dart` |
| C2 | 快捷金额范围 `0.001~50 SUI`、去重、排序、最多 8 个；滑点 `10~5000 bps` | `launchpad_prefs_test.dart` |
| C3 | **地址不再溢出**：`CopyableText` 处理无界 / 97px 极窄 / 320dp 窄屏三态 | `copyable_text_overflow_test.dart` |
| C4 | 所有地址短显示 `0x1234…abcd`，复制内容仍是完整地址 | `launch_detail_real_test.dart` |
| D1 | 打狗相关页面渲染截图正常 | `test/shots/launchpad_*.png`（10 张） |
| D2 | `flutter analyze` **零问题** | 命令行 |
| D3 | `flutter test` **428 passed / 17 skipped / 0 failed** | 命令行 |

---

## 23. 打狗平台（Launchpad）链上口径约束（代码级）

| 约束 | 取值 | 理由 |
|---|---|---|
| 官方包配置 | `SharedPreferences` 持久化，保存后自动链上探测 | 编译期常量 `const ''` 会让链上路径永远是死代码 |
| 事件订阅 | 只订阅官方血缘链的**完整事件类型**，禁用后缀匹配 | `EventFilter.type` 的后缀匹配不能当唯一依据 |
| 包 ID 取值 | `MovePackage.address` | `MovePackage.digest` 是对象摘要，不是包 ID |
| 血缘起点 | `linkage.originalId` | `typeOrigins[].definingId` 是类型定义者，语义不同 |
| 升级包 | 升级后 `package.address` 变，血缘与旧 type tag 不变 | 判定必须走血缘集合，不要求严格等于 original ID |
| Registry 判据 | `object?.asMoveObject != null` | 主网实测 `0x2` 返回 `object` 非 null 但 `asMoveObject` 为 null |
| `linkage` 解析 | `[Linkage!]` 列表 | 当 Map 读会 CastError 被 catch 吞掉 → 第一次升级就把所有真币误杀 |
| 部署费 | 0.10 SUI = 100,000,000 MIST | `LaunchpadProtocol.deployFeeMist` |
| 平台抽成 | 0.30 SUI = 300,000,000 MIST（部署即到账平台地址） | `platformFeeMist` |
| Walrus 存储费 | 0.02 SUI = 20,000,000 MIST | `storageFeeMist` |
| 发射 gas 预算 | 0.005 SUI = 5,000,000 MIST | `deployGasBudgetMist` |
| 曲线手续费 | 1.25% = 125 bps | `curveFeeBps` |
| 初始虚拟 SUI 储备 | 毕业阈值 × 30% | `virtualReserveRatio`（pump.fun 口径） |
| 默认毕业阈值 | 85 SUI = 85,000,000,000 MIST | `defaultGraduationMist` |
| 快捷金额 | 默认 `[0.5, 1.0, 2.0, 5.0]`，范围 0.001~50 SUI，最多 8 个 | key `launchpad.quickAmounts.v1` |
| 滑点 | 默认 500 bps，范围 10~5000 bps | key `launchpad.slippageBps.v1` |
| 干跑来源 | `grpc.simulateTransaction` + `TransactionIncludeOptions(effects:true, balanceChanges:true)` | 干跑结果只来自节点返回值，客户端绝不伪造 |

---

## 构建与产物（v4.7.2 · 历史，当前见文末 v4.8.0 节）

| 项 | 说明 |
|---|---|
| 构建命令 | `flutter build apk --release --split-per-abi` |
| 产物 | `build/app/outputs/flutter-apk/app-{arm64-v8a,armeabi-v7a,x86_64}-release.apk` |
| 版本 | versionName 4.7.2 / versionCode 34 |
| 签名 | 使用 Flutter 模板的 debug 签名，可直接安装；上架需换正式 keystore |
| 国内加速 | 已内置：阿里云 Maven（`android/build.gradle.kts` + `android/settings.gradle.kts`）、腾讯 Gradle 发行版（wrapper 指向 `mirrors.cloud.tencent.com/gradle/gradle-9.3.1-all.zip`）、`storage.flutter-io.cn` 引擎资源、`pub.flutter-io.cn` 包源 |
| 架构限制 | Move 虚拟机运行时要求 64 位指针宽度；armeabi-v7a 的 `libmovec.so` 是 ELF32，靠 `tool/patch_move_32bit.py` 打指针宽度补丁后可用 |
| 主流机型 | 麒麟 9000 / 骁龙 8 Gen / 天玑 9000 / 苹果 A12 及以后均为 ARM64，装 arm64 包即可用内置编译器 |

---

## 已知缺口（v4.7.2 时点 · 历史）

> 本节是 v4.7.2 归档时点的清单，原样保留；**v4.8.0 当前的缺口见 §28.6**。

以下内容**不在**本版源码归档里，需要补齐：

| 缺失项 | 被谁依赖 | 影响 |
|---|---|---|
| `tool/build_apk_by_abi.sh` | `test/build_config_test.dart`「打包脚本必须校验产物里的编译器」 | ✅ 已补 |
| `tool/gen_brand.py` | 任务模板 G2 / B2 / B3 | 品牌资源无法一键重出 |
| `tool/verify_graphql.py` | 任务模板 K12 | GraphQL 字段无法批量 introspection 自检 |
| `tool/build_movec.sh` | 任务模板 §构建产物表 | `libmovec.so` 无法从源码重建 |
| `ios/` 目录 | 任务模板 §1「iOS 15+」 | iOS 端无法构建验证 |
| `README.md` | 任务模板 §交付物 | 交付物不完整 |

> `test/shots/` 下 16 张渲染截图在归档中（含 `launchpad_detail_macd.png`）。
> 本轮改动明细见 `CHANGELOG_v4.7.2.md`。

### 关于 32 位（已停用，非缺口）

`tool/patch_move_32bit.py` 曾用于 32 位支持：**官方 Sui 只提供 64 位 Move 编译器**，
32 位那份是手工编译后按 `target_pointer_width` 打补丁才跑得起来的。

2026 年起项目只交付 arm64（`tool/build_release.sh` 默认 `TARGET_ABI=arm64-v8a`），
该脚本与其对应的测试断言一并移除 —— 保留一条守「已放弃路线」的红色用例没有意义。

`android/app/src/main/jniLibs/{armeabi-v7a,x86_64}/libmovec.so` 作为历史产物仍留在树里，
但**不参与任何发布包**（`packaging.jniLibs.excludes` 按 `TARGET_ABI` 打包期过滤）。
若将来重启 32 位支持，必须同时补回补丁脚本并恢复断言。

---

## 24. 本轮增量验收项（浏览器 / 指标 / 成交流）

用户原话：「点下面其他地方的时候，光标怎么没有收回」「顶部地址左边放大镜还有个🔒的图标太靠左了」
「区块浏览器左上角不应该也有个返回按钮吗？万一打包 iOS 的时候不适配了」
「不是分开的线，是 EMA 啊、MA 啊、什么 BOLL 啊、VOL 啊、MACD 啊，该有的应该有吧，而且要适配」
「在上面加入成交的那些……xx 购买 xx 币多少 $ 啊，或者卖出 xx$ 元啊，然后这个币用户点了直接跳转到那个币的页面」

### 24.1 浏览器

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| A1 | 地址栏输入后，点网页任意位置键盘与光标立即收起 | 人工：输入 baidu.com → 点网页 |
| A2 | 点 Flutter 组件区（起始页、搜索结果）也收起光标 | 人工 |
| A3 | 地址栏左侧 🔒/🔍 距胶囊左边缘 18dp，不再贴边 | 人工 + 代码 `padding: EdgeInsets.only(left: 18)` |
| A4 | 区块浏览器左上角有返回按钮（44×44 触控区） | 人工：应用页 → 区块浏览器 |
| A5 | 返回按钮只在 `ModalRoute.canPop` 为真时出现，Tab 内嵌时不显示 | 代码审查 `_backRow` |
| A6 | iOS 上无系统返回键也能退出该页 | iOS 真机：点左上角返回 |

### 24.2 K 线技术指标

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| B1 | MA / EMA 各是一个**整组开关**：一开就是三条线（MA 5/10/30、EMA 12/26/50），不再逐条拆开 | 人工：详情页点 MA / EMA chip |
| B2 | BOLL(20,2) 三轨 + 通道填充可见 | 人工 + `test/shots/launchpad_detail_macd.png` |
| B3 | 副图可在 VOL / MACD 间切换，再点同一个则关闭 | 人工 |
| B4 | MACD 有零轴、红绿柱、DIF 与 DEA 两条线 | 同上截图 |
| B5 | 关掉副图后主图自动下探占满（0.70 → 0.895） | 人工 |
| B6 | 双指捏合缩放，最少 12 根，右上角出现「复位」 | 人工 |
| B7 | 单指左右拖动平移，边界自动夹紧 | 人工 |
| B8 | 缩放后底部显示「显示 N/M 根」 | 人工 |
| B9 | 6 个系列开关（MA / EMA / BOLL / VOL / MACD / 买卖点）在 320dp + 1.3x 下不溢出；可用高度 < 430 时自动切紧凑布局（整组开关改单行横滑、隐藏读数行） | `launchpad_adaptation_test.dart` |
| B10 | 周期与全部开关状态落盘，重启保留 | 人工：切 MACD → 杀进程 → 重开 |
| B11 | 指标样本不足时返回 null，不补零不预热 | `launchpad_indicators_test.dart`（15 例） |
| B12 | EMA 种子是 SMA、BOLL 用总体标准差、MACD 12/26/9 | 同上 |

### 24.3 数据派生

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| C1 | 链上路径不再写死 `trades: const []` / `holders: const []` | 代码审查 `launchpad_repository.dart` |
| C2 | 有成交 → 自动聚合出 candles 与 holders | `launchpad_candles_test.dart`（9 例） |
| C3 | 无成交 → 图表如实为空，不画假曲线 | 同上「没有成交就没有 K 线」用例 |
| C4 | 空档用前收补齐，量记 0 | 同上「跨桶空档」用例 |
| C5 | 超容量只保留最近 N 根（不保留最旧） | 同上「截断」用例 |

### 24.4 实时成交流

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| D1 | 打狗首页顶部有「实时成交」横向卡片流 | 人工 |
| D2 | 每卡显示买/卖徽标 + 交易者短地址 + 币符号 + 金额 | 人工 |
| D3 | 有 SUI 报价时显示 `$`，无报价时退回 `SUI` 单位，不写死汇率 | 断网后看金额文案 |
| D4 | 点任意成交卡直接进对应币详情页 | 人工 |
| D5 | 无成交时整块不渲染，不做占位假数据 | 代码审查 `_tradeTicker` |
| D6 | 320dp + 1.3x 不溢出 | `launchpad_adaptation_test.dart` |

### 24.5 构建策略

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| E1 | 默认只出 arm64（26MB），不再出模拟器与 32 位包 | `bash tool/build_release.sh` |
| E2 | 打包期按架构过滤（`TARGET_ABI` + `packaging.jniLibs.excludes`） | 代码审查 `app/build.gradle.kts` |
| E3 | 产物三校验：`libmovec.so` 在场 / 无冗余架构 / `extractNativeLibs=true` | 脚本输出 |

---

## 25. 给 core 包接入时的接续点

本轮之后，打狗平台仍跑在**离线预览**（`DemoLaunchpadRepository`）。
真实接入时需要动的地方按优先级：

| 优先级 | 事项 | 位置 |
|---|---|---|
| P0 | 官方 core 包 ID + Registry 写入 `LaunchpadConfig` | `core/launchpad_config.dart` |
| P0 | 事件是否携带成交：`_parseTrades` 当前读 `trades` / `recent_trades` 字段 | `core/launchpad_repository.dart` |
| P1 | 若无成交字段 → 改为一笔 `Buy` / `Sell` 事件查询，字段用已实测过的 `contents{type{repr} json}` + `timestamp` + `transaction{digest}` | 同上 |
| P1 | 报价来源标签由 `CurveReserves.onChain` 决定，接入后自动切到「链上曲线状态」 | `core/launchpad_quote.dart` |
| P2 | 干跑（`simulateTransaction`）在三态校验里从「未执行」变成「通过/未通过」 | `core/launchpad_simulation.dart` |
| P2 | 部署 PTB 的协议费率以链上 core 包实扣为准，`launchpad_protocol.dart` 只是默认口径 | `core/launchpad_protocol.dart` |

---

## 26. 本轮增量验收项（分区化 / 计价货币 / 滑点统一 / 图表手势）

用户原话：「EMA 和 MA 是单独的开关，这俩开关的都是三条线」「滑点默认 30，下面的快捷的删了，
右边搞个可以输入的，滑条也跟着同步」「图表不应该是单独的框架？放大缩小时整个页面划一下就不能缩放」
「整个页面跟 tm 网页似的，下面这么多信息我要滑到下面，难道你不能搞个分类？参考 OKX Web3 / GMGN」
「那个滑点滑条做的不错，也把其他页面的改成一样的，比如兑换页面」
「打狗页面要根据计价货币来的，只是里面有个单独的开关可以按原生货币也就是 SUI 来显示计算，然后还可以按市值」

### 26.1 详情页分区（对齐 GMGN / OKX Web3）

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| F1 | 详情页只有 4 个分类：行情 / 成交 / 持有者 / 信息，Tab 等分宽度、不需要横向滑 Tab 条 | 人工 + `launch_candlestick_test.dart` |
| F2 | 「行情」Tab = 图表独占剩余高度 + 底部固定「买入 / 卖出」；下单面板改为点按钮弹出的底部弹层 | 人工 |
| F3 | 曲线进度 / 募集 / 剩余 / 24h 成交额移入「信息」Tab；持有者 + 我的持仓 + Dev 在「持有者」；社交 / 安全 / 回复在「信息」 | 人工 |
| F4 | 图表父级没有 ScrollView，双指缩放不会被页面滚动抢走；`TabBarView` 关闭横向翻页（`NeverScrollableScrollPhysics`） | 人工 + 代码审查 |
| F5 | 图标 / 搜索框等交互在 320dp + 1.3x 下不溢出 | `launchpad_adaptation_test.dart` |
| F6 | 可用高度 < 430 时图表自动切紧凑布局：系列开关单行横滑、隐藏 OHLC 读数行；< 150 时进一步只保留绘图区 + 周期条，绝不 overflow | 同上（320dp + 1.3x） |

### 26.2 滑点（打狗与兑换共用）

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| G1 | 打狗平台默认滑点 30%（3000 bps），不再是普通 DEX 的 5% | `launchpad_prefs_test.dart` + 人工 |
| G2 | 滑点弹层没有快捷预设 chip，只有「滑条 + 右侧输入框」 | 人工 + `launch_detail_real_test.dart` |
| G3 | 滑条连续拖动（不设 divisions），数值实时跟手；输入框边打字边同步，点保存不丢最新值 | 人工 + 单测 |
| G4 | 兑换页手动滑点（上限 / 固定）改用同一个 `SlippageField`，范围 0.01%–50%；动态档仍跟随聚合器；发射配置页的「滑点容忍」也同一套（0.1%–50%） | 人工：兑换页 → 手动 → 滑点；发射页 → 交易分组 |
| G5 | 滑点范围夹紧：打狗 0.1%–50%，兑换 0.01%–50%，非法输入回退不残留垃圾字符 | 单测 / 人工 |

### 26.3 计价货币（打狗模块独立开关）

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| H1 | 打狗列表 / 详情默认跟随全局 11 种法币（USD/CNY/EUR/…），换全局货币后价格、市值、成交额一起变 | 人工：设置改 CNY → 回打狗页 |
| H2 | 列表页 header 与详情页 AppBar 有独立的 `SUI` 开关，只影响打狗模块，不动钱包全局设置 | 人工 + `launchpad_currency_test.dart` |
| H3 | 开关状态落盘（`launchpad.nativeCurrency.v1`），重启保留 | 单测 |
| H4 | 拿不到 SUI/USD 报价时自动退回 SUI 原生显示，绝不写死汇率；开关仍显示用户选的法币代号 | 单测「没有 SUI 报价时退回原生 SUI」 |
| H5 | 卡片展示市值（跟随当前计价口径）；详情价格头同时给单价 + 市值 | 人工 |
| H6 | 交易输入 / 报价 / Gas 仍以 SUI 为交易面额，不被计价开关影响（链上数量不能换算） | 代码审查 |

### 26.4 首页信息层级（少滑一点）

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| I1 | 删除占 ~130dp 的营销 hero；发射入口收进 header 的火箭按钮（tooltip「发射代币」） | 人工 + `launchpad_screen_test.dart` |
| I2 | 首屏顺序：header → 数据源 banner → 实时成交流 → 统计条 → 币列表；安全说明移到列表之后 | 人工 |
| I3 | 首屏能看到第一个币（不再先滑两百多像素的介绍） | 人工 |
| I4 | 320dp + 1.3x 不溢出（右侧市值列限宽 96dp + FittedBox 缩放） | `launchpad_adaptation_test.dart` |

### 26.5 Sui 官方文档对照

本轮按 Sui 官方文档核对了三处口径（只读，不改变实现方向）：

| 文档 | 结论 | 本仓库对应 |
|---|---|---|
| [Coin Standard](https://docs.sui.io/standards/coin) | `CoinMetadata.decimals` 决定显示精度：6 位 decimals 下 `1000000` 显示为 `1.000000`；symbol/name/icon 也来自 CoinMetadata | `LaunchCoin.decimals`、`token_meta_service.dart`、报价储备换算全部按 decimals 走 |
| [Using Events](https://docs.sui.io/guides/developer/sui-101/using-events) | 事件查询可用 `suix_queryEvents`（JSON-RPC）或 GraphQL `eventConnection`；事件带 `type` / `parsedJson` / `sender` / `timestamp` | `launchpad_repository.dart` 的 `_parseTrades` 走 `contents{type{repr} json}` + timestamp + digest，需要 core 包事件字段实测后再固化 |
| [Sui API Reference](https://docs.sui.io/sui-api-ref) | `suix_queryEvents` 的参数是 `MoveEventType` 全限定类型；分页用 `nextCursor` / `hasNextPage` | 接入真实 core 包时按此分页，不能假设一次返回全部成交 |

### 26.6 本轮验证

| 项 | 结果 |
|---|---|
| `flutter analyze` | 零问题 |
| `flutter test` | 全部通过（新增 `launchpad_currency_test.dart` 4 例；`launchpad_adaptation_test.dart` 5 例） |
| 兼容 | 旧版 `launchpad.chart.series.v1`（ma5/ema12 逐条记录）读取时自动归并为整组开关 |

---

## 27. 本轮增量验收项（OKX 对齐：兑换折叠 / 图表手势 / 计价开关归位）

用户原话：「预计到账那个不能像 OKX 那样折叠？只需要显示该显示的」「滑点放到这个上面，
滑点也是折叠起来的，只显示 自动 0.5% | <0.01sui」「为什么还有优先费点设置？」
「周期 1 秒 30 秒」「长按是滑动光标，短按是拖动图表，轻点光标消失」「滑动右边那个调整图表高度」
「最右边的蜡烛可以拖到最左边」「刷新按钮删掉，改成下拉刷新，默认自动周期性刷新」
「OKX 改币价点一下变成市值」「改成原生币显示的是在交易活动那边，有个开关」「计价单位是全局的」

> **⚠ 接替说明（v4.8.0，详见 §28）**：本节部分条目已被 v4.8.0 推翻——
> **J1 / J2** 的「自动 / 手动」摘要行 → 已改为**三模式直出面板**（自动 / 最高 20% / 固定，§28.3）；
> **K5**「右侧价格轴拖动调高度」→ **手柄已整块删除**（用户定论："滑动右边的那个让图表变高变低搞的什么逼玩意"，§28.2，实测 `drag_handle` / `_yZoom` 残留 0 处）。
> 其余条目（J3–J5、K1–K4、K6、L1–L3、M1–M3、N1–N4、27.6 优先费对照）**继续有效**。
> 历史验收记录不改写，本节原文保留。
>
> **⚠ 落地复核补记（2026-11-05，见 §29）**：§28 描述的 v4.8.0 源码在其它软件
> 改到崩溃后**已丢失**，本轮没有那份源码，也不沿用其「已完成」清单
> （`market_feed.dart` 等文件在本仓库并不存在）。本轮直接以 `/workspace/mizu`
> 的 **v4.7.2 源码**为唯一基线，按需求文档逐项实改：三页统一滑点组件、
> K 线真实指标/周期/手势、浏览器交互、红涨绿跌联动、默认只出 arm64。
> §27 的 J/K/L/M/N 判定方式大部分仍适用，具体落地与实测见 §29。

### 27.1 兑换页（对齐 OKX）

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| J1 | 滑点 / 网络费摘要在「预计到账」**上面**，默认折叠为一行：`自动/手动 0.50% ‖ ⛽ ≈0.0037 SUI ⌄` | 人工 + `swap_layout_test.dart` |
| J2 | 点摘要行才展开自动/手动切换与滑点滑条（`SlippageField`，双向同步） | 人工 |
| J3 | 报价明细默认只显示 `1 A ≈ x B` + 「更多」；点「更多」展开预计到账 / 最少到手 / 价格影响 / Gas / 路由 / 提供方 | 人工 + `swap_layout_test.dart` |
| J4 | 删除「优先费」设置。Sui 官方 gas = computation × reference price + storage × storage price，没有 priority fee；网络费只按 dry-run / 链上统计的 gas 预算展示 | 代码审查 + 官方文档 |
| J5 | 320dp 下折叠行不溢出；摘要含滑点图标 + 滑点值 + 分隔线 + gas 图标 + 预算 | `launchpad_adaptation_test.dart` 同类断言 |

### 27.2 K 线（对齐 OKX）

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| K1 | 周期最小到 **1s / 30s**，另有 1m / 15m / 更多（5m / 1H / 4H / 1D），秒级周期时间轴显示 `HH:mm:ss` | 人工 + `launch_candlestick_test.dart` |
| K2 | 轻点：无光标 → 显示；已有光标 → 收起；点右侧空白也收起 | 人工 |
| K3 | 长按并滑动 → 十字光标跟手移动；短拖 → 平移图表（不触发光标） | 人工 |
| K4 | 单指可把最右一根蜡烛拖离右边缘（负 offset 留白，自由拖动）；槽宽按窗口宽度算，空白不会被自动撑满 | 人工 + 代码审查 `_minOffset` / `slotCount` |
| K5 | 右侧价格轴上下拖动 → 纵向缩放价格区间（视觉上「调图表高度」），复位恢复 1.0 | 人工 |
| K6 | 可用高度 < 430 自动切紧凑布局；单行横滑开关、隐藏 OHLC 读数行 | `launchpad_adaptation_test.dart` |

### 27.3 详情页头部（对齐 OKX）

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| L1 | 左侧大字单价，点一下变成市值（标签「价格 ⇄ / 市值 ⇄」），再点切回 | 人工 |
| L2 | 右侧 4 行统计：市值 / 流动性 / 24h 成交额 / 持币地址数 | 人工 + `launchpad_detail.png` |
| L3 | 320dp + 1.3x 下头部不溢出（列宽 128dp + FittedBox） | `launchpad_adaptation_test.dart` |

### 27.4 计价开关归位

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| M1 | 打狗列表 / 详情 / 市值 / 成交额全部跟随全局法币，页面头部不再有 SUI 开关 | 人工 |
| M2 | 「交易活动」Tab 顶部有 `[计价值币] [SUI]` 两个 chip；切换立即改变该列表的成交金额单位 | 人工 + `launch_detail_real_test.dart` |
| M3 | 没有 SUI 报价时自动退回 SUI 显示，不伪造汇率 | `launchpad_currency_test.dart` |

### 27.5 首页刷新

| 编号 | 验收项 | 判定方式 |
|---|---|---|
| N1 | 删除右上角刷新按钮；支持下拉刷新（RefreshIndicator） | 人工 + `launchpad_screen_test.dart` |
| N2 | 打狗页在前台时每 20s 静默轮询；发现新币时直接更新并给一次轻触觉反馈 | 人工 + 代码审查 `_autoRefresh` |
| N3 | 页面切走后停止轮询（`didUpdateWidget` / `dispose` 取消 Timer） | 代码审查 |
| N4 | 静默刷新失败保留上一次列表，不把用户正在看的数据清空 | 代码审查 `_load(silent:)` |

### 27.6 Sui 官方文档对照（优先费）

| 文档 | 结论 | 本仓库对应 |
|---|---|---|
| [Gas Fees](https://docs.sui.io/concepts/tokenomics/gas-in-sui) | `total_gas_fees = computation_units × reference_gas_price + storage_units × storage_price`，**不存在 priority fee** | 删除兑换页优先费 UI 与费用叠加；Gas 只用 dry-run / p99 预算 |

## 28. 本轮增量验收项（v4.8.0：真数据 + 图表重做 + OKX 布局）

> **接力轨迹**（逐字存档 `notes/trajectory-4.8.md`）：
> ① 前序会话（38 分钟，手动中断）完成主体实现——兑换页滑点面板、`market_feed.dart`、
> `price_notation.dart`、图表组件大修、详情页 OKX 分区、列表页双数据源、文案、测试初版，
> 并修掉「最高 {value} 漏 %」的 bug；**中断点在全量测试调通之前**。
> ② 续接会话补齐——三处测试断言对齐新结构（图表 Tab / 持币地址子标签 / 固定 0.50%）、
> 列表页 initState「双重加载」修复、全量测试通过、打包发飞书、文档整理。

### 28.1 真数据（`lib/core/market_feed.dart`）
- [x] 热门池：GeckoTerminal `/networks/sui/trending_pools` → 真市值/流动性/24h 成交额/涨跌/买卖笔数
- [x] K 线：`/pools/{pool}/ohlcv/{minute|hour|day}`，USD→SUI 统一换算，缓存 30s/60s
- [x] 持币地址：GraphQL `objects(filter:{type})` 分页抽样（≤8 页 × 50），owner+余额聚合
- [x] 池子成交：GraphQL `events(filter:{moveModule})`，容错解析，解析不了丢弃不伪造
- [x] 元数据：GraphQL `coinMetadata` → 真 decimals / totalSupply
- [x] 列表页「平台发射 / 真实行情」切换；离线仓库默认真实行情；历史选择落盘 `launchpad.source.mode.v1`
- [x] 真实行情币：发射台买卖如实禁用（AMM 不能用曲线公式报价）

### 28.2 图表（`lib/widgets/launch_candlestick.dart`）
- [x] 删除右侧 26dp 拖动手柄与 `_yZoom`
- [x] 价格轴下标格式 `lib/core/price_notation.dart`：`0.00004 → 0.0₄4`，轴宽 58
- [x] 指标按**全量序列**计算后切片（MA/EMA/BOLL/MACD 与 K 线同源）
- [x] 默认窗口 = 周期根数，可平移到最早一根
- [x] 指标开关 + 读数移到图表下方；周期条在上方
- [x] `shouldRepaint` 比较 `tone.up/tone.down` → 设置页红涨绿跌生效
- [x] 最新价虚线 + 价格胶囊、成交量副图、十字光标读数、1s/30s 周期

### 28.3 兑换页滑点
- [x] 三模式直出：自动（无百分比）/ 最高（默认 20%）/ 固定
- [x] 滑条上限 100%；展开区与下方同内边距；兑换按钮在面板下方
- [x] 优先费不暴露（Sui 无 priority fee）

### 28.4 详情页 OKX 布局
- [x] 顶层四分类：图表 / 基础信息 / 流动性 / 动态（i18n key `tabMarket` 已更名 `tabChart`，枚举 `_DetailTab.chart`）
- [x] 图表下子标签：我的持仓 / 持币地址 / 盈利地址 / 交易活动（$ 计价开关）
- [x] 底部驻扎买卖条；半屏弹层；买卖分段滑块；安全校验默认折叠
- [x] 持币地址 `100+`

### 28.5 验收
- [x] `flutter analyze` 0 问题
- [x] `flutter test` 465 通过 / 18 跳过 / 0 失败
- [x] `dist/Mizu-4.8.0-arm64-v8a.apk`（27M，arm64）已发飞书
  —— 历史口径，`dist/` 在当前仓库不存在；当前产物路径见「构建与产物（v4.8.0 · 当前）」一节

### 28.6 已知缺口（诚实标注，勿伪造）
- 持币地址是链上抽样，非全量精确值
- 盈利地址占比需逐地址成本，公共节点拿不到，暂不展示
- 各 DEX SwapEvent 字段不一致，解析不了的记录丢弃
- 真实行情交易在发射台不适用（只读 + 跳转兑换）

## 34. 币详情页对齐 OKX（v4.8.1，2026-11-06，用户 OKX 截图驱动）

### 34.1 用户原话与对应改法

| 用户反馈 | 改法 |
|---|---|
| 「查看成交（活动）是在图表下面，可以滑动的，你这点开直接就把图表关了」 | 主 Tab 改 `TabBarView` 并列；成交/持币/盈利/持仓下沉为图表页二级分区，`SliverPersistentHeader(pinned)` 吸顶，K 线不卸载 |
| 「基础信息、流动性都是在最上面的，点开是全新页面」 | 新增「基础信息」「流动性」两个主 Tab，各自独立滚动页；顶部价格 + 六项统计常驻，任何 Tab 可见 |
| 「该有的没有，不该有的一堆」 | 基础信息补齐 OKX 那套字段（两态：预览/数据）；删掉重复的统计卡 `_marketStatsCard` 与 `_infoCard` |
| 「做的真差」 | 价格不再用 `1.86e-5`；K 线轴标签不用下标字形；320dp/1.3x 溢出清零 |

### 34.2 结构契约（改代码前先读这段）

1. 主 Tab 固定 4 个：`_DetailTab { chart, basics, liquidity, activity }`，顺序即展示顺序。
2. **图表页二级分区必须与 K 线同处一个 `CustomScrollView`**，二级条用
   `_PinnedHeader` 吸顶；不得改回「切 Tab 换整页」。
3. 二级分区 key 固定为 `launch-subtab-0..3`，测试与截图工具按 key 定位
   （页面上「持币地址」文字在顶部统计条里也有一份，按文字会点错）。
4. 顶部 `_quickStatsStrip` 六项：市值 / 流动性 / 24h 成交额 / 持币地址 / Top10 / 创建时长。
5. 基础信息「数据」态字段顺序：交易信息 → 代币信息 → 迁移 → Dev → 安全。

### 34.3 数据口径（不许编）

| 字段 | 来源 | 缺数据时 |
|---|---|---|
| 5m / 1H / 4H 涨跌 | `candles[range]` 最后两根收盘价 | `—` |
| 24H 涨跌 | `LaunchCoin.change24h` | — |
| 总成交额 | `volume24hMist` | `0` |
| 买卖占比条 | `trades` 已加载流水的买卖额累加 | 灰条 |
| FDV | `priceSui × totalSupply / 10^decimals` | 计算值 |
| 总流动性 | `raisedMist`（曲线/迁移后主池） | `0` |
| 流动性柱状图 | **每小时成交额**（K 线 volume），不是流动性快照 | 空态文案 |
| 前 5 个流动性池 | 只有 `poolId` 一个真实主池；多池聚合未接入 | 「尚未迁移到 DEX 池」 |
| 流动性活动 | 需官方 core 包事件索引，未接入 | 空态并写明原因 |

### 34.4 验收

- [x] `flutter analyze` 零问题
- [x] `flutter test` 535 通过 / 21 跳过 / 0 失败
- [x] `test/launch_detail_okx_layout_test.dart`：主 Tab 四个、**二级分区连点四次 K 线仍在**、
      基础信息 16 个字段在位、流动性页四件套、320dp+1.3x 不溢出
- [x] 截图 `test/shots/launchpad_okx_{chart,basics,liquidity,activity}.png` 人工核对
- [x] 小价格 `0.0000186 SUI`（不再是 `1.86e-5`）
- [x] K 线价格轴无豆腐块

### 34.5 仍未接入（诚实标注）

- 链上**历史流动性快照**：没有数据源，柱状图只能画成交额，图下已写明。
- **多流动性池聚合**：Sui 侧要查 Cetus / DeepBook / Turbos 的池对象，当前只有迁移记录里的 `poolId`。
- **加池/撤池事件**：需官方 core 包提供事件索引。
- 以上三项在界面上都是**空态 + 原因说明**，不是假数据。

## 35. 详情页去「动态」+ 计价分段开关 + 滑点卡居中（v4.8.2，2026-11-06）

### 35.1 用户原话与改法

| 用户原话 | 改法 |
|---|---|
| 「动态那个页面不要」 | `_DetailTab` 从 4 个降到 3 个（chart / basics / liquidity），删 `_activityTab` 与 `_repliesCard`；成交流仍在图表页二级分区「交易活动」，迁移记录在基础信息·数据态 |
| 「计价开关改成在一个框里的，像 okx 一样，一个 $ 一个是 sui」 | `_tradeActivityToggle` 重写：一个 `surfaceAlt` 圆角容器（3dp 内衬 + 描边）内放两段等宽 52dp 的 segment，选中段 `accent` 填充 + `onAccent` 字，未选透明 + `textFaint`。key：`trade-unit-segmented` / `trade-unit-fiat` / `trade-unit-sui` |
| 「自动和手动的那俩框里的文字跟符号应该对齐，整体偏左了，同打狗页面」 | `_modeCard` 内容改居中：图标+标题一组居中、副标题 `textAlign.center`；勾选图标改 `Positioned` 浮右上角，不占 Row 宽度（否则选中卡会被挤歪） |

### 35.2 结构契约

1. 主 Tab **固定 3 个**，不得再把「动态」加回来；成交流只能待在图表页二级分区。
2. 计价开关必须是**单一容器 + 两段**；两段用固定 `width: 52` 而不是 `minWidth`
   （`$` 与 `SUI` 字数不同，用最小宽度会一段 50 一段 59）。
3. `_modeCard` 不得改回 `CrossAxisAlignment.start`；勾选图标不得放回 `Row` 里。
4. 滑点组件是兑换页与打狗页共用的，改 `slippage_settings.dart` 即两页同时生效。

### 35.3 验收

- [x] `flutter analyze` 零问题
- [x] `flutter test` 540 通过 / 21 跳过 / 0 失败
- [x] `test/detail_unit_switch_test.dart`：同容器 / 等宽等高 / 右边缘对齐卡片 /
      高亮互斥 / 切 SUI 后金额带 SUI / 320dp+1.3x 不溢出
- [x] `test/swap_layout_test.dart` 新增两组：标题中心偏差 < 14dp、副标题 < 2dp、
      图标与标题垂直中心差 < 2dp、勾选图标不越界
- [x] 截图 `test/shots/launchpad_okx_trades.png`（$ 蓝底选中）人工核对

## 构建与产物（v4.8.2 · 当前 · 2026-11-06 实测）

| 项 | 说明 |
|---|---|
| 版本 | `pubspec.yaml`: `version: 4.8.2+37`；APK 实测 `versionName=4.8.2` / `versionCode=2037` |
| APK | `/workspace/release_v4.8.2/Mizu-4.8.2-arm64-v8a.apk`（27,271,910 B ≈ 26 MiB，单架构 arm64-v8a） |
| 源码包 | `/workspace/release_v4.8.2/Mizu-4.8.2-src.zip`（≈ 34 MiB，含 `lib/ test/ tool/ assets/`、Android 配置、两份 md、截图；排除 `build/`、`.dart_tool/`、`*.apk`、密钥） |
| 打包命令 | `bash tool/release.sh`（默认只出 arm64-v8a；`--skip-build` 先校验源 apk 再动归档） |
| 签名 | `CN=Mizu Wallet`，SHA-256 `7c51af4b…e4ffd`（非 debug） |
| 验证 | `flutter analyze` 零问题；`flutter test` 540 通过 / 21 跳过 / 0 失败 |

## 构建与产物（v4.8.1 · 历史）

## 构建与产物（v4.8.0 · 历史）

## 29. 落地复核（v4.7.2 基线实改，2026-11-06）

> **背景与唯一基线**：§28 描述的 v4.8.0 源码在其它软件改到崩溃后**已丢失**，本轮没有那份源码。
> 因此**不沿用** §28 的「已完成」清单——其中 `market_feed.dart`、`tool/build_release.sh`、
> `dist/Mizu-4.8.0-arm64-v8a.apk`、`flutter test 465/18/0` 等条目在本仓库并不存在，
> 属于丢失那版的口径，仅作历史留档，不作为验收依据。
> 本轮以 `/workspace/mizu` 的 **v4.7.2 源码**（`pubspec.yaml`: `version: 4.7.2+34`）为唯一基线，
> 按 §26 / §27 / §28 的需求逐项**实际改代码**、补测试、跑验证、出包。本节即 §27 补记所指记录。

### 29.1 逐项落地（代码层面，非方案）

| 需求 | 落地文件 | 结果 |
|---|---|---|
| §一 兑换页：滑点组件、删优先费、网络费不叠加固定值、预计到账折叠、按钮下移 | `swap_screen.dart` | 顺序改为 兑换卡 → 滑点面板 → 报价（默认折叠）→ 按钮；`_providerQuotes()` 去掉 `priority` 与写死的 `0.001/0.002 SUI` |
| §一/§八 三页统一滑点 | `slippage.dart`、`slippage_settings.dart`、`swap_screen.dart`、`launch_detail_screen.dart`、`launch_create_screen.dart` | 兑换页自动 + 最高阈值 20%；打狗页/发射配置页默认固定 30%；滑条 `0.1%–100%` 与输入框双向同步；删旧「自动/手动」两层、快捷预设、优先费；删旧 `_editSlippage()` 弹层 |
| §二 打狗首页 | `launchpad_screen.dart`、`launch_widgets.dart`、`launchpad_currency.dart` | 删营销 hero 与 header 刷新按钮；发射入口进 header；下拉刷新 + 前台 20s 静默轮询（`Timer.periodic` + `WidgetsBindingObserver`），切走/后台停止、失败保留旧数据；右上 `$ / SUI` 开关，断网强制回退 SUI；顶部横向实时成交卡片 |
| §三 详情页 7→4 Tab、吸底买卖、半屏弹层 | `launch_detail_screen.dart` | Tab 改「行情 / 成交 / 持有者 / 信息」；`bottomNavigationBar` 吸底买卖同框；60% 屏高 `showModalBottomSheet` + `ValueListenableBuilder(_tradeRevision)`；签名前校验可折叠但三态/官方包/Registry/干跑默认可见；持币地址 `100+`；盈利地址按真实买入均价推导；交易活动计价开关 |
| §四 K 线：真实指标、1s/30s、手势、右轴缩放 | `launchpad_models.dart`、`launchpad_demo_data.dart`、`launchpad_indicators.dart`、`price_notation.dart`、`launch_candlestick.dart` | 枚举 8 档（新增 `s1/s30`），字段 `stepMinutes → stepSeconds`；MA 5/10/30、EMA 12/26/50、BOLL(20,2)、MACD(12,26,9) 纯函数，数据不足返回 `null` 不补零；6 chip 用 `Wrap`（320dp + 1.3x 不溢出）；VOL↔MACD 互斥；轻点/长按/短拖/双指/右轴纵向缩放；`viewEnd/slotsVisible/verticalScale` 支持最右留白与查看最早数据；右轴 64dp + 小数角标 `0.0₄4` |
| §四/§八.5 右侧「两个横杠」 | `launch_candlestick.dart` | 确认为旧版网格分隔线 + 十字光标贯穿线的误显示，已移除全部手柄，右轴仅留极淡可拖背景 |
| §五 浏览器 | `dapp_screen.dart`、`explorer_screen.dart` | `TextField.onTapOutside` + WebView 外 `Listener(onPointerDown:)` 双层收键盘（PlatformView 会吞点击）；地址栏图标内边距 `12 → 18`；区块浏览器左上 `44×44` 返回按钮（仅 `canPop()` 时显示） |
| §六 红涨绿跌全局联动 | `launch_candlestick.dart`、`app_theme.dart` | 蜡烛/成交量/MACD 柱统一走 `tone.up/down`，`shouldRepaint` 比较 `tone.redUp` |
| §七.1 默认只出 arm64 签名包 | `tool/build_apk_by_abi.sh`、`tool/release.sh`、`test/build_config_test.dart` | 无参数默认 `TARGETS=(arm64-v8a)`；`--split-per-abi` 后删非目标 apk；归档前清输出目录旧 apk；SHA256SUMS 只列本次交付文件；RELEASE.md 按实际架构动态生成 |

### 29.2 新增/更新验收护栏

- `test/price_notation_test.dart`、`test/launchpad_indicators_test.dart`、`test/slippage_test.dart`、`test/launchpad_currency_test.dart`（本轮基础纯函数）
- `test/swap_layout_test.dart`（§七.2 明确要求：兑换页折叠、无旧手动/优先费、滑条 0–100% 双向同步）
- `test/launchpad_home_v2_test.dart`（§二：删 hero、下拉刷新、计价回退、20s 轮询与切走停止）
- `test/launch_candlestick_v2_test.dart`、`test/launch_candlestick_test.dart`（§四：8 档、更多菜单、6 chip、VOL↔MACD 互斥、320dp）
- `test/dapp_browser_v2_test.dart`（§五：`onTapOutside`、`44×44` 返回）
- `test/market_palette_linkage_test.dart`（§六：涨跌色对调）
- `test/launch_detail_real_test.dart`、`test/build_config_test.dart`（详情页统一滑点、默认 arm64 护栏）

### 29.3 实测结果（如实填写，不套用需求文档数字）

- `flutter analyze`：**No issues found!**（零问题，1.6s）
- `flutter test`：**480 通过 / 17 跳过 / 0 失败**（`+480 ~17: All tests passed!`）
  - 需求文档写「457 通过 / 18 跳过」、§28.5 写「465/18/0」：分别是需求稿与**丢失那版**的口径；
    本仓库基于 v4.7.2 基线实测为 **480/17/0**，此处如实记录，未伪造对齐。
- 发布脚本校验：`lib/arm64-v8a/libmovec.so` 在场、未混入其它架构、`sha256sum -c` 两个 OK。

### 29.4 交付产物（`/workspace/release_v4.7.2/`）

| 文件 | 说明 |
|---|---|
| `Mizu-4.7.2-arm64-v8a.apk` | 26M，单架构 arm64-v8a，release 已签名（沿用 Android debug 证书），内含 `lib/arm64-v8a/libmovec.so` |
| `Mizu-4.7.2-src.zip` | 34M，完整源码（lib / test / tool / android jniLibs / assets / pubspec） |
| `SHA256SUMS.txt` | 只列本次交付的 2 个文件，校验通过 |
| `RELEASE.md` | 按实际架构动态生成，表格仅 arm64 + 源码行 |

构建命令：`bash tool/release.sh`（默认只出 arm64）；`bash tool/release.sh --skip-build`（复用产物重新归档）。

### 29.5 诚实标注的缺口（勿伪造）

- 官方 launchpad core 包仍未部署 → 打狗模块仍是**离线预览**，签名前校验显示「未执行」是预期行为，不显示伪绿勾。
- K 线与指标基于本页 OHLCV **真实计算**，但数据本身为离线预览数据，组件已标注「非链上实时行情」；未接入真实行情源（需后端/合约确认后另做）。
- 持币地址为离线预览数据；盈利地址按成交加权均价推导，无买入记录显示 `—`。
- `signingConfig` 仍为 `debug`，非生产密钥签名；上生产前须换正式签名配置。
- 主网 GraphQL 探测阶段记录的 4 个待修 bug（`#86`–`#89`：linkage 列表、typeOrigins 语义、event type 过滤、`events(first:)`/`last:` 顺序）尚未完全修完，不影响本轮打包。

## 30. 兑换页滑点返工（2026-11-06，用户截图质疑驱动）

> 承接 §29。用户三问：都自动了还设什么最高滑点 / 有没有真去官方文档看、
> 是不是只是装饰 / 固定和最高不是分开的吗；并要求按 OKX 显示返工，
> 但保留我们「滑条 + 本页内」的优势（OKX 要弹层 + 编辑设置页两层）。

### 30.1 结论先行（如实，不粉饰）

| 用户质疑 | 复核结果 |
|---|---|
| 自动了还设最高滑点 | 成立，旧设计自相矛盾；已删自动档下所有「最高」可调控件 |
| 只是装饰、不安全 | **成立，且更严重**：`capPercent` 全库从未进交易参数；另有 `minRaw` 公式把 0.5% 算成报价的 `0.005`，界面却显示 `0.995` —— 真实安全缺陷 |
| 固定和最高分开 | 链上其实只有 `min_amount_out` 一个参数；OKX 的 `动态/最高/固定` 是三选一的取值方式。已改为「固定=用户容差、最高=不可越过的保护上限」，共同决定唯一生效值 |
| 官方依据 | 此前注释是想当然；本轮实查 `docs.sui.io/develop/transaction-payment/` 与 `gas-pricing`，并把原文写进代码注释与 UI 文案 |

### 30.2 落地与实测

- 见 `CHANGELOG_v4.7.2_updated.md` §9.2（含官方原文引用、改动文件表、测试清单）。
- `flutter analyze` 零问题；`flutter test` **492 / 17 / 0**。
- 交付包重新构建（§29 那个包不含本轮改动），仍默认只出 arm64-v8a。

### 30.3 口径变化提示

- `SlippageConfig.maxPercent` 由 100% 收紧到 50%（与 `LaunchpadPolicy.maxSlippageBps`=5000 对齐）：100% 容差等价于 `min_amount_out=0`，是官方明示的零保护。
- 「Sui 无优先费」措辞纠正为「按参考价提交、不额外加价」（官方 `ComputationPrice = ReferencePrice + Tip`）。



## 31. 优先费（Tip）核实与交互重做（2026-11-06）

> 承接 §30。用户三度追问并拍板：滑条不跟手、去最新官网核实到底有没有优先费、
> 「手动里就能设滑点和优先费，为啥还加一个 tap」、优先费最大 2 SUI 即可。

### 31.1 官方结论：**Sui 确有优先费**，§30「不额外加价」口径作废

`docs.sui.io/concepts/tokenomics/gas-in-sui` 原文：

> "`ComputationPrice[τ] = ReferencePrice + Tip[τ]`"
> "when a user submits a gas price above the ReferencePrice, think of the difference as **a tip paid to the network in order to get higher priority**."
> "users are not expected to pay tips and the vast majority of transactions have gas prices equal to ReferencePrice."

上一轮「Sui 无优先费 / 不该让用户手动设 / 按参考价提交不额外加价」是**错的**（未查最新文档）。
正确口径：默认 tip=0（参考价），但**必须允许手动加价抢跑**。OKX 那张编辑页是 **Solana 链**
（按 CU 加价），Sui 没有 CU 竞价，tip 是抬高整笔 `gas_price` 的标量增量——显示可对齐、机制不能照搬。

### 31.2 落地要点（tip 不是装饰，逐环节真实进交易）

| 用户诉求 | 落地 |
|---|---|
| 滑条跟手 | 组件改本地 drag state，拖动实时跟手、`onChangeEnd` 才提交，消除父重建回跳 |
| 固定→手动 | `SlippageMode.fixed→manual`、文案「手动」 |
| 手动里双滑条 | 手动档内同时放滑点（上限=保护上限）+ 优先费（上限=2 SUI）两个滑条，**不加第三个 tab** |
| 蓝灰联动 | 自动/手动两卡互斥：选中蓝+勾选、未选灰；自动开则手动灰、手动开则自动灰 |
| 摘要行 | `自动 ⚙0.5% \| ⚡<$0.01 ⌄`：图标 CustomPaint 自绘、竖线分隔、折叠角标改 accent 蓝 |
| 优先费范围 | 0~2 SUI、默认 0（最小）、步进 0.01；按用户拍板固定上限，不再做链上动态边界探测 |
| **真实上链** | `executeSwap` 新增 `tipSui`：tip>0 时取链上 `epoch.referenceGasPrice` 换算并 `tx.setGasPrice(...)`；tip=0 零请求零回归；取价失败 fail-closed；gas_budget 不动（units 上限，加价不改用量） |

- 新建 `core/priority_fee.dart`（`PriorityFee` 纯函数 + `gasPriceForConfig`）；
  新建 `test/priority_fee_wiring_test.dart`（源码护栏，锁死 `setGasPrice` 接线、草稿真实 tip、官方口径）。
- 详细改动表、官方原文、实测见 `CHANGELOG_v4.7.2_updated.md` §9.3。

### 31.3 实测与产物

- `flutter analyze` **零问题**；`flutter test` **511 / 17 / 0**（比 §30 的 492 多 19 项）。
- 交付包重新构建（§30 的包不含本轮改动），仍默认只出 arm64-v8a 签名包。

### 31.4 诚实标注（未误报完成）

- 优先费 tip 的「0~2 SUI」是**链下估算的加价档位**，实际扣费由节点按真实 gas used 结算；
  默认 0 与改动前逐字节一致，不是随时都在加价。
- 真实行情源仍未接入（任务 #92 pending）：打狗模块离线预览，tip 进入草稿/配置但当前不产生
  真实链上交易；官方 core 包部署后按 `priority_fee.dart` 换算接入即可。
- 仍为 debug 签名，上生产前须换正式证书。

## 32. 「我要真实的」：链上真实数据源修通 + 真实签名（2026-11-06）

> 承接 §31。用户只说「我要真实的」。复核上一轮标注的两处不真实：
> 打狗模块离线预览、release 包仍 debug 签名。本轮不做「标注更诚实」的粉饰，
> 直接修成真的，并用主网真实节点端到端验证。详见 `CHANGELOG_v4.7.2_updated.md` §9.4。

### 32.1 三个把「真实」堵死的硬 bug（全部主网实测）

| 实测 | 后果 | 修复 |
|---|---|---|
| `events(first: 3)` 返回**最旧**（09-15）、`last: 3` 返回**最新**（11-06） | 旧查询只翻 5 页，永远读不到刚发射的新币 | 改 `last:+before:+hasPreviousPage/startCursor`，实测翻页成功 |
| `_eventProbeQuery` 声明 `$first:Int!` 却不传 → `Variable first is not defined.` | 探测永不通过 → 填真包也永远回退离线预览 | 去变量、改 `last: 1`，实测真跑通过 |
| `::module::Type` 后缀过滤报 `Invalid filter format` | 旧注释/测试误称「官方支持后缀」 | 全改完整包前缀 `package[::module[::type]]` |

- **血缘多包**：`EventFilter` 无「按发射包地址」字段（introspection 实测），升级包地址变化后
  单一 original-ID 过滤器会误杀真币 → 新增 `officialEventTypes()` 对每个血缘包各拼完整类型分别查、
  `digest+sequenceNumber` 去重。
- **端到端实证**：从源码抽出修正后的查询文本连 `graphql.mainnet.sui.io` 真跑，
  拿到真实事件时间戳、`linkage` 7 条列表、`typeOrigins` 23 条；并复现旧查询报错。

### 32.2 真实 release 签名（替换 debug key）

- 生成 2048 位 RSA 自签名证书（CN=Mizu Wallet，有效至 2054，SHA256 `7C:51:AF:4B...FD`）；
- `build.gradle.kts` 独立 release signingConfig + 缺密钥 fail-closed（不再偷用 debug key）；
- `.gitignore` 与 `release.sh` 排除 `*.jks` / `key.properties`，私钥不进源码包；
- `apksigner verify` 实测 APK 证书指纹与 keystore 完全一致、非 debug 签名。

### 32.3 实测与诚实标注

- `flutter analyze` **零问题**；`flutter test` **519 / 17 / 0**（比 §31 的 511 多 8 项护栏）；
  完整重构建 arm64 包，`sha256sum -c` 两个 `OK`。
- **未消除的客观缺口**：主网**未部署官方发射台 core 包**，故打狗模块默认仍是明确标注的
  离线预览、签名 fail-closed。客户端「填真地址→链上真实事件/准入/交易」链路已修通并经主网实证，
  但没有真实 core 包就没有真实行情 —— **不编造假地址冒充真实**。

## 33. 滑点面板第三轮返工（2026-11-06）

> 承接 §32。用户逐条点名 7 项，复核后全部成立。详见 `CHANGELOG_v4.7.2_updated.md` §9.5。

### 33.1 逐条落地

| 用户诉求 | 落地 | 证据 |
|---|---|---|
| 折叠箭头贴最右、和下面「更多」对齐 | 左侧 `Flexible`+`Spacer` → `Expanded`；箭头统一 `size:18` | 实测右边缘 338.3 vs 340.0 → 现在 **340.0 == 340.0** |
| 最高是 100 | `maxPercent 50 → 100`；手动档不再被 `cap` 收紧 | 滑条 `max == 100.0` 有测试锁定 |
| 收起最右是优先费 + 破盾 | 摘要行 `模式 ⚙0.5% ⟶ ⚡优先费 🛡⌄`；100% 追加自绘破盾、数值转 warning 色 | 破盾态测试 + 320dp 不溢出测试 |
| 数字只留输入框 | 删掉滑点/优先费标题行右上角的两处 `Text` | `find.text('30%')` 全页仅 1 次 |
| 优先费也能改 | 统一 `_valueRow`：滑条 + 输入框，0–2 SUI 自动收敛 | 输入 9 → 收敛 2.0 |
| 滑条跟手 | `ValueNotifier` + `ValueListenableBuilder`，拖动帧不 `setState` | 源码护栏：两个 `_onXxxChanged` 函数体内禁止 `setState` |
| 兑换页平替打狗页，只差默认值 | `defaultMode` 三页统一 `manual`；默认 0.5 / 30；持久化 key 升 `v3` | slippage_test 默认值组 |

### 33.2 附带修正

- `minAmountOut` bps clamp `9999 → 10000`：100% 应精确得 0，此前残留 1（假保护）。
- 网络费从收起摘要移到展开态，避免与优先费混淆。
- `cap` 只作自动档异常值兜底，默认 100。

### 33.3 实测

- `flutter analyze` **零问题**；`flutter test` **530 / 17 / 0**（比 §32 的 520 多 10 项）。
- 交付包重新构建，仍默认只出 arm64-v8a 签名包。
- 顺带修掉 `build_apk_by_abi.sh` 里残留的 `pipefail + grep -q` SIGPIPE 误报
  （`release.sh` 上轮改好了，但它调用的这个脚本没改，导致完整构建必定报一次
  「缺少 libmovec.so」）。两个脚本现在都有护栏测试锁住。

### 33.4 口径说明（不含糊）

- 100% 是**允许**的（用户明确要求），但 100% 时 `min_amount_out = 0`，
  等于接受任何成交价；UI 用破盾 + 文案明示风险，而不是偷偷把滑条上限砍到 50。
- 滑点/优先费的输入框都是在 `onChanged` 里即时写回 model；滑条拖动期间只走本地
  `ValueNotifier`，松手才回写 —— 因此拖动不触发父级重算报价。
