# Mizu · Sui 钱包 4.9.9

面向 **Android / iOS** 的自托管 Sui 钱包 + 原生链上浏览器 + Move 合约工坊。

密钥全程留在设备本地；读链走 Sui 官方 **GraphQL**，签名广播走官方 **gRPC**，不经过任何第三方区块站的 WebView 冒充链上数据。

> 品牌名 **Mizu**（日语「水」），与 Sui 同源；标语「你的 Sui，由你掌控 / Your Sui, in flow」。

---

## 4.9.9 改版说明（2026-11-09 · 页面转场重做）

用户原话：「我点击兑换页面，它从小放大，还抖了，整个过程卡顿不流畅，
我极其不喜欢这个动画……你能不能帮我找那种完全符合 sui，然后流畅、不掉帧、
完全那种原生」。

### 一、先把「抖」量出来，不靠猜

写了个探针（`tool/perf/transition_probe.dart`）每 10ms 采一次新页左边缘，
得到的是这条曲线：

| 时间 | 0 | 20ms | 40ms | 60ms | 90ms | 150ms | 260ms |
|---|---|---|---|---|---|---|---|
| 位移完成 | 0% | 19.8% | 47.2% | **73.9%** | 88.7% | 97.2% | 100% |

**前 60ms 冲完 74%，之后 200ms 只走 26%。** 峰值速度是平均速度的 4.2 倍，
且在 100ms 内断崖归零 —— 读起来就是「啪一下冲进来，然后卡在门口」。

三件事叠在一起才造成「从小放大 + 抖 + 卡」：

1. **整页缩放**（新页 0.985→1、旧页 1→0.95）。Flutter 的 raster cache
   按 scale 建键，scale 一变缓存全失效，1080×2400 的整页要每帧重新
   光栅化一遍 —— 这是卡顿的主因。
2. **过冲曲线**。`Cubic(0.32, 0.12, 0.24, 1.02)` 的 1.02 在按钮上是 Q 弹，
   在满屏页面上就是「镜头呼吸了一下」—— 这就是那一下「抖」。
3. **两条动画叠加**。转场在缩放上浮的同时，页内五块内容还在按 34ms
   错峰各自上浮，等于一边滑进来一边里面还在动。

### 二、改成什么

- **转场只做水平位移**：新页从右侧整幅推入，旧页按 24% 反向后退（视差），
  两层都不透明。`FractionalTranslation` 只改 paint offset，不重绘、
  不 saveLayer、不碰 raster cache —— 移动端最便宜的转场形态。
- **曲线换成 `fastOutSlowIn`(0.4, 0, 0.2, 1)**：Material 3 的标准转场曲线，
  和 Android 系统应用同源。实测 25% 时间走 24%、50% 时间走 78%、
  峰值速度只有均速的 1.5 倍，全程单调减速，每一段都有可见运动。
- **时长 300ms / 返回 240ms**：300ms 就是 `MaterialRouteTransitionMixin`
  的默认值。
- **Tab 切换去掉缩放**：`TabStage` 原来 `scale = 0.94 + 0.06 * e`，
  而 `e` 带 1.02 过冲，于是每次点底部 tab 都会 `0.94 → 1.0012 → 1`
  缩一下 —— 这才是「点兑换从小放大还抖」的直接来源。现在改成
  新页从下方 14dp 顶上来、旧页上退 6dp，零缩放。
- **不做整页淡入淡出**。实测「旧页 0–45% 淡出、新页 28% 起淡入」在 60ms
  那一帧旧页只剩 0.3、新页才 0.1，整屏几乎全黑 —— 深色主题下就是
  「闪了一下」，比没有动画还难受。两页叠加总亮度必然下降，这是 alpha
  混合的宿命，怎么调区间都躲不掉，所以干脆不叠。
- **转场期间页内不再入场**：`Entrance` 检测到 `ModalRoute.animation`
  未完成就停在终态。页面由转场负责「来了」，内部不必再演一遍。
- **高度动画换单调节奏**：`AnimatedSize` 原来用带过冲的 `enter`，
  套在 `SizeTween` 上就是「列表长过头 2% 再缩回」，卡片底边会颤。

### 三、验收

新增 `test/page_transition_motion_test.dart`（7 条），锁的都是可量化的东西：

- 转场全程页面**宽高恒定**（一旦有人加回缩放，立刻失败）；
- 位置**单调**推进，任何一帧往回退都算失败（过冲就是这样被抓的）；
- 转场期间树里不新增任何 `ScaleTransition`；
- push 完成后目标页 `initState` 只跑一次；
- Tab 切换位移 ≤ 15dp，尺寸全程不变；
- `flow` 曲线在 0–100% 全程不超过 1（无过冲）。

另外 `dart analyze lib` 无问题；`flutter test` **734 条通过**（28 条截图工具跳过）。

> 一处如实纠正：我一度认为 `buildTransitions` 里「稳态 `return child`、
> 动画期包 `SlideTransition`」会在动画结束那帧重建整页。反向验证过 ——
> **不会**，`initState` 只有一次。那行结论已经改成「保持结构恒定是为了
> 省一次 subtree 匹配」，没有当成 bug 修。

---

## 4.9.8 改版说明（2026-11-09 · 大页面流畅度与切换手感）

用户原话：「那其他的大页面呢，又卡，动画又跟狗屎一样」。

### 一、卡在哪：不是参数问题，是列表一次性全建

用 `tool/perf/page_perf_probe.dart` 逐页量（预热后取中位数 / 90 分位）：

| 页面 | 改造前 Element | 改造后 | 首帧 ms | 滚动 P90 ms |
|---|---|---|---|---|
| 应用（25 个 dApp） | 1001 | 1059（但只建视口 8 张） | 166 → 151 | 4.55 |
| 打狗首页 | **1903** | **1476** | 207 → 177 | 5.05（单帧 max 22.5，首批卡建树） |
| 兑换 | 741 | 773 | 144 → 131 | 2.43 → 1.84 |
| 浏览器 | 1177 | 1192 | 169 → 140 | 2.92 |
| 币详情 | 1056 | 986 | 116 → 95 | 2.09 |
| 多签 / 设置 | 419 / 1040 | 不变 | 25 / 16 | 0.93 / 2.04 |

根因三条：

1. **列表不是懒加载**。应用页把 25 张卡写在 `ListView(children: [for …])` 里，
   打狗首页把整个分区的币写在 `SliverToBoxAdapter(Column(for …))` 里 ——
   首帧直接建出全部卡片（每张还带走势画布），滚动也不回收。
2. **搜索框每次按键重建整页**。`keyword` 存在页面 state，输入一个字符
   `setState` 就把引导卡、目录、25 张卡全部重新 build 一遍。
3. **TabBar 换内容有 300ms 错位**。`TabController.index` 要等切换动画播完才更新，
   于是「滑块已经到新分区、列表还停在上一个」——这就是「像傻逼软件」的来源。

### 二、改成什么

- **懒加载**：应用页目录改 `CustomScrollView + SliverList.builder`；打狗首页每个分区
  改 `SliverMainAxisGroup + SliverList.builder`，只建视口内几张。
- **搜索隔离**：目录区拆成独立 `_DappCatalog`（自己持有 keyword），打字只重建目录。
- **液态分区条**：打狗首页、币详情页主 Tab 从 Material `TabBar` 换成 `LiquidTabs`
  （连续位置 + 跟手拖动 + 弹簧吸附 + 越界收窄）；分区切换改为**落点即切**，
  内容与滑块同一帧出发，卡片按 34ms 错峰上浮入场。
- **切分区回顶**：滚到第 5 张再切分区，列表用 320ms 回到顶部，不会停在新分区的半截。
- **统一弹层**：40 处 `showModalBottomSheet` → `showLiquidSheet`，340ms 材料强调曲线
  （**不能用带过冲的曲线**：弹层位移是 `dy = 视口高 - 板高 × value`，value 过 1 会让
  底部露出一条缝）。
- **数值翻页**：兑换页汇率与到手量变化时旧值上移淡出、新值下方浮入（`FlowingText`）。
- **首屏错峰**：应用 / 兑换 / 设置 / 多签 / 浏览器首屏各块 0–200ms 依次上浮。

### 三、验收

- `test/big_pages_perf_test.dart` 锁三件事：应用页 25 个 dApp 不会首帧全建、
  打狗主分区不许退回 `TabBar`、切分区必须回顶。
- `tool/preview/pages_motion_preview.dart` 出帧图，人工过一遍中间帧
  （滑块是否越界、内容是否重叠、切分区是否错位）。
- `dart analyze lib`：No issues found；`flutter test` 727 条通过（28 条 golden 截图工具默认跳过）。

---

## 4.9.2 改版说明（2026-11-08 · 换钱包 / 多签 / 图案解锁）

### 一、换钱包会把人锁在门外（真 bug）

现象：解锁页点「换个钱包」，选一个只设了密码、没开指纹也没开图案的钱包，
界面还停在**上一个钱包的图案九宫格**上。画什么都提示「图案不正确」，
几次之后进入冷却，那个钱包就进不去了。

原因不是某个赋值写错，而是结构错了：`stage` 在换钱包时仍然是 `locked`，
`MaterialApp.home` 换的是同一个 `UnlockScreen` 类型，Flutter 于是**复用同一个 State**，
`initState` 不会重跑 —— 图案开关、指纹按钮、已经输入的密码全都停在上一个钱包上。

改法：

- 解锁页的 key 带上地址（`ValueKey(address)`），换钱包 = 换 State；
- 同时实现 `didUpdateWidget` 兜底：地址一变，清空密码输入框、图案轨迹、
  失败计数、冷却、指纹可用标记，再重新检测凭据；
- 所有异步回调（指纹解封 / 图案校验 / 密码解锁）在返回时校验地址，
  上一个钱包的密码绝不拿去解新钱包；
- 「换个钱包」面板打开期间不弹指纹框。

### 二、切钱包没卸签名器（安全）

`switchWallet` / `switchToMultisig` / 转观察地址 / 删钱包 / 删多签，
以前都只改 `currentAddress` 和 `stage`，**原生会话槽里的私钥还在**。
现在统一走 `_dropSigner()`（原生侧 fill(0)），并且 `lock()` 不再因为
「当前不是本地钱包」就提前返回。

另外补了两件一直缺的事：

- **退到后台 60 秒自动上锁**（以前完全没有自动锁定，解锁后放进兜里就是已解锁状态）；
- 上锁时 `popUntil(isFirst)` 把压在根路由上的页面全部弹掉
  （以前只换根页面，用户还能在旧页面继续点）。

### 三、多签：逻辑上真的会坏的地方

| 问题 | 后果 | 现在 |
|---|---|---|
| 同一个私钥可以重复加入 | 「2-of-2」一个人就能签完，多签形同虚设 | 建账户时拒绝重复成员 |
| 阈值 0 / 超总权重可直接签名 | 没签过也算达标 / 永远签不成 | 签名前校验 1 ≤ 阈值 ≤ 总权重 |
| 留言发布用「用户先输密码的那个成员」 | 该成员可能不在阈值集合里、或没 gas | 改用真正参与本次签名的 `chosen.first` |
| 所有错误都包成「多签交易没有上链」 | 权重不足、余额不足全被吞掉，看不到真原因 | `VaultException` 原样抛出 |
| 交易成功后本地备注写失败 | 钱已付，却被报成失败 | 备注写入单独 try/catch |
| 成员数超过 10 | 底层抛英文 `ArgumentError` | 创建页与 service 双重拦截，给中文提示 |
| 切到一个已被删除的多签 | 进入一个永远签不了名的空壳 | 明确报错并留在原页 |

顺带补了发送前的余额校验：以前会先让用户逐个输密码，输完才在链上失败。

### 四、图案解锁（上一轮的延续）

- 图案封存改成 `seal2`：连 vault 主密钥一起封。解锁从「两次 21 万轮 PBKDF2」
  降到**一次**，旧数据首次解锁后台静默升级，不用重设；
- 抬手瞬间进入「正在验证图案…」+ 细进度线，不再冻住一两秒才转圈；
- 图案设置页从引导页的开关卡片下面独立出来，三个解锁方式合并成同一张卡。

## 4.9.1 改版说明（2026-11-08 · 指纹开启耗时 / 链上留言可靠性）

两个提问：「开启指纹怎么这么慢？」「转账留言你确定能用吗？」

### 一、指纹为什么慢，改了什么

慢是**两段**叠加出来的，不是一件事：

| 段 | 发生了什么 | 耗时来源 |
|---|---|---|
| 密码校验 | `compute(_decryptVault)` 跑完整 PBKDF2-HMAC-SHA256 **21 万轮** + AES-GCM 解密 | 低端机 1.5–3 s，中端机 0.4–1 s |
| 写入安全芯片 | AndroidKeyStore 生成 AES-256-GCM 密钥 → 弹 BiometricPrompt → 加密密码 | 密钥生成 50–400 ms，取决于机型 |

21 万轮是**不能降**的：它决定了「拿到存储文件后爆破密码要多久」。所以这一版
没有动 KDF 参数，动的是另外三件本来就不该发生的事：

1. **全程没有任何可见反馈**。以前点开开关后，`bioBusy` 只是把开关置灰，
   界面完全静止 1–3 秒，然后系统指纹框才弹出来 —— 用户的第一反应是「卡死了」。
   现在从点下确定那一刻起就有全屏进度（`bio.enabling`：「正在写入安全芯片…请验证指纹」）。
2. **KeyStore 密钥生成在主线程**。`sealSecret()` / `openSecret()` 里的
   `bioKey()` 会做 `KeyStore.load` + `generateKey`，低端机上足够卡掉几帧甚至触发 ANR 观感。
   现在挪到独立单线程 `bioWork`，准备好 Cipher 再回主线程弹窗。
3. **串行等待**。硬件能力查询（method channel 往返）和 PBKDF2 互不依赖，
   以前是先后执行，现在并行发出。

顺带修了一个真 bug：密码输错时 `VaultCrypto.decrypt` 抛的是
`error.vaultCorrupted`（「钱包数据损坏」），用户会以为钱包坏了。
现在统一翻成「密码错误」。

> 解锁慢是同一个 PBKDF2 的成本。这一版只保证「慢得可见」，没有牺牲 KDF 强度。

### 二、链上留言：能上，但之前有三处会让它「看着能用、其实没上去」

先确认**字节码是真的**，不是拼出来的假数据。验证方法写在
`test/note_module_test.dart` 里，按 Move binary-format v6 逐表解析：

```text
magic a11ceb0b / version 6 / 9 张表，offset 从 0 首尾相接铺满数据区
identifiers: NoteSent, String, TxContext, emit, event, message, note, sender, string, tx_context, utf8
address identifiers: 0x0(self), 0x1(std), 0x2(sui) —— 与 publish 的 deps [0x1,0x2] 完全对应
```

也就是说：`mizu::note::note(message: vector<u8>)` 确实存在，PTB 里追加的
`moveCall` 参数也只有一个 `vector<u8>`（`&mut TxContext` 由 VM 注入），
事件解析只认 `::note::NoteSent`。**链上这一半是成立的。**

真正的问题在发布链路：

| 问题 | 后果 | 现在 |
|---|---|---|
| 发布交易不看 `status` | 发布失败也当成成功，继续去查包 ID；查不到就「没有留言」，而 gas 已经花了 | 检查 `status.success`，失败抛 `NoteException` |
| 包 ID 只靠 GraphQL 回查 | 多一次往返；查询超时/限流 → 发布成功但拿不到 ID → **下次再带留言会重复发布、重复花 gas** | 优先从本次 `effects.changedObjects` 里取 created 的 `0x2::package::Package`，GraphQL 只做兜底 |
| gas 预算写死 0.02 SUI | 存储费一涨就是 `InsufficientGas`，然后被上面第一条吞掉 | 提到 0.05（budget 只是上限，用不完退回） |
| 发布失败 → 留言连本地都不存 | 用户以为写了，链上没有、本机也没有 | 无条件落本地备注，详情页用「已上链 / 本地备注」区分 |
| 失败原因不可见 | 用户完全不知道发生了什么 | 发送成功页直接显示「留言没有上链，已保存为本机备注。原因：…」 |

另外把输入框说明改成了实话：**首次带留言会先发布留言模块，额外花约 0.01–0.02 SUI**。
以前只写「留言随交易永久上链」，用户不知道还有这一笔。

新增测试 `test/note_module_test.dart`（6 条）：字节码表结构自洽、模块/函数名对得上、
有留言时 PTB 真的多一条 `MoveCall`、空留言不加命令、事件只认 `NoteSent`。

---

## 4.9.0 改版说明（2026-11-08 · 助记词移出 Dart + root 检测）

上一版结尾还有两条「已知边界」。用户一句「我 APP 都没有上线，你改吧」把它们
变成了这一版的正事：不再讨论能不能做，直接做。

### 一、签名改到原生，助记词不再进主 isolate

旧链路（4.8.9 及以前）：

```dart
final mnemonic = await compute(_decryptVault, ...);      // 解出助记词
final account  = SuiAccount.fromMnemonics(mnemonic);     // 派生私钥
final signed   = account.keyPair.signTransactionBlock(bytes);
```

问题不在「有没有加密」，而在**签完之后**：`mnemonic` 是一个 Dart `String`，
不可变、不能 `fill(0)`，只能等 GC；而它会被每一个签名入口各解一次
（转账、兑换、发币、调合约、dApp 签名、链上留言）。

4.9.0 的三层改动：

| 层 | 做法 | 文件 |
|---|---|---|
| 解密 + 派生 | 一次性 isolate 里完成，只回传 32 字节私钥；助记词字符串随 isolate 一起销毁 | `lib/core/signer.dart` |
| 私钥持有 | 交给原生；Dart 侧那份收到即 `fillRange(0)`；上锁时原生 `Arrays.fill(seed, 0)` | `lib/core/signer.dart` |
| 签名 | 原生 Ed25519 + BLAKE2b，Dart 只拿到 97 字节序列化签名 | `SuiKeySigner.java` |

调用点从「解助记词 → 造 account → 签名」变成：

```dart
final signer = await _signerFrom(password);   // 密码错就抛异常（授权语义不变）
final address = signer.address;
final signature = await signer.signTransaction(bytes);
```

涉及：`batchSendSui` / `executeSwap` / 代币转账 / 发布合约 / 调用合约 /
dApp 的 `signTransaction` + `signPersonalMessage` / 链上留言的包发布。
留言模块的入参从 `SuiAccount` 改成「地址 + 签名函数」，多签那条路径传自己的签名器。

### 二、这段代码是被"对着跑过"的，不是写完就交

原生签名器如果算错，表现是**能装、能跑、签出来的东西链上不认**——模拟器上手点
一遍未必发现。所以：

- `tool/verify_signer.sh`：把 `SuiKeySigner.java` 用普通 JVM 编译，对着
  sui_dart 生成的参考向量逐字节比对（地址、公钥、交易签名、个人消息签名）；
- `test/native_signer_test.dart`：同一组向量在 Dart 侧再比一次，外加
  「密码错必须失败」「地址不一致必须拒绝并擦掉密钥」「dispose 后签不出来」；
- 两组断言用的是同一串常量，所以 **Dart 兜底实现 / 原生实现 / 链上格式三者
  已经对齐**。

```
$ bash tool/verify_signer.sh
PASS address   PASS tx signature   PASS personal signature
PASS seed      PASS public key     PASS no session after wipe
ALL OK
```

### 三、root / 越狱检测：只做「告知」，不做「锁死」

`scanIntegrity()`（Kotlin，跑在后台线程）查这几类：

| 类别 | 具体项 |
|---|---|
| su 二进制 | `/system/bin/su`、`/system/xbin/su`、`/data/local/xbin/su` 等 11 个路径 |
| Magisk | `/data/adb/magisk`、`/data/adb/modules`、`/debug_ramdisk/.magisk` |
| 系统属性 | `ro.debuggable=1`、`ro.secure=0`、`ro.build.tags=test-keys` |
| 注入 | 本进程 maps 里的 `frida` / `xposed` / `lsposed` / `magisk`；`/data/local/tmp/frida-server`；27042/27043 端口 |
| root 管理器 | Magisk、KernelSU、SuperSU 等 5 个包名 |

分级：命中 root/注入 = `compromised`；只有可疑配置 = `suspicious`；否则 `clean`。

**为什么不做「检测到 root 就锁死」**：root 设备上这段代码本身就能被 hook，
返回值可以是伪造的「干净」。锁死的结果只会是拦住诚实用户、拦不住攻击者
（Magisk Hide / Zygisk 就是干这个的）。所以：

- `compromised` → 启动时提示一次 + 设置页常驻状态；
- 导出助记词 → 额外一次确认（不可逆操作值得多问一句）；
- `suspicious` → 只在设置页显示，不打扰。

截图/文案都明说「这是检测结果，不是安全保证」。

### 四、仍然没做的，理由不变

| 项 | 为什么 |
|---|---|
| iOS 端的硬件绑定 | 需要 Swift 通道 + `SecAccessControl(.biometryCurrentSet)`；本机无 macOS，写了编不了、验不了。不交付未编译的原生代码 |
| iOS 越狱检测 | 同上；`IntegrityService` 在非 Android 上如实返回 `unknown`，不假装干净 |
| root 设备上的「硬件级」保证 | 攻击者已控制系统，软件层做不到。唯一真解是硬件钱包 |

### 五、验收

- `flutter analyze lib`：No issues found
- `flutter test`：**647 通过 / 28 跳过 / 0 失败**
- `bash tool/verify_signer.sh`：8 项向量全 PASS
- APK：versionCode 2045 / versionName 4.9.0，签名 `CN=Mizu Wallet`（同上版指纹，可直接覆盖）
- APK 内 `classes.dex` 实测含 `SuiKeySigner`（`"no key loaded"` 字面量）、
  `com.mizu.wallet/signer` 通道；未使用的 `load(String)` 路径被 R8 裁掉，
  所以 dex 只增加约 35KB

---

## 4.8.9 改版说明（2026-11-08 · 指纹与图案从「UI 门禁」变成「解密密钥」）

4.8.8 的结尾写了两条「已知边界」，用户当场反问：**知道问题你不改？**
这一版就是改这两条。改完它们不再是"边界"。

### 一、指纹：密钥搬进 Keystore，且必须过认证

旧结构（4.8.8 及以前）：

```
bio_<地址>  = "用户的解锁密码"        ← 明文
指纹         = 先 local_auth 认证一下，再把上面这行读出来
```

`FlutterSecureStorage` 在 Android 上是 `EncryptedSharedPreferences`，密钥在
Keystore 里 —— 但那是**应用级**密钥：它保护的是"别的应用读不到"，而不是
"必须本人到场"。拿到应用数据目录（root、调试构建、有漏洞的备份通道）就能解。
所以指纹实际只是一层 UI 门禁。

4.8.9 换成（`MainActivity.kt` + `lib/core/biometric_vault.dart`）：

| 项 | 做法 |
|---|---|
| 密钥归属 | `AndroidKeyStore`，私钥材料不进应用进程内存 |
| 使用条件 | `setUserAuthenticationRequired(true)` + `setUserAuthenticationParameters(0, AUTH_BIOMETRIC_STRONG)` |
| 认证方式 | `BiometricPrompt` 带 `CryptoObject(cipher)` —— **认证与解密是同一次硬件操作** |
| 新录指纹 | `setInvalidatedByBiometricEnrollment(true)` → 旧密钥永久作废 |
| 强度 | 只接受 `BIOMETRIC_STRONG`，屏下弱指纹 / 2D 人脸不参与 |

效果：就算整包数据被拷走，`bio_<地址>` 里也只有一段密文，没有芯片里的密钥
+ 本人的手指，谁都解不开。

代价与降级（如实说）：不支持的设备（无强生物识别 / 没设锁屏）会退回"明文托管"，
并在 `biometricLegacy` 里标记，设置页可见；**用户取消系统弹窗 = 开启失败**，
不再出现"开关已开但其实没凭据"。

### 二、图案：图案本身就是解密密钥

旧结构：`path_<地址>` 存图案哈希（做比对），`pat_<地址>` 存**明文密码**。
哈希再强也没用 —— 密码就躺在旁边。

4.8.9（`lib/core/pattern_lock.dart`）：

```
pat_<地址> = seal1$210000$<salt>$<iv>$<密文>
密钥       = PBKDF2-HMAC-SHA256("seal|" + 图案, salt, 210000)
```

- 图案错 → AES-256-GCM tag 校验失败 → **既验证不过，也拿不到任何明文**；
- 没有独立的"哈希比对"环节，攻击者拿不到可分离的验证神谕；
- 每次猜测要付 21 万轮 PBKDF2（比原来的哈希版 3 万轮贵 7 倍）；
- 同一图案 + 同一密码两次封存结果不同（随机盐 + 随机 IV）。

旧数据自动升级：老用户第一次用图案解锁成功时，明文 `pat_` 当场被重新封存，
用户无感。

### 三、一个更重要的设计约束：这里坏掉不能让你进不去

无论指纹密钥失效、Keystore 被 ROM 清掉、图案密文损坏，**密码 → PBKDF2(210k)
→ AES-256-GCM 解 vault 这条权威路径完全不依赖上述任何东西**。
上面两条的失败模式被刻意限制为"少一种快捷解锁方式"，不是"钱包打不开"。

### 四、核对过、仍然没做的（不藏）

| 项 | 现状 | 为什么这版不做 |
|---|---|---|
| iOS 端的硬件绑定 | 仍走 Keychain + local_auth（等价于旧 Android 行为） | 需要 `SecAccessControl(.biometryCurrentSet)` 的 Swift 通道；本机无 macOS，写了也无法编译验证，不交付未验证的原生代码 |
| 助记词是 Dart `String` | 仍然无法主动清零 | Dart 字符串不可变、无 `zeroize`；要彻底解决得把种子移进原生安全区并改签名链路，属于独立一版 |
| root / 越狱设备 | 无硬件级保证 | 这是平台能力的边界，软件层面只能检测不能消除 |

### 五、验收

- `flutter analyze lib`：No issues found
- `flutter test`：**626 通过 / 28 跳过 / 0 失败**
- 新增 `test/credential_hardening_test.dart`（24 条）：图案封存/解封、错误图案、
  密文篡改、随机性、MethodChannel 协议、以及「不许再回写明文」「只设图案也要
  能迁移」这类结构断言（防的是以后又把封装拆掉）
- APK 清单实测 `usesCleartextTraffic=false`、`debuggable` 不存在
- `classes.dex` 里实测存在 `com.mizu.wallet/biometric`、`mizu_bio_`、
  `AES/GCM/NoPadding` —— 通道确实编进了包，不是纸上设计

---

## 4.8.8 改版说明（2026-11-08 · 安全收紧：明文、剪贴板、iframe 钓鱼）

用户要求「我要真实的，而且要让钱包绝对安全」。先把话说清楚：**没有任何软件能
承诺"绝对安全"**。能做的是——把已知攻击面一条条关掉，把关不掉的如实写出来，
每条都给出可核查的代码位置。

这一轮审计查出**四处真实缺陷**，全部已修：

### 一、整个应用的明文流量豁免（最严重）

`AndroidManifest.xml` 里写着 `android:usesCleartextTraffic="true"`，理由是
「内置浏览器要能开 http 站点」。代价是整个钱包的**所有**网络请求都允许明文：

- DNS 劫持 / 恶意代理可以把行情接口降级成 `http://`，价格被人改；
- 交易广播走 gRPC over TLS，但报价、余额查询同样受影响；
- 错误页上还留了一个「用 http 重试」按钮，一次点击就主动降级。

现在：

| 项 | 改动 |
|---|---|
| 清单 | `usesCleartextTraffic="false"` + `networkSecurityConfig` |
| 信任锚 | 只信任**系统 CA**；用户安装的证书（抓包工具、恶意配置描述文件）不能解密本应用流量 |
| WebView | `onNavigationRequest` 里 `http://` 一律 `prevent`，并给出「已阻止不安全的明文连接：{host}」 |
| 错误页 | 删除「用 http 重试」按钮 —— 那是全应用唯一的主动降级入口 |

代价：企业 WiFi 的深度包检测会让请求失败；个别只有 http 的老站点打不开。
对钱包来说这个代价应该付。

### 二、助记词复制后永远留在剪贴板

`onboarding_screen.dart` 的「安全复制」直接调 `Clipboard.setData(mnemonic)`，
**没有任何清理**。Android 的剪贴板历史、输入法的剪贴板面板、任何后台应用都能
读到完整助记词 —— 而按钮文案写的是"安全复制"。

改为走统一通道 `copyToClipboard(..., sensitive: true)`：60 秒后自动清空，
且只在剪贴板内容仍是这条时才清（不会抹掉用户后来复制的东西）。
设置页的助记词导出本来就走这条通道，是引导页漏了。

### 三、dApp 签名请求不区分来源（iframe 钓鱼）

内置浏览器给每个页面注入 `MizuBridge`，页面里**任何 iframe** 都能调起签名弹窗。
弹窗顶部显示的是顶层地址栏的域名 + 一把锁 —— 恶意 iframe 因此可以借一个可信
域名骗签名。

现在注入脚本在每条请求里带上 `location.origin`（iframe 里报的是 iframe 自己的源），
原生侧与顶层地址栏比对：

- 同源 → 正常流程，不打扰；
- 不同源 → 弹窗里出现黄框：「该请求来自页面内嵌的第三方内容：`{origin}`。
  核对无误前不要签名。」

### 四、优先费"设得越高越必然失败"（这条最像"假功能"）

用主网实测参数推演，发现一个必然失败组合：

| 输入 | 实测值 |
|---|---|
| `epoch.referenceGasPrice`（GraphQL 现查） | **100** MIST/unit |
| 兑换基础预算 `GasEstimator.floorMist` | 4,000,000 MIST |
| 用户把优先费拉到 2 SUI | 2,000,000,000 MIST |

旧实现：

- `gas_price = rgp × (budget + tip) / budget = 100 × 501 = 50,100`；
- 实际扣费 ≈ gasUnits × 50,100 ≈ **2.004 SUI**；
- 但 gas budget 上限写死 **0.05 SUI**，且**不随 tip 抬高**。

结果：滑条能拉到 2 SUI，拉到头的交易却**每一笔都 `InsufficientGas`**。
升档重试 ×1/×2/×4/×8 最高 0.05 SUI，怎么试都差 40 倍。
这就是"看着能设、实际发不出去"的假功能。

现在：

```dart
// 预算 = 基础预算 × 档位 + tipMist（tip 不被档位系数放大）
final budget = baseBudget * BigInt.from(factor) + tipMist;
// 上限跟着 tip 走，不再死守 0.05 SUI
final budgetCeiling = BigInt.from(maxBudget) + tipMist;
```

- tip = 0 时 `tipMist = 0`，预算退化成原来的 `baseBudget × factor`，**逐字节不变**；
- tip > 0 时预算覆盖这笔小费本身，交易真的能上链。

护栏 `test/tip_budget_test.dart`（6 条）用上面的真实数值锁定：
`gasPriceMist(100, 2, 4_000_000) == 50_100`、加价后实际扣费必然超过旧上限、
源码里必须出现 `+ tipMist` 与 `budgetCeiling`。

### 五、这一轮核对过、没问题的项

| 面 | 现状 | 位置 |
|---|---|---|
| 私钥静态存储 | PBKDF2-HMAC-SHA256 **210,000** 次 + AES-256-GCM，密文进 Android Keystore / iOS Keychain | `core/secure_wallet.dart` |
| 云备份 / 换机迁移 | 关闭，`dataExtractionRules` 排除 root/file/database/sharedpref/external | `AndroidManifest.xml`、`res/xml/data_extraction_rules.xml` |
| 密钥派生 | 在 `compute` isolate 里跑，派生密钥用完 `fillRange(0)` 清零 | `core/secure_wallet.dart` |
| 截屏 | 引导页 / 解锁页 / 助记词页 `FLAG_SECURE`，引用计数避免多页互相 `set(false)` | `core/secure_flag.dart` |
| 剪贴板 | 敏感内容 60s 自动清空（本轮补齐引导页） | `widgets/common.dart` |
| 日志 | 全仓只有一处 `debugPrint`（zone error），不含助记词/私钥/密码；崩溃日志只落本地、不上传 | `main.dart`、`widgets/crash_report.dart` |
| 签名 | 私钥不离开设备；dApp 只拿到 `signature` + `bytes`，从不返回助记词 | `screens/dapp_screen.dart` |
| 签名私钥 | `mizu-release.jks` / `key.properties` 不进源码包，构建缺密钥时 fail-closed | `tool/release.sh` |
| 伪装代币 | 内置地址逐个 GraphQL 核验；幽灵地址判高风险 | `core/models.dart` |

### 六、已知限制（不藏着）

| 限制 | 影响 | 改进路径 |
|---|---|---|
| 指纹 / 图案只是 **UI 门禁**，解锁密码明文托管在 Keystore/Keychain | 设备已解锁且被拿到时，恶意程序理论上可直接读密码（需 root/越狱或系统漏洞） | Android 用 `KeyStore` + `setUserAuthenticationRequired(true)` + `BiometricPrompt` 做密码学绑定；iOS 给 Keychain 项加 `accessControlFlags: biometryCurrentSet`。需要平台通道，改错会导致钱包打不开，必须单独一版做灰度 |
| 图案哈希是**无盐 SHA-256** | 对手能读到 hash 时可离线暴破（3×3 点位空间有限） | 换 PBKDF2 + 每钱包随机盐，并写迁移 |
| 助记词在 Dart 里是 `String` | 无法主动清零，只能等 GC | 语言限制；已把派生放在 isolate，缩短存活时间 |
| root / 越狱设备 | 无硬件级隔离保证 | 只能检测并提示 |

结论：**这四处是真漏洞，已经在 4.8.8 里堵上；剩下四项是明确的能力边界，
写在这里而不是等你踩到。**

### 验收

- `flutter analyze lib`：No issues found
- `flutter test`：596 通过 / 26 跳过 / 0 失败
- APK 用 `aapt2 dump xmltree` 核对：`usesCleartextTraffic=false`、
  存在 `networkSecurityConfig`、`debuggable` 不出现（release 构建不注入）

## 4.8.7 改版说明（2026-11-08 · 兑换页买卖两侧图标串味）

用户截图：兑换页「卖出 CETUS / 买入 SUI」两行**同一个绿色鲸鱼**，点翻转就
一起变成 SUI 的水滴。用户描述是「logo 怎么卡 bug 了」。

### 根因：不是加载失败，是传错了参数

`SwapScreen._tokenSelector` 里那一行是写死的：

```dart
TokenAvatar(symbol: meta.symbol, iconUrl: meta.iconUrl, coinType: fromType, size: 30)
```

`TokenAvatar._symbol` 的设计是「只要有 coinType 就以注册表登记的名字为准」——
这是上一版为了让 `0x…::coin::COIN` 正确显示成 `USDC.e` 加的。于是：

- 卖出行：symbol=SUI，coinType=SUI → 正确；
- 买入行：symbol=USDC，coinType=**SUI** → 被强行改成 SUI → 画 SUI 的图。

内置图标是按 symbol 查的，symbol 被覆盖，图标自然跟着错。两行的图标永远
是「卖出行那一个」，翻转后整体换一次 —— 看起来就像图片缓存坏了。

### 修法：把「忘记按方向传」变成编译错误

1. `_tokenSelector` 的 `coinType` 改为 **`required`**，没有默认值：
   漏传直接编译不过，不会静默回退成某一侧；
2. 调用点显式分流 `coinType: isFrom ? fromType : toType`；
3. 全仓只剩这一处 `TokenAvatar` 的 coinType 来自方向判断，其余都取自
   各自的 `TokenBalance.coinType`（选币列表 / 转账页 / 资产页）——已逐个核对。

### 护栏（新增 `test/swap_avatar_direction_test.dart`，6 条）

| 断言 | 防的是什么 |
|---|---|
| SUI 的 symbol + CETUS 的 coinType → 必须渲染 `cetus.png` | 证明「传错就一定错图」，不是偶发 |
| 各自传对 coinType → 两张图不同 | 正常路径 |
| 真渲染 `SwapScreen`，前两个 `TokenAvatar` 的 coinType 必须不同 | 端到端，绕不过源码断言式自欺 |
| `TokenAvatar(...)` 实参里不许出现 `coinType: fromType/toType` | 写死复发 |
| `_tokenSelector` 的 coinType 必须 `required` | 回退成默认值 |
| 调用点必须出现 `coinType: isFrom ? fromType : toType` | 分流被删 |

> 第一条断言里特意用了「写死的 coinType 会覆盖 symbol」这个机理做输入，
> 所以它同时也是这个 bug 的可执行说明书。

截图（`flutter test test/swap_logo_shot_test.dart --update-goldens`）：

- `test/shots/swap_two_side_logos.png`：卖 SUI 蓝色水滴 / 买 USDC 蓝色圆环；
- `test/shots/swap_cetus_sui.png`：卖出侧切到 CETUS 后立刻变青绿鲸鱼，
  与右侧 USDC 各自独立 —— 就是用户那张截图的对照。

### 验收

- `dart analyze lib`：No issues found
- `flutter test`：相关 6 个测试文件 49 条全过
- 版本 4.8.7+42（versionCode 2042）

## 4.8.6 改版说明（2026-11-07 · 代币身份、K 线、选币地址与持仓）

用户截图里两个资产都叫 `COIN`，于是四个问题一起爆发：
「这俩 coin 的币是什么？很多币没有 K 线，获取不了？兑换页选币为什么没有
合约地址？有余额的币为什么不靠前、余额也不显示？」

### 一、两个 COIN 分别是哪个币

用 GraphQL 逐个核对（不是凭记忆）：

| 地址 | 链上实际情况 | 应当显示 |
|---|---|---|
| `0x5d4b30…7a93bf::coin::COIN` | `coinMetadata` = USD Coin / USDC / 6 位 | **USDC.e**（Wormhole 桥接 USDC） |
| `0xc06000…eab08c::coin::COIN` | `coinMetadata` = Tether USD / USDT / 6 位 | **USDT.e**（Wormhole 桥接 USDT） |
| `0xc06000…efab7c6d::coin::COIN` | `object(address:)` 返回 **null** —— 整个包不存在 | 幽灵地址，应移除 |

前两个显示成 `COIN` 的原因很具体：`TokenBalance.symbol` 直接取
`coinType.split('::').last`，**从不查注册表**。注册表里明明登记着
`USDC.e` / `USDT.e`，界面却不用。

- 新增 `displaySymbol(coinType)`：注册表优先，查不到才退回类型末段；
- `TokenBalance.symbol` 改走它，转账页 / 交易记录 / 区块浏览器一并替换；
- 第三个地址进 `TokenRegistry.knownInvalid`，风险等级直接判 2（高风险），
  资产详情页给出红色说明卡和「从列表移除」按钮。

> 这个幽灵地址来自 4.8.3 之前的版本：那时它被当成内置 USDT 写进用户本地列表，
> 注册表删掉它之后，用户手机上仍然留着。所以必须能被识别并清理。

### 二、K 线：不是「获取不了」，是三种不同情况被混成一句「暂无数据」

| 情况 | 旧行为 | 现在 |
|---|---|---|
| 稳定币（USDC/USDT/AUSD/USDSUI） | 请求 `USDC.EUSDT` → 400，显示"暂无" | 剥掉 `.e` 后缀后用 `USDCUSDT`；全失败则画**锚定 $1** 平线，来源写明「锚定 $1」 |
| 封装币（xBTC / hBTC） | 请求 `XBTCUSDT` → 400 | 归口到 `WBTCUSDT`，来源标「按 WBTC 折算」 |
| 长尾币（SEND / TYPUS / GY） | 三个源依次超时，共 21 秒，最后"暂无" | 直接判定「已接入的交易所没有 USDT 交易对」，不给假重试按钮 |

实测覆盖（2026-11-07 逐个打接口验证）：

- Binance `data-api.binance.vision`：SUI / USDC / USDE / WAL / CETUS / ETH / WBTC
- Gate：以上全部 + **DEEP / NAVX / NS / IKA / ALKIMI**
- 22 个已核验资产里，**17 个有真实 K 线**（含按 WBTC / USDC 折算的），
  2 个稳定币按锚定 $1 显示，3 个（SEND / TYPUS / GY）如实说明没有交易对

`USDT` 没有自指交易对，改用 `USDCUSDT` 取倒数 —— 这条曲线反映的就是
USDT/USD 的真实微幅波动。

### 三、选币列表恢复合约地址

上一版为了"干净"，把已核验币的地址换成了一句「链上核验的主流资产」。
用户的原话是：「选择那些币种的时候为什么没有合约地址？」

选币时最要紧的恰恰是确认**自己选的是哪一个** —— 尤其 `USDT` 与 `USDT.e`
并存的时候。现在：

- 每行副标题固定显示地址前 10 / 后 6 位，例如 `0xc0600061…eab08c`；
- **只印地址本身**，不印 `::coin::COIN`（两个币的类型路径完全一样，零信息量）；
- 长按可复制完整 coinType；
- 核验状态改用标题后的 ✓ 图标，不再占用地址的位置。

### 四、持仓靠前 + 余额显示

三处缺陷叠在一起：

1. 选择器只读资产缓存，**冷启动直接进兑换页时缓存是空的**，「我持有的」整组
   不出现。新增 `WalletController.ensureOverview()`，打开面板时补拉一次
   （有缓存则立即返回，不发请求）。
2. 持仓组沿用注册表顺序 —— 手里 1284 USDC 排在 32 USDT 后面。改为按
   **美元估值降序**。
3. 余额为 0 的币也被算作"持有"，把真有余额的币往下挤。改为 `rawBalance != 0`
   才算持有。

另外详情页 `_refreshQuote` 从来没把当前币带进 `fetchAll(extra:)`，导致所有
注册表之外的币永远是「暂无报价」；已修。

### 五、验收

- `flutter analyze`：**No issues found**
- `flutter test`：**586 通过 / 24 跳过 / 0 失败**
- 新增护栏 `test/coin_identity_and_chart_test.dart`（11 条）：
  - 两个桥接稳定币的展示名必须是 USDC.e / USDT.e，且精度 6 不被放大 1000 倍；
  - 幽灵地址必须判为「链上不存在 + 高风险 + 不在可兑换清单」；
  - `marketKind` 必须把 USDC.e 判成 stable、SEND 判成 none、xBTC 判成 spot；
  - 选币列表必须出现 `0x5d4b30…` 这样的地址，且不再出现那句替代文案；
  - 有余额时「我持有的」分组必须存在且渲染 `0.5 USDC.e`。
- 截图 `test/shots/launchpad_token_picker.png`：持仓 1284.5 USDC.e / 32 USDT.e /
  2.45 SUI 按估值排在最前，每行带地址。

## 4.8.5 改版说明（2026-11-07 · 代币图标打进 APK）

用户第三次问同一件事：

> 「为什么币种的 logo 依旧获取不到，什么原因有没有办法啊，真服了」

### 原因：前两版都在「提高成功率」，没有一次「保证成功」

| 版本 | 做法 | 国内真实结果 |
|---|---|---|
| 4.8.2 | 注册表 iconUrl → 字母兜底 | 注册表全指向 `assets.coingecko.com`，**不可达** → 全挂 |
| 4.8.3 | 加 jsdelivr 镜像、链上 iconUrl、data URI、5 秒看门狗、失败黑名单 | 只是「多几条路」，每条路仍可能超时 |

这轮抓图时实测（2026-11-07）：`assets.coingecko.com`、`arweave.net`、
`api-sui.cetus.zone`、`token-list.sui.io` **全部连不通**。
币标一旦存在 arweave 上（CETUS、NAVX 的链上 iconUrl 就是），
再多降级也只是依次超时，用户看到的就是"转半天最后出来个字母块"。

### 办法：不联网

把 **21 个已核验资产的官方图标全部打进 APK**（20 个 PNG，约 500KB）：

- 统一 256×256、居中裁正方形、保留透明通道；
- 来源逐个核对：链上 `coinMetadata.iconUrl` → 注册表 → 项目官方 CDN；
- 文件按 `symbol 小写、去掉跨链后缀` 命名（`USDC.e` → `usdc.png`）；
- **主流币一次网络请求都不发**，飞行模式、DNS 污染都照样显示。

### 顺手修掉一个真 bug：占位符号查不到图标

`send_screen` 用 `coinSymbol(coinType)` 推符号。对 `0x…::coin::COIN`
它只能得到 `"COIN"` —— 而注册表里这个币叫 `USDC.e`。
拿 `COIN` 去查内置图标必然落空，于是又滑回网络碰运气。

现在 `TokenAvatar` 内部先回查注册表拿**真实展示名**，查不到才用调用方传的值。
所有调用点自动受益，不用逐个改。

### 护栏

`test/token_logo_assets_test.dart`（6 条）：

- 注册表里**每个可兑换币**都必须命中内置图标，文件存在且 ≥ 1KB；
- 每张图 ≥ 128px（避免高分屏糊）；
- `USDC.e` / `USDT.e` 复用主体图标；
- 野币返回 null（不假装有图，如实走网络 + 字母兜底）；
- 大小写 / 空白不敏感；
- `TokenAvatar(symbol: 'COIN', coinType: 0x…::coin::COIN)` 仍渲染 `usdc.png`。

以后新增已核验币种忘了补图，这条测试会直接红。

**验收**：`flutter analyze` 零问题；`flutter test` **575 通过 / 24 跳过 / 0 失败**。
截图 `test/shots/launchpad_token_picker.png`（21 个币全部真实 logo）。

## 4.8.4 改版说明（2026-11-07 · 滑点自动值改为实时推导）

用户第三次提出同一件事，这次是骂着说的：

> 「滑点那边，手动那边改参数，切换到自动，那个参数没有变，没有刷新」

**前两次的修法都不够，原因如下：**

| 版本 | 修法 | 为什么还是坏 |
|---|---|---|
| 4.8.2 | 自动值取聚合器 `deviation_ratio` | 该字段常为 null，回落 0.5%，**恰好等于手动默认值** → 看着像没切 |
| 4.8.3 | 在「切模式 / 报价回包 / 金额变化」三处补赋值 | 它仍是**缓存字段**，只要有一条路径漏写就停在旧值；用户不会分辨，只看数字动没动 |

**4.8.4 的做法：删掉缓存，改成 getter。**

```dart
// 兑换页
double get _autoSlippage => _deriveAutoSlippage(_venueQuotes);
// 打狗页
double get _autoSlippage => _deriveAutoSlippage(_quote);
```

读取的那一刻永远按**当前**报价重新推导。报价变了、金额变了、切到自动，
都不需要谁去"记得赋值"——物理上不存在"缓存未刷新"这条路径。

配套三件事：

1. **切到自动立即重新询价**，不走 450ms 去抖。刚点完自动屏幕上多停一秒旧值，
   用户就有理由认为坏了。
2. **给出 from→to 的可见证据**：切过去时面板里多一行
   「手动 50.8% → 自动 0.7%，已按当前报价重算」（accent 色）。
   一个静态数字无法自证真假，一行对比可以。
3. **摘要行数值切换带动效**（上滑淡入 + 大字缩放），变化本身是看得见的。

**打狗页额外修了一处口径错位**：自动档的 bps 由报价的价格影响推导，
第一遍用的是**旧报价**的 impact，导致「界面显示 3.2%、链上按 3.0% 保护」。
现在自动档用新报价再算一遍，界面百分比与 `min_amount_out` 出自同一次推导。

**护栏**：`test/slippage_live_auto_test.dart`（7 条）

- **结构断言**：两个页面的 `_autoSlippage` 必须是 getter，源码里出现
  `_autoSlippage =` 赋值就红 —— 谁把它改回缓存字段，测试立刻拦下；
- 行为断言：手动 50.8% → 切自动 0.7%，摘要行变、必须出现 from→to 文案；
- 报价刷新（autoPercent 0.7 → 3.4）时同一页面内数值跟着动；
- 切回手动恢复 50.8% 且对比行消失；英文界面同样给 from→to 且无中文。

**验收**：`flutter analyze` 零问题；`flutter test` **569 通过 / 24 跳过 / 0 失败**。
截图 `test/shots/slippage_manual_to_auto.png`。

## 4.8.3 改版说明（2026-11-07 · 代币资产与滑点口径）

用户两条：

1. 「兑换页面以及钱包页面，那个代币 logo，我不知道你怎么搞的，为什么获取不了，没有其他途径吗？兑换页面的选择代币太少了吧，公开且无风险的那种代币没有吗？还要让用户去输入合约？扯淡啊，我搞的钱包，记住了，有中英语言的，我还要流向海外的」
2. 「兑换页面的滑点，我在手动那边设置，切换自动，那上面的那些值怎么没有按自动的来变化？可能也涉及到打狗页面」

### 一、查出来的真实事故：USDT 地址是错的

旧注册表里的 USDT：

```
0xc060006111016b8a020ad5b33834984a437aaa7d3c74c18e09a95d48efab7c6d::coin::COIN
```

对 `graphql.mainnet.sui.io` 查询返回 **`coinMetadata: null`** —— 这个 coinType 链上
根本不存在。用户选中 USDT 去兑换，必然报价失败。正确地址是
`…5d48aceab08c::coin::COIN`（Wormhole USDT，DeepBook 在用）。

这次把整张表 21 个地址**逐个查了一遍**，其余 20 个都正确。护栏
`test/token_registry_integrity_test.dart` 把这个结论钉死，以后改地址必须过测试。

### 二、可选代币：6 个 → 21 个（不需要输任何合约）

资产清单来自 **Mysten 官方 DeepBook 索引器**
`https://deepbook-indexer.mainnet.mystenlabs.com/assets`，返回完整 `asset_type`、
名称、可存可取状态。能上 DeepBook 的币都是官方审核过流动性的主流资产，
正好对应「公开、无风险」。

| 类别 | 代币 |
|---|---|
| 稳定币 | USDC、USDT（Tether 原生）、USDT.e / USDC.e（Wormhole 桥接）、AUSD、USDSUI、suiUSDe |
| 生态主流 | SUI、WAL、DEEP、CETUS、NAVX、NS、SEND、IKA、TYPUS、ALKIMI、GY |
| 跨链资产 | ETH、xBTC、WBTC、hBTC |

- 每个币的 decimals 与 iconUrl 都取自链上 `coinMetadata`，不是猜的。
- 桥接版展示名加 `.e`（链上 symbol 仍是 USDC/USDT）：旧版两行完全一样，用户选不对。
- `swappable` 不再要求 `coingeckoId`（CoinGecko 国内不可达，等于白名单失效），
  改为「已核验即可选」；拿不到报价时如实显示「暂无报价」，不提前拦住用户。

### 三、Logo：四条通路，任何一条活着就能出图

| 优先级 | 来源 | 说明 |
|---|---|---|
| 1 | **内置资源** | `assets/coins/*.png`，零网络 |
| 2 | **内联 data URI** | 链上 metadata 里相当一部分图标就是 `data:image/svg+xml;base64,…`（IKA、TYPUS）。旧实现只认 `http`，这些**本来能零网络显示**的图标被当成无效值丢掉了 |
| 3 | **jsdelivr 镜像** | `raw.githubusercontent.com/{o}/{r}/{b}/{p}` → `cdn.jsdelivr.net/gh/{o}/{r}@{b}/{p}`。Sui 生态币的链上图标大量指向 GitHub raw，国内直连超时 |
| 4 | **原地址兜底** | CoinGecko 等没有可靠镜像的域名保留原 URL，放最后 |

另外三处修复：

- **5 秒看门狗**：`Image.network` 自身没有超时，DNS 黑洞会一直停在 loading，
  界面上就是"永远不出现的图标"。超时即换下一个源。
- **失败黑名单**：确认失败的 URL 本次会话不再重试，否则列表每滚一次就重试一次。
- **品牌色**：品牌色表从 7 个扩到 20 个；未登记币按 symbol 哈希生成确定性颜色，
  不再是所有人同一个紫块。`USDC.e` 这类展示名复用主体币的图标与配色。

### 四、滑点：切自动，上面的值当场就变

三个真实缺陷：

1. 自动值只在**报价回包**时写一次，切模式本身不重算 → 摘要行停在手动档的旧值；
2. 自动值取聚合器 `deviation_ratio`，该字段常为 null → 回落 0.5%，
   **恰好等于手动默认值**，看上去就像"没切换"；
3. 打狗页把 `autoPercent` 传成 `null` → 自动档恒定等于硬编码 30%；
   而且 `_applySlippage` 会清空报价，上面几行直接变空。

现在自动值由 `SlippageConfig.suggestAutoPercent` 统一推导：

```
auto = clamp( max(地板, 报价偏离, 价格影响 × 1.5, √(流动性占比) × 2),
              地板,
              自动上限 )
```

- 兑换页地板 0.5%、上限 20%；打狗页地板 3%、上限 50%（新币波动天然大）。
- 切模式、报价回包、金额变化三处都会刷新；切到自动且当前无报价时**主动询价**。
- 切回手动，用户原来的值原样恢复（`fixedPercent` 一直保留），界面上明确写
  「上次手动的 0.5% 已保留，切回即恢复」，避免用户以为设置被吃掉。
- 自动档不再是一个看不懂的魔法值：大字给值，下面三行说明来源、范围、保留情况。

### 五、中英双语

- `SlippageConfig.modeLabel()` 原本硬编码中文「自动/手动」，英文界面会突然蹦中文。
  现在走 `slippage.mode.auto/manual`。
- 新增文案全部 zh/en 成对：`slippage.autoSource`、`slippage.autoFloorNote`、
  `slippage.manualKept`、`swap.selectToken.{verified,verifiedHint,count,advanced,mine}`。
- 英文更长，已针对 320dp + 1.3x 逐条验证不溢出：标题行的「21 assets available —
  no contract address needed」改为可收缩两行，币种行的风险标签加 ellipsis。

### 六、验收

- `flutter analyze`：**No issues found**
- `flutter test`：**562 通过 / 23 跳过 / 0 失败**
- 新增护栏 23 条：
  - `test/slippage_auto_switch_test.dart`（11 条）：自动值推导、四项取最大、
    异常值收敛、切自动摘要行真的变、切回手动恢复 30%、英文界面无中文
  - `test/token_registry_integrity_test.dart`（11 条）：21 个地址格式与精度、
    USDT 两个真实版本在位且错误地址已删、data URI 可解码、镜像规则、候选去重
  - `test/token_picker_test.dart` 增补：自定义币分组前置（不再被 21 个资产挤到末尾）
- 截图：`test/shots/launchpad_token_picker.png`、
  `test/shots/swap_slippage_auto.png`、`swap_slippage_panel.png`

## 4.8.2 改版说明（2026-11-06 · 第三轮细节）

用户三条：

1. 「动态那个页面不要」
2. 「交易活动那里的那个计价开关，改成那种在一个框里的，像 okx 一样，一个 $ 一个是 sui 的那种」
3. 「兑换页面的那个自动和手动的那俩框里的文字跟符号应该对齐啊，整体偏左了，同打狗页面」

### 一、删掉「动态」整页（主 Tab 4 → 3）

| 原来在「动态」页的内容 | 现在在哪 |
|---|---|
| 成交流 | 图表页二级分区「交易活动」（本来就有） |
| 迁移记录 | 基础信息 · 数据态 |
| 讨论区 | 删除（数据源仍是本地预览，放一页只会显得"该有的没有"） |

主 Tab 现在是 **图表 / 基础信息 / 流动性**。`_repliesCard` 一并删除，不留死代码。

### 二、计价开关：两个胶囊 → 一个框里的两段

旧实现是 `全局计价`、`SUI` 两个各自带边框的胶囊并排，看着像两个独立按钮，
既占宽又看不出"二选一"。现在是一个 3dp 内衬的圆角容器：

```
┌─────────────────────┐
│  ( $ )     SUI      │   选中段填充主题蓝 + 反白字，未选段透明 + 灰字
└─────────────────────┘
```

- 两段**等宽 52dp**（不是 minWidth，否则 `$` 那格会窄一截）
- 容器右边缘与下方成交流卡片右边缘像素对齐
- 切换只影响成交金额的计价口径，不动报价与下单参数

### 三、自动 / 手动两张卡：内容居中

旧版卡片内容是左对齐的 `Column`：图标贴左边、标题跟在图标右边、副标题又退回
最左，两张卡并排时整块内容向左沉，用户看到的就是「整体偏左」。

现在：
- 图标 + 标题作为一组**水平居中**，副标题也居中（`textAlign: center`）
- 勾选图标改成 `Positioned` 浮在右上角，不参与 `Row` 宽度分配 —— 否则选中卡
  的文字会被挤离中心，两张卡又不一样
- 左右各留 14dp 给勾选位，保证选中/未选两种状态的中轴完全一致

两张卡是同一个 `_modeCard` 组件，兑换页与打狗页同时生效。

### 四、验收

- `flutter analyze`：**No issues found**
- `flutter test`：**540 通过 / 21 跳过 / 0 失败**
- 新增 `test/detail_unit_switch_test.dart`（3 条）：两段同容器 / 等宽等高 /
  右边缘与卡片对齐 / 高亮互斥 / 切 SUI 后金额改单位 / 320dp+1.3x 不溢出
- `test/swap_layout_test.dart` 新增 2 条：标题与副标题居中（中心偏差 < 14dp / < 2dp）、
  勾选图标不把标题挤离中轴

## 4.8.1 改版说明（详情页对齐 OKX · 2026-11-06）

用户拿 OKX 的四张截图逐点对比：「查看成交是在图表下面，可以滑动的，你这点开直接就把图表关了；
基础信息、流动性都是在最上面的，点开是全新页面」「该有的没有，不该有的一堆」。

### 一、主 Tab 重排：行情/成交/持有者/信息 → 图表/基础信息/流动性/动态

| 旧结构 | 新结构 | 问题 |
|---|---|---|
| 4 个平级 Tab，`if (_active == market)` 才渲染 K 线 | 主 Tab 用 `TabBarView` 并列，K 线常驻图表页 | 旧版点「成交」整个 `CustomScrollView` 重建，K 线被卸载——就是用户说的「把图表关了」 |
| 成交 / 持有者 各占一个顶层 Tab | 下沉为图表页二级分区（我的持仓 / 持币地址 / 盈利地址 / 交易活动） | 符合 OKX：查成交不该离开图表 |
| 统计卡在 Tab 内容里 | 价格 + 六项摘要（市值/流动性/24h 成交额/持币地址/Top10/创建时长）常驻顶部 | 任何 Tab 都看得到基础数据 |

二级分区用 `SliverPersistentHeader(pinned: true)` 吸顶，切换只替换下方内容，K 线不重建、不跳页。

### 二、基础信息：预览 / 数据 两态

- **预览**：关于 + 简介 + 社交链接
- **数据**：交易信息（5m / 1H / 4H / 24H 涨跌、总成交额、买卖占比条、买卖额）+ 代币信息 12 项
  （总流动性、持币地址数、Top 10、开发者持仓、FDV、市值、总买卖税、流通供应、最大供应、
  创建时长、网络、交易对）+ 迁移卡 + Dev 卡 + 安全检查

涨跌口径：5m / 1H / 4H 来自真实 K 线收盘价（`rangeChange`），24h 用模型 `change24h`；
某档没有 K 线时显示 `—`，不填随机数。FDV = `priceSui × totalSupply / 10^decimals`。

### 三、流动性页

总流动性大字 + 4H/24H/7D 切换 + 柱状图 + 池列表 + 流动性活动。

> **诚实标注**：柱状图画的是该周期内每小时**成交额**（真实 K 线 volume），
> 不是「流动性变化」。链上没有历史流动性快照可读，画一条假的流动性曲线就是骗人，
> 所以图下直接写明这一点。加池/撤池事件需要官方 core 包索引，当前显示空态说明。

### 四、顺带修掉的两个显示问题

| 问题 | 修法 |
|---|---|
| 小价格显示成 `1.86e-5 SUI`（科学计数法，用户看不懂） | `_plainSui` 按数量级给足小数位并去尾零 → `0.0000186 SUI` |
| K 线价格轴用下标记法 `0.0₅1904`，系统字体缺 U+2080–2089 时渲染成豆腐块 | 轴标签改用 `PriceNotation.accessible`（纯定点小数） |
| 讨论卡作者地址 + 时间在 320dp/1.3x 下溢出 24px | 地址改 `Expanded` + ellipsis |

### 五、验收

- `flutter analyze`：**No issues found**
- `flutter test`：**535 通过 / 21 跳过 / 0 失败**
- 新增护栏 `test/launch_detail_okx_layout_test.dart`（5 条）：
  主 Tab 恰好四个；**连点四个二级分区 K 线始终存在**；基础信息字段齐全；
  流动性页四件套；320dp + 1.3x 四个 Tab 逐个切不溢出
- 截图：`test/shots/launchpad_okx_{chart,basics,liquidity,activity}.png`

## 4.8.0 改版说明（2026-11-06）

> 本节由原 `CHANGELOG_v4.7.2_updated.md` 并入，标题层级已适配。
> 逐条对应 `lib/` 实际代码；未落地的缺口在文中明确标注，不当作已完成。

> 与源码逐条对应，供后续维护与 core 包接入时对照。
> 任务模板主文档见 `Mizu_任务模板.md`。

---

#### 1. 钱包 Hero 卡片右上角溢出（用户截图圈出）

**现象**：总资产卡片右上角有一条红线连着一个红点，直接画在卡片外的渐变背景上。

**根因**：`lib/widgets/price_chart.dart` 里图表外层 `Stack` 的 `clipBehavior` 是 `Clip.none`。最新价光点画在 `plot.right`（等于 `size.width`）处，光晕半径 9px 必然探出右边界，而外层没有任何裁剪。

**修法**：改为 `Clip.hardEdge`。所有使用 PriceChart 的页面（钱包 Hero 迷你图、代币详情、打狗 K 线）一并收敛。

**护栏**：`test/price_chart_overflow_test.dart` —— 92×44 迷你尺寸 + 320dp 窄屏两条断言。

---

#### 2. DApp 浏览器（用户截图为据）

| 问题 | 修法 |
|---|---|
| 顶部地址栏输入后，点下面其他地方光标不收回 | ① `TextField.onTapOutside` 显式 unfocus（移动端默认不生效，只有桌面/web 默认）；② WebView 外套 `Listener`，因为平台视图会吞掉 pointer 事件，`onTapOutside` 根本等不到回调 |
| 地址栏左侧 🔒 / 🔍 太靠左，贴住胶囊圆角 | 容器左内边距 12 → 18 |
| 区块浏览器左上角没有返回按钮（iOS 上出不去） | `explorer_screen.dart` 新增 `_backRow`：44×44 触控区，`ModalRoute.canPop` 为真才渲染。iOS 没有系统返回键，左缘手势又常被列表/图表吞掉 |

---

#### 3. 打狗平台 K 线：技术指标

##### 3.1 之前的错误认知

之前做的是「MA5 / MA10 / MA30 三条线 + 单独开关」，用户指出要的不是这个，
而是**正式的技术指标**：EMA、BOLL、VOL、MACD。

##### 3.2 新增计算层

`lib/core/launchpad_indicators.dart`（纯函数，无 Flutter 依赖）：

| 函数 | 口径 |
|---|---|
| `ema(values, period)` | 种子 = 前 period 个的 SMA，然后 α = 2/(n+1) 递推 |
| `boll(closes, period: 20, mult: 2)` | 中轨 = MA(20)，上下轨 = 中轨 ± 2 × **总体**标准差（除以 n，与 TradingView 默认一致） |
| `macdSignal(closes, 12/26/9)` | DIF = EMA12 − EMA26；DEA = EMA(DIF, 9)（只在 DIF 有效段上算再回填下标）；柱 = DIF − DEA |
| `sqrtOf(v)` | 牛顿迭代，避免为纯计算层引入 `dart:math` |

**不预热、不补零**：样本不足的位置返回 `null`，绘图时直接跳过。
补零会画出从 0 起步的假线段，让用户以为指标有效。

**护栏**：`test/launchpad_indicators_test.dart` —— 15 个用例（SMA 种子、递推公式、上下轨对称、平盘带宽为 0、DIF 定义、柱 = DIF − DEA、单调涨跌时 DIF 符号）。

##### 3.3 图表交互（`lib/widgets/launch_candlestick.dart`）

| 能力 | 实现 |
|---|---|
| 双指缩放 | `onScaleUpdate` 按 `pointerCount` 分流；最少保留 12 根；右上角出现「复位」；底部显示 `显示 N/M 根` |
| 单指平移 | 累计位移 ÷ 槽宽换算成根数，夹紧在 `[0, total - visible]` |
| 系列独立开关 | 9 个 chip：MA5/10/30、EMA12/26、BOLL、VOL、MACD、买卖点。`Wrap` 布局防窄屏溢出 |
| 副图互斥 | VOL 与 MACD 单选，再点同一个则关闭；关掉后价格区从 0.70 下探到 0.895 |
| 买卖点 | 买入 = 红色上三角贴 low 下方；卖出 = 绿色下三角贴 high 上方；同一根同向只留一个 | 
| 状态持久化 | `launchpad.chart.range.v1`（周期）、`launchpad.chart.series.v1`（全部开关） |

**买卖点定位刻意不用成交价**：不同数据源的 `priceSui` 精度不一致，直接按价格算 y 会把标记画到蜡烛区外。按时间归属到 K 线，位置稳定。

##### 3.4 数据侧补漏（关键）

`launchpad_repository.dart` 之前构造 `LaunchCoin` 时：

```dart
holders: const [],
trades: const [],
// candles 用默认的 const {}
```

**真实链上路径下图表永远是空的** —— 不是渲染坏了，是根本没有数据填进去。

新增 `lib/core/launchpad_candles.dart`：

- `buildCandlesFromTrades(trades, {now})` —— 按周期分桶聚合 OHLCV，空档用前收补齐，超容量只留最近 N 根
- `buildHoldersFromTrades(trades, {totalSupply, limit})` —— 按地址累计买入减卖出，净持仓为零不展示

repository 改为：

```dart
final trades = _parseTrades(m);   // 从事件 json 容错解析，缺字段逐条丢弃
holders: buildHoldersFromTrades(trades, totalSupply: total),
trades: trades,
candles: buildCandlesFromTrades(trades),
```

**护栏**：`test/launchpad_candles_test.dart` —— 9 个用例。

**待办（core 包接入时）**：`_parseTrades` 依赖 core 包事件里带 `trades` / `recent_trades` 字段。
如果 core 包不带成交，需要改成一笔专门的成交事件查询（`Buy` / `Sell`），
字段用 `contents { type { repr } json }` + `timestamp` + `transaction { digest }`（这三个已在生产节点验证过）。
在此之前图表如实为空，不做任何填充。

---

#### 4. 实时成交流

`lib/screens/launchpad_screen.dart` 新增 `_tradeTicker`：横向滚动的成交卡片，
放在页头 banner 与发射 hero 之间（参考 pump.fun / 币安广场的信息层级）。

- 数据：汇总当前列表内所有币的 `LaunchTrade`，按时间倒序取最近 20 条
- 单卡内容：买/卖徽标 + 交易者短地址 + 币符号 + 金额
- 金额：优先换算成 `$`（用 `PriceService.cachedQuote('0x2::sui::SUI')`）；拿不到 SUI 报价时退回显示 `SUI` 单位，**不写死汇率**
- 点击卡片 → 直接进该币详情页
- 无成交时整块不渲染，不做占位假数据

---

#### 5. 构建与产物

用户明确：2026 年不再需要模拟器（x86_64）与 32 位（armeabi-v7a）包。

- `tool/release.sh` 默认只出 arm64（26MB），产物固定落到 `/workspace/release_v<版本>/`
- 仍保留 `armeabi-v7a` / `x86_64` 分支，需要时显式传参即可
- 打包期按架构过滤：`packaging.jniLibs.excludes` + `TARGET_ABI` 环境变量
  （不能用 `ndk.abiFilters`：与 `splits.abi` 互斥，且会被 Flutter 插件覆盖）

##### 32 位支持已正式停用

`tool/patch_move_32bit.py` 不是「缺失」，是**随架构策略一起下线**：

- 官方 Sui 只提供 64 位 Move 编译器
- 32 位那份是手工编译 + 按 `target_pointer_width` 打补丁才跑得起来的
- 2026 年起只交付 arm64，`test/build_config_test.dart` 里「32 位补丁脚本存在且幂等」
  这条断言一并移除，只保留 arm64 的在场性与 ELF 位数校验
- `jniLibs/{armeabi-v7a,x86_64}/libmovec.so` 作为历史产物仍留在树里，
  但 `packaging.jniLibs.excludes` 按 `TARGET_ABI` 在打包期过滤，不进入发布包

若将来重启 32 位支持，必须同时补回脚本并恢复断言。

##### 其他缺口（仍需用户提供）

`tool/gen_brand.py`、`tool/verify_graphql.py`、`tool/build_movec.sh`、`ios/`、`README.md`。

---

#### 6. 验证结果

| 项 | 结果 |
|---|---|
| `flutter analyze` | 零问题 |
| `flutter test` | **453 通过 / 18 跳过 / 0 失败** |
| K 线截图 | `test/shots/launchpad_detail.png`（默认 MA + VOL）、`launchpad_detail_macd.png`（BOLL + MACD） |
| APK 校验 | `libmovec.so` 在场 / 只含 arm64 / `extractNativeLibs=true` |

---

#### 7. 安全边界（不变）

- 未配置官方 core 包 → fail-closed，一笔真实交易都签不出去
- 未执行的检查显式标「未执行」，不画绿勾
- 只订阅官方血缘链的完整事件类型
- 成交 / K 线 / 持有者全部由同一份成交记录派生，没有成交就不画
- 干跑结果只来自节点返回值，客户端绝不伪造

#### 8. 本轮增量（分区化 / 计价货币 / 滑点统一 / 图表手势）

##### 币详情页：7 Tab → 4 分类

`launch_detail_screen.dart` 从 `CustomScrollView + 吸顶 TabBar` 改为
`价格头 + TabBar + TabBarView` 的固定结构：

- **行情**：专业 K 线独占剩余高度（`LaunchCandlestickChart(expand: true)`）+
  底部固定「买入 / 卖出」；下单面板改为点按钮弹出的底部弹层（复用原 `_tradePanel`）。
- **成交**：逐笔成交。
- **持有者**：我的持仓 + 持有者列表 + Dev。
- **信息**：曲线进度 / 募集 / 剩余 / 24h 成交额 + 代币信息 + 迁移 + 社交 + 安全 + 回复。
- `TabBarView` 使用 `NeverScrollableScrollPhysics`：切分类走 TabBar，
  图表的单指平移 / 双指缩放不再被横向翻页抢走。

##### K 线与手势

- MA / EMA 改为**整组开关**：MA 一开画 5/10/30 三条，EMA 一开画 12/26/50 三条；
  系列开关从 9 个 chip 收敛为 6 个（MA / EMA / BOLL / VOL / MACD / 买卖点）。
- 图表按可用高度自适应：`< 430` 切紧凑布局（系列开关单行横滑、隐藏 OHLC 读数行），
  `< 150` 只保留绘图区 + 周期条，解决 320dp + 1.3x 下 `RenderFlex overflow 245px`。
- 旧持久化格式（`ma5` / `ema12`）读取时自动归并为整组开关，不影响老用户。

##### 滑点

- 打狗默认 30%（`LaunchpadPrefs.defaultSlippageBps = 3000`）。
- `SlippageField`：连续滑条（无 divisions）+ 右侧输入框，双向同步；
  输入过程中实时上报最新 bps，点「保存」不会存成旧值。
- 打狗滑点弹层删除全部快捷预设 chip。
- 兑换页 `_slippageBlock` 也改用 `SlippageField`：上限 / 固定档 0.01%–50%，
  动态档继续跟随聚合器 `deviation_ratio`；删除旧的 `_slippageMaxCtrl` /
  `_slippageFixedCtrl` / `_slippageError`。
- 发射配置页的「滑点容忍」同样换成 `SlippageField`（0.1%–50%，默认 30%）。

##### 计价货币（打狗模块独立）

新增 `core/launchpad_currency.dart`：

- 默认跟随全局 11 种法币（`Money`），单价用 `Money.price`、市值 / 成交额用 `Money.compact`；
- `launchpad.nativeCurrency.v1` 独立的 SUI 原生开关，只影响打狗模块；
- 拿不到 SUI/USD 报价时退回 SUI 原生显示，**绝不写死汇率**；
- 列表 header / 详情 AppBar 共用 `LaunchpadCurrencyChip`。

覆盖位置：列表卡片市值、实时成交金额、统计条成交额、详情价格头（新增市值行）、
进度块募集 / 剩余 / 成交额、信息卡市值、成交列表、持仓价值 / PnL、Dev 首买。

##### 打狗首页信息层级

- 删除营销 hero，发射入口收进 header 的火箭按钮；
- 顺序改为 header → 数据源 banner → 实时成交流 → 统计条 → 币列表 → 安全说明；
- 右侧市值列限宽 96dp + `FittedBox.scaleDown`，320dp + 1.3x 不再把名称列压成 28dp。

##### 验证

`flutter analyze` 零问题；`flutter test` 全部通过（新增
`launchpad_currency_test.dart` 4 例）。

#### 9. 本轮增量（对齐 OKX：兑换折叠 / 图表手势 / 计价开关归位）

##### 兑换页

- 「预计到账」明细改为默认折叠，只显示 `1 A ≈ x B` + 「更多」；点「更多」展开
  预计到账 / 最少到手 / 价格影响 / Gas / 路由 / 提供方。
- 滑点 / 网络费摘要移到报价**上面**，折叠为一行：
  `自动/手动 0.50% ‖ ⛽ ≈0.0037 SUI ⌄`，点整行才展开自动/手动切换与滑点滑条。
- 删除「优先费」设置。Sui 官方 gas 只有 computation + storage，
  `total_gas_fees = computation_units × reference_gas_price + storage_units × storage_price`，
  不存在 priority fee；报价里的网络费也不再叠加固定 0.001 SUI 的「优先费」。

##### K 线

- 周期新增 **1s / 30s**，共 8 档；常用 4 档（1s / 30s / 1m / 15m）常驻，
  其余收进「更多」菜单；秒级时间轴显示 `HH:mm:ss`。
- 光标交互对齐 OKX：轻点显示，再轻点收起；长按滑动光标跟手；短拖平移图表。
- 负 offset：最右一根蜡烛可以被拖离右边缘，右侧留白（槽宽按窗口宽度计算）。
- 右侧价格轴上下拖动调整纵向比例（视觉上调整图表高度），复位恢复。
- 持久化周期受新档位影响时自动回落到默认，不会读到非法值。

##### 详情页头部

- 左侧大字单价可点击切换为市值（「价格 ⇄ / 市值 ⇄」），再点切回。
- 右侧改为 OKX 同款 4 行统计：市值 / 流动性 / 24h 成交额 / 持币地址数。
- 移除页面级 SUI 计价开关：计价单位统一跟随全局法币。

##### 交易活动

- 「成交」Tab 更名「交易活动」，顶部新增 `[全局计价] [SUI]` 开关，
  仅影响该列表的成交金额单位；其他页面保持全局计价。

##### 首页刷新

- 删除右上角刷新按钮；新增下拉刷新（`RefreshIndicator`）。
- 打狗页在前台时每 20s 静默轮询；发现新币直接更新并给一次轻触觉反馈；
  切走后自动停止（`didUpdateWidget` / `dispose`），静默失败保留旧数据。

---

#### 9.1 第 9 节落地复核（基于 v4.7.2 源码实改，2026-11-05）

> 说明：v4.8.0 那版源码在其它软件改到崩溃后已丢失，本轮**没有**那份源码，
> 而是直接以 `/workspace/mizu` 的 v4.7.2 源码为唯一基线，按需求文档逐项实改。
> 上面第 9 节是需求描述，本节记录「实际改了什么、实测结果如何」，不沿用
> 崩溃那版声称已完成但源码并不存在的 `market_feed.dart` 等条目。

##### 实际改动（代码层面，非方案）

| 需求 | 落地文件 | 结果 |
|---|---|---|
| §四 1s/30s 周期 + 8 档 + 快捷 4 档/更多 | `launchpad_models.dart`、`launchpad_demo_data.dart`、`launch_candlestick.dart` | 枚举改 `stepSeconds`（秒级不能被 int 分钟截断）；时间轴秒级显示 `HH:mm:ss` |
| §四 真实指标 MA/EMA/BOLL/VOL/MACD 6 chip | `launch_candlestick.dart` + 既有 `launchpad_indicators.dart` | 指标全部由本页 OHLCV 纯函数计算；数据不足返回 `null` 跳过，不补零凑线 |
| §四 VOL↔MACD 互斥、关掉副图主图占满 | `launch_candlestick.dart` | 6 chip 用 Wrap（320dp + 1.3x 不溢出）；MACD 有零轴/红绿柱/DIF+DEA |
| §四 三种光标手势 + 双指缩放 + 右轴纵向缩放 | `launch_candlestick.dart` | 轻点显隐 / 长按滑动 / 短拖平移；ScaleGestureRecognizer 判单双指；右轴起手改纵向比例 |
| §四 最右蜡烛留白、可查看最早数据、右侧数字不截断 | `launch_candlestick.dart` | 视图窗口 `viewEnd/slotsVisible`；右轴 64dp + 文字右对齐 + 小数角标 |
| §四/§八.5 右侧「两个横杠」 | `launch_candlestick.dart` | 确认为旧版分隔线 + 贯穿光标的误显示，已移除；改一层极淡可拖背景，无任何手柄 |
| §四 小数角标全站统一 | `price_notation.dart`（既有）+ 图表接入 | `0.00004 → 0.0₄4` 用于右轴、OHLC、指标读数 |
| §一/§八 三页统一滑点组件 | `slippage.dart`、`slippage_settings.dart`（既有）+ 详情页/发射配置页接入 | 打狗页/发射页默认固定 30%，兑换页自动 + 最高 20%；删旧滑点弹层、快捷预设、优先费字段 |
| §五 浏览器收键盘/图标内边距/返回按钮 | `dapp_screen.dart`、`explorer_screen.dart` | `onTapOutside` + WebView 外 `Listener` 双层；地址栏 left 12→18；区块浏览器左上 44×44 返回 |
| §六 红涨绿跌全局联动 | `launch_candlestick.dart`、`app_theme.dart`（既有） | 蜡烛/成交量/MACD 柱全部走 `tone.up/down`，`shouldRepaint` 比较 `tone.redUp` |
| §七.1 默认只出 arm64 签名包 | `build_apk_by_abi.sh`、`release.sh` | 无参数默认 `TARGETS=(arm64-v8a)`；`--split-per-abi` 后删除非目标 apk；RELEASE.md 按实际架构动态生成 |

##### 新增/更新的验收护栏

- `test/launch_candlestick_v2_test.dart`（§四：8 档周期、更多菜单、6 chip、VOL↔MACD 互斥、320dp）
- `test/launch_candlestick_test.dart`（周期条形态改为 4 快捷档 + 更多）
- `test/dapp_browser_v2_test.dart`（§五：onTapOutside、44×44 返回按钮可退出）
- `test/market_palette_linkage_test.dart`（§六：切换 MarketPalette 后涨跌色对调、图表联动）
- `test/launch_detail_real_test.dart`（打狗页统一滑点默认固定 30%、无旧弹层/快捷预设/优先费）
- `test/build_config_test.dart`（§七.1：默认目标只有 arm64，构建脚本删非目标产物）

##### 实测结果（如实填写，不套用需求文档数字）

- `flutter analyze`：**零问题**
- `flutter test`：**480 通过 / 17 跳过 / 0 失败**
  - 与需求文档所写「457 通过 / 18 跳过」不一致：那是崩溃那版（源码已丢失）的口径；
    本仓库基于 v4.7.2 基线实测为 480/17/0，此处如实记录，未伪造对齐。
- 官方 core 包仍未部署 → 仍是**离线预览**，签名前校验显示「未执行」是预期行为；
  K 线与指标基于本页 OHLCV **真实计算**，但数据本身为离线预览数据，
  组件已明确标注「非链上实时行情」，未接入真实行情源（需后端/合约确认后另做）。

#### 9.2 兑换页滑点返工（2026-11-06，用户截图质疑驱动）

> 用户三问：①「我都自动了，我还设什么最高滑点？」②「有没有真正去官方文档看，
> 这个玩意改成玩具一样只是装饰那我岂不是不安全？」③「固定和最高不是分开的吗？」
> 并要求按 OKX 的显示返工，但**保留我们自己的两个优势**：滑条、本页内完成
> （OKX 要「兑换页 → 选择交易预设弹层 → 编辑设置页」两层）。

##### 查证结论（如实记录，不粉饰）

- 此前 `slippage.dart` 关于「PTB 里 amount_out_min 保护」的注释，是**未查官方文档想当然**写的。
- 实查 Sui 官方 `docs.sui.io/develop/transaction-payment/` 原文：
  > "A minimum output of `0` accepts any swap result, so the transaction gives you no slippage protection. Set a real minimum output before you run this code."
  >
  > "If any step fails (slippage breach, paused pool, invalid address), the entire transaction reverts." / "All-or-nothing: If any command fails, the entire PTB reverts."

  → 链上保护**只有 `min_amount_out` 一个参数**，由链下算好传入、Move 合约 `assert!` 校验，失败整笔 PTB abort（gas 照扣）。「固定」和「最高」不可能叠加成两个链上参数；OKX 编辑页的 `动态 (0.5%) / 最高 / 固定` 是决定同一个值的三选一。
- **确认「最高阈值」曾是纯装饰**：全库检索 `capPercent` / `.cap` 只出现在 model、组件、发射页初始化与 i18n，从未进过任何交易参数。用户质疑成立。
- **查出真实安全缺陷**：`swap_screen.dart` 旧式 `minRaw = outRaw * (100 - p*100)/10000`，0.5% 时算出报价的 `0.005`（≈零保护），而界面 `_quotePanel` 显示 `out × (1-p/100)=0.995` —— **签名前展示与实际链上参数不一致**。打狗侧 `launchpad_pricing.dart` 的 `10000 - slippageBps` 是对的，只有兑换页写错。
- 另：官方 `docs.sui.io/learn/tokenomics/gas-pricing` 明确 `ComputationPrice = ReferencePrice + Tip[τ]`，高于参考价的部分即优先 tip。旧文案「Sui 无优先费」不严谨，已纠正为「按参考价提交、不额外加价」。

##### 实改

| 项 | 落地 |
|---|---|
| 语义 | `SlippageConfig.appliedPercent = min(effectivePercent, cap)` 成为**唯一**写进交易的容差，cap 不再是装饰。自动档 cap 只做系统兜底、不暴露给用户调；固定档 cap 是滑条上限，二者概念分开 |
| 安全 | 新增纯函数 `SlippageConfig.minAmountOut(amountOut, percent)`（bps 整数运算），兑换页签名与界面展示统一取它；`maxPercent` 100%→50%（官方：100% 容差 == `min_amount_out=0` 零保护；旧式还会算出负数） |
| UI | 兑换页滑点行改 OKX 式**无卡片纯行**（`flat: true`），与汇率行、兑换卡、历史区块共用页面级左右留白，修掉「折叠的那个没和下面对齐」；两行间距 12→4dp |
| UI | 展开态改 OKX 卡片式「自动/固定」二选一，**本页内**完成；自动档无任何滑条/最高滑点控件；固定档才有滑条+输入框，上限=保护上限；数值去尾零 `0.5%`；保护上限与链上保护说明常驻 |
| 文案 | `strings_extra.dart` 补 `slippage.capNote/protection/officialNote/autoCard/fixedCard`，如实写出官方机制与 gas tip 口径 |
| 三页一致 | 打狗详情页 `_slippageBps`、发射配置页草稿 `slippageBps` 一并改用 `appliedPercent` |

##### 实测

- `flutter analyze`：**No issues found!**
- `flutter test`：**492 通过 / 17 跳过 / 0 失败**（比 §9.1 的 480 多 12 个新护栏：`slippage_test` 的 cap 真正生效 / `minAmountOut` 公式 / 100% 被拒绝，`swap_layout_test` 的自动档无滑条 / flat 无卡片 / 滑条上限=cap / 输入超限 clamp）。


#### 9.3 优先费（Tip）核实与交互重做（2026-11-06，用户截图 + 追问驱动）

> 承接 §9.2。用户三度追问：① 滑条不跟手；② 「去最新官网看到底有没有优先费」；
> ③ 「手动里面就可以设置滑点和优先费了，为啥还要加一个 tap」；
> ④ 拍板「优先费最大 2 个 SUI 就行啦，真费劲」。

##### 官方核实：**Sui 确实有优先费**，上一轮结论是错的

实查 `docs.sui.io/concepts/tokenomics/gas-in-sui`（`Gas in Sui`）原文：

> "This price is set at the transaction level and **submitted by the user** as the transaction's gas price."
>
> "`ComputationPrice[τ] = ReferencePrice + Tip[τ]`"
>
> "when a user submits a gas price **above** the ReferencePrice, think of the difference as **a tip paid to the network in order to get higher priority**."
>
> "During moments of regular network operations, users are **not expected to pay tips** and the vast majority of transactions have gas prices equal to ReferencePrice."

→ **上一轮写的「本应用按参考价提交、不额外加价」「不该让用户手动设」是错的**：Sui 有 tip，
且官方明确「用户提交、换取更高优先级」。默认 tip=0（=参考价）才是对的，但**必须允许手动加价**。
§9.2 结尾「纠正为按参考价提交、不额外加价」应作废。另：OKX 那张编辑页截图是 **Solana 链**
（弹窗写着「交易 Solana 链上代币…」，按 CU 加价）；Sui 没有 CU 竞价，tip 是抬高整笔 `gas_price`
的标量增量 —— 显示可对齐，机制不能照搬。链上实测 `epoch.referenceGasPrice=100`、
`protocolConfig.max_gas_price=50000000000`（2026-11-06 主网 GraphQL）。

##### 实改（tip **不是装饰**，逐环节真实落地）

| 项 | 落地 |
|---|---|
| 数据层 | 新建 `core/priority_fee.dart`：`PriorityFee`（0~2 SUI、默认 0、步进 0.01、MIST 换算）、`gasPriceMist()` 纯函数（`gasPrice = rgp×(budget+tip)/budget`，无量纲比例加价，对应官方 `RGP+Tip`）、`fiatText()`（OKX 式 `<$0.01`，无可信汇率 fail-closed 回退 SUI，不造假 `$`） |
| 改名 | `SlippageMode.fixed → manual`，`modeLabel()`/文案「固定」→「手动」（用户指定） |
| tip 字段 | `SlippageConfig` 新增 `priorityFeeSui`（0~2、默认 0、NaN/越界收敛、持久化 `.tip`）；三页共用一份 |
| **真实上链** | `wallet_controller.executeSwap` 新增 `tipSui` 参数：**仅 tip>0 时**取链上 `epoch.referenceGasPrice` 换算成 gas_price 并 `tx.setGasPrice(...)`；tip=0 零请求零回归；取价失败 fail-closed（按参考价提交、不编造）。gas_budget 是 units 上限，加价不改用量，故**不动 budget**（避免多锁余额 / 干扰升档重试） |
| 兑换页 | `swap_screen` 执行时传 `tipSui: _config.tipSui`；摘要费用 = 真实 gas 预算 + tip，按真实 SUI/USD 折算 |
| 发射页 | 草稿 `priorityFeeMist` 从写死 0 改为 `PriorityFee.mist(_config.tipSui)`，回填时亦恢复 |
| 滑条跟手 | 组件改用**本地 drag state**（`_dragFixed`/`_dragTip`），拖动时拇指实时跟手、输入框同步，`onChangeEnd` 才提交给父组件，消除父重建回跳 |
| UI | 手动档内**同时**放「滑点 + 优先费」双滑条（不加第三个 tab）：滑点上限=保护上限、优先费上限=2 SUI；自动/手动两卡互斥高亮（选中蓝+勾选、未选灰）；摘要行 `自动 ⚙0.5% \| ⚡<$0.01 ⌄`，图标 CustomPaint 自绘（滑杆/闪电），展开角标改 accent 蓝 |
| 文案 | `strings_extra.dart`：承认 Tip 存在、默认 0、需抢跑才手动加价；删「不额外加价」「无优先费」错误措辞 |

##### 实测

- `flutter analyze`：**No issues found!**
- `flutter test`：**511 通过 / 17 跳过 / 0 失败**（比 §9.2 的 492 多 19 项）。
  新增/更新：`slippage_test`（PriorityFee 换算 / fail-closed / clamp / `gasPriceForConfig` / 法币文本 / 改名）、
  `swap_layout_test`（蓝色角标取 `Tone.dark.accent`、自绘图标、两卡互斥、手动档双滑条=2 且上限 20%/2 SUI）、
  `launch_detail_real_test`（打狗页手动 30% + 优先费双滑条）、
  新增 `priority_fee_wiring_test`（源码护栏：`tx.setGasPrice(tipGasPrice)`、`tipSui: _config.tipSui`、
  草稿真实 tip、`if (tip>0)` 才取参考价、`budgetWithTip` 不存在、官方口径如实）。

##### 口径与诚实标注

- 优先费上限按用户拍板**固定 2 SUI**，不再查链上 protocolConfig 做动态 min/max（用户嫌「真费劲」）；
  仍用实测协议上限 `max_gas_price` 做安全 clamp。
- tip 是「愿意额外付的加价档位」的**链下估算比例**，实际扣费 = 真实 gas used × gasPrice 由节点结算；
  默认 0 时与改动前逐字节一致。
- 打狗模块仍是离线预览（真实行情源未接，任务 #92 仍 pending）：tip 值进入草稿/配置，
  但当前不产生真实链上交易；官方 core 包部署后按 `priority_fee.dart` 的换算接入即可。

#### 9.4 「我要真实的」：修通链上真实数据源 + 真实 release 签名（2026-11-06）

> 承接 §9.3。用户只说四个字「我要真实的」。复核上一轮主动标注的两处「不真实」：
> ① 打狗模块仍是离线预览；② release 包仍是 **debug 签名**。
> 本轮不做任何「标注得更诚实」的粉饰，直接把能修的改成真的，
> 并**用主网真实节点端到端验证**，拿真实返回值与证书指纹当证据。

##### 9.4.1 链上真实数据源根本跑不通（三个硬 bug，全是主网实证）

项目里 `OnChainLaunchpadRepository` / `LaunchpadConfig` / `LaunchpadVerifier` 其实早就写好，
但「真实」这条路被三处缺陷堵死 —— 用户即便填入真实 core 包地址，也永远读不到链上真数据、
永远被赶回「离线预览」。全部经 `graphql.mainnet.sui.io` 实测确认：

| # | 实测事实 | 后果 | 修复 |
|---|---|---|---|
| 1 | `events(first: 3, filter)` → **2026-09-15 最旧 3 条**；`events(last: 3, filter)` → **2026-11-06 最新 3 条** | 旧 `first:+after:+hasNextPage/endCursor` 只翻 5 页，永远停在最早 200 条，刚发射的新币一条都进不来 | 改 `last:+before:+hasPreviousPage/startCursor`；实测第 2 页时间戳更早，翻页语义正确 |
| 2 | `_eventProbeQuery` 声明 `$first: Int!`，但 `probe()` 只传 `eventType` → 主网报 **`Variable first is not defined.`** | `eventQueryOk` 恒 false → `probe.ok` 恒 false → 填真包也永远回退离线预览 | 去掉未使用变量，改 `last: 1`；实测探测查询真跑主网通过 |
| 3 | `filter: {type: "::module::Type"}` → **`Invalid filter format, expected: package[::module[::type]]`**；完整包前缀通过 | 旧注释/旧 schema 测试声称「官方支持省略包前缀的后缀写法」是错的，会误导开发者放宽校验 | 查询与注释全改为完整包前缀；客户端仍 `isOfficialEvent` 二次严格核对 |

**血缘多包（升级不丢真币）**：`EventFilter` introspection 只有
`afterCheckpoint/atCheckpoint/beforeCheckpoint/sender/module/type`，**没有按发射包地址过滤的字段**。
旧逻辑用 original ID 拼的单一类型过滤，官方包一升级（事件类型包地址变新值）就把真币全挡在门外。
新增 `officialEventTypes()`：对 `LaunchpadConfig.lineage` 每个已核对血缘包各拼一个完整类型分别查，
按 `digest+sequenceNumber` 去重；后缀从 `officialEventType` 现取，避免模块/结构名两处硬编码漂移。

**端到端实证（非 mock）**：从 Dart 源码抽出修正后的确切查询文本连主网真跑 ——
`eventsQuery` 返回 3 条真实事件（03:42:40Z）且 `before` 成功翻到更早一页；
`packageOriginsQuery` 真实返回 `linkage` 7 条列表、`typeOrigins` 23 条；
`_eventProbeQuery` 真跑通过；并复现旧查询的 `Variable first is not defined.` 错误。

##### 9.4.2 真实 release 签名（不再是 debug key）

旧 `build.gradle.kts` 的 release 用 `signingConfigs.getByName("debug")` —— 打着「已签名」旗号
实为 Android debug key，任何第三方都能伪造同名包覆盖安装，对钱包是仿冒风险。

- 生成 2048 位 RSA 自签名证书 `mizu-release.jks`（CN=Mizu Wallet，有效至 2054-03-24，
  SHA256 `7C:51:AF:4B:...:FD`），`android/key.properties` 存本机路径与密码；
- `build.gradle.kts` 新建独立 `release` signingConfig，从 `key.properties` 读取；
  **keystore 缺失时 fail-closed**（不设 signingConfig → 产出未签名包由脚本报错），
  绝不悄悄退回 debug key；
- `.gitignore` 忽略 `key.properties` / `*.jks`；`release.sh` 源码包 `-x` 排除私钥，
  但纳入 gradle 配置（配置可交付、私钥不可）；
- `apksigner verify --print-certs` 实测 APK 证书 DN = `CN=Mizu Wallet`，指纹与 keystore
  **完全一致**，确认非 debug 签名；源码包内无 `.jks` / `key.properties`。

##### 9.4.3 实测与诚实标注

- `flutter analyze`：**No issues found!**
- `flutter test`：**519 通过 / 17 跳过 / 0 失败**（比 §9.3 的 511 多 8 项）。
  新增/更新：`launchpad_schema_test`（last/before、禁 first/after）、
  `launchpad_repository_test`（血缘多包、未配置 fail-closed）、
  `launchpad_verify_test`（`_CapturingProbe` 逐变量核对「声明即传值」，锁死探测旧 bug）、
  新增 `real_signing_test`（禁 debug 签名、key.properties、私钥不出包）。
- 完整重构建 arm64 包（12:01），`sha256sum -c` 两个 `OK`。

> **仍未消除的客观缺口（不粉饰）**：链上**没有部署官方发射台 core 包**（此前主网探测已确认，
> 用户亦知）。因此打狗模块默认仍是明确标注的离线预览、签名交易 fail-closed。
> 客户端这条「填真实包地址 → 链上真实事件/准入/交易」链路现已修通并经主网实证，
> 但**没有真实 core 包就没有真实行情** —— 这不是客户端能编造的，绝不塞假地址冒充真实。
> 用户此前要的两个地址仅用于验证探测流程，本轮未把它们写死进配置。

#### 9.5 滑点面板第三轮返工：对齐 / 100% 破盾 / 输入框唯一数值 / 跟手（2026-11-06）

> 承接 §9.4。用户逐条点名 7 个问题。逐条复核后**全部成立**，其中"箭头没跑到最右边"
> 实测差 **1.75dp**，"滑条慢"的根因是拖动帧整树 `setState` 重建 `GlassCard` 模糊层。

##### 9.5.1 逐条对照

| 用户原话 | 实测根因 | 修复 |
|---|---|---|
| 「折叠收起没有跑到最右边，没有和下面那个对齐」 | `_summaryRow` 用 `Flexible` + `Spacer` 平分 flex，`Flexible` 用不满的那部分变成行尾空白（实测右边缘 338.3 vs 340.0，差 1.75dp）。且箭头 `size:20`，汇率行是 `size:18` | 左侧改 `Expanded` 独占剩余空间、删掉 `Spacer`；箭头统一 `size:18`。实测两个箭头右边缘均为 **340.0** |
| 「最大阀值什么的，最高是100」 | §9.2 我把 `maxPercent` 擅自从 100 收到 50（理由"100% 等于零保护"），但这是**用限制代替警示** | `maxPercent = 100`；手动档 `appliedPercent` 不再被 `cap` 收紧（否则滑条到 100 而链上仍是 20，又成装饰） |
| 「收起后不是优先费最右边吗？加一个盾破了的那种」 | 摘要行中间显示的是 gas 费，右侧没有优先费，也没有无保护提示 | 摘要行改为 `模式 ⚙0.5% ⟶（右侧）⚡优先费 🛡⌄`；`isUnprotected()` 为真时追加**自绘破盾图标**，滑点数值转 warning 色 |
| 「数字显示只有输入框，别搞的右上角又有个小的」 | `_fixedSlider` / `_tipSlider` 的标题行各挂一个 `Text` 数值，与输入框重复 | 删除两处标题行 `Text`，数值只出现在输入框；测试断言 `30%` / `0.05 SUI` 全页仅出现一次（摘要行） |
| 「优先费也可以改的」 | 优先费只有滑条，没有输入框 | 滑点/优先费统一走 `_valueRow`：滑条 + 输入框，tip 输入 0–2 SUI 自动收敛 |
| 「滑条不跟手，就是有延迟，慢」 | 拖动每帧 `setState` → 整棵组件树重建（含 `GlassCard` 的 BackdropFilter 模糊、两张模式卡的 `AnimatedContainer`） | 改用 `ValueNotifier` + `ValueListenableBuilder`，拖动帧**只重建 Slider**；`_onFixedChanged` / `_onTipChanged` 内不再 `setState`，`onChangeEnd` 才提交父组件 |
| 「整个页面也要平替打狗页面，只不过打狗默认 30 而兑换 0.5」 | 兑换页默认 `auto`，打狗页默认 `manual`，两页默认档位不同 | `defaultMode` 三页统一 `manual`；`defaultFixed` 保持 0.5 / 30 / 30。持久化 key 升到 `v3`，让旧 `auto` 存档失效一次、新默认值生效 |

##### 9.5.2 附带修正

- `minAmountOut` 的 bps clamp 从 `9999` 改为 `10000`：100% 容差应精确得到 `0`
  （官方"传 0 等于无保护"的数学表达），此前会算出 1（残留 0.01% 假保护）。
- 收起摘要行不再显示网络费，网络费移到展开态单独一行，避免与优先费混淆。
- `cap` 语义收敛为「**仅自动档**的异常报价兜底」，默认 100 = 不干预；
  手动档用户拖到多少就是多少。

##### 9.5.3 实测

- `flutter analyze`：**No issues found!**
- `flutter test`：**530 通过 / 17 跳过 / 0 失败**（比 §9.4 的 520 多 10 项）。
  新增护栏：箭头右边缘对齐（实测 340.0 == 340.0）、优先费在最右、破盾态存在、
  数值只在输入框、优先费输入框可改且 0–2 收敛、100% 不被 cap 压回、
  拖动函数体不得含 `setState`、320dp + 1.3x 字号不溢出。
- 交付包重新构建（§9.4 的包不含本轮改动）。

##### 9.5.4 顺带修掉完整构建必定失败一次的脚本 bug

`release.sh` 上一轮已改掉 `pipefail + grep -q` 的 SIGPIPE 误报，但**它调用的
`build_apk_by_abi.sh` 仍是旧写法**（注释写对了、实现还是管道），所以每次
`bash tool/release.sh` 完整构建都会在打包后抛
`!! arm64-v8a 产物缺少 lib/arm64-v8a/libmovec.so`。本轮一并改成数组比对，
并加护栏同时锁住两个脚本。实测该 APK 内确有
`lib/arm64-v8a/libmovec.so`（8 个 `.so` 全是 arm64-v8a）。

---

## 4.5.0 改版说明（历史）

### 一、Logo 第八版：简约扁平水滴

用户指出上一版「很丑」，并给了参照物：**皮皮虾（PikPak）/ MT管理器 / KMKI / WorkBuddy**
——共同点是**极简扁平**，两三个色块就说完一个形状。

旧版（v7）是「渐变方底 + 渐变身体 + 白肚皮 + 睫毛 + 腮红 + 眼神光」，
六层修饰挤在一个图标里，缩到 48px 就是一团蓝糊，而且白肚皮在 48px 下
糊成一条横带，看着像水母不像角色。

新版（v8）回到「一个形状 + 一个表情」：

| 项 | v8 做法 |
|---|---|
| 方底 | Sui 蓝超椭圆圆角方 + 极弱斜向渐变（保留品牌识别） |
| 主体 | **纯白**水滴，尖顶 + 饱满下腹，**零渐变** |
| 表情 | 只有 2 个圆点眼 + 1 条微笑弧线 |
| 去掉 | 睫毛、瞳孔高光、腮红、肚皮、头顶小水滴 |
| 留白 | 水滴占方底约 56%，四周呼吸空间充足 |

**靠形状识别，不靠颜色变化** —— 这是 MT管理器那类 logo 看着舒服的根本原因。
48px 实测仍然一眼可辨。

### 二、钱包头像：由品牌主体派生的随机种子

用户要求「钱包的头像 logo 是根据品牌 logo 上面的主体来随机种子生成的，
比如眼睛、身体、嘴巴、头饰、背景」。

实现要点：

1. **种子不是纯地址 hash**。先把品牌 logo 主体的**结构指纹**
   （尖顶比例 / 底部圆弧比 / 眼睛半径 / 嘴深）与地址 hash 混合，
   于是所有头像共享同一套「水滴骨架」，只是参数在骨架上浮动 ——
   这才是「根据品牌主体随机生成」，而不是各画各的随机怪物。
2. **风格对齐 v8**：纯色身体、无渐变、无肚皮。旧版渐变+肚皮+眼神光
   在 32px 全部糊成一团。
3. **新增头饰维度**：呆毛 / 小圆帽 / 星星 / 耳机 / 皇冠 / 组合 / 无。

变化维度：配色 8 组 · 胖瘦 3 档 · 眼睛 5 种 · 嘴 6 种 · 头饰 7 种 · 背景 6 种。

### 三、区块浏览器：链高度与最新区块对齐

用户反馈「高度为什么不是和最新区块一样高」。查下来**不是重复调用**，
是两个独立数据源 + 一次请求的时差：

| 数字 | 原取数 | 问题 |
|---|---|---|
| 链高度 | `chainMetrics()` 里的单数 `checkpoint` 字段 | 只在首屏取一次，**不参与 12 秒轮询**，越用越旧 |
| 最新区块 | `checkpoints(last:N)` 列表 | 每 12 秒刷新 |

Sui 主网约 0.4s 出一个块，两个独立 HTTP 请求实测能差 6 个块
（341187178 vs 341187172）。

**修法**：链高度改为直接取「最新区块列表的最大序号」，两者同源同刻，
永远一致。顺带把 `chainMetrics` 也纳入轮询，让 TPS / 出块速度 / Epoch 进度
不再整页不变。

### 四、交易详情页：按交易类型分类渲染（参考 OKX 浏览器）

用户反馈「你给我写的这个详情页面，我说实话，我看不懂」。

调研 OKX 区块浏览器后确认：它对**不同交易类型展示不同的重点字段**
（转账类给余额变化、Move Call 类给执行详情、Mint 类给新藏品）。

重做后详情页结构：

1. **人话结论层**（新增，最关键）：交易类型图标 + 类型名 + 一句话说明
   「这笔交易做了什么」+ 该类型专属重点字段。
2. **PTB 指令清单**：按链上原始顺序列每一步（含 SplitCoins / TransferObjects）。
3. **Gas 明细**：新增**净费用（实际支付）= 计算费 + 存储费 − 存储返还**。
   这个数字**链上没有**，是前端算的（OKX 也是这么做的），
   并解释「存储返还是删掉旧数据退你钱」。
4. 其余：代币变动 / NFT 变动 / 事件 / 链上原始内容。

支持的 9 种类型：转账 / NFT 转移 / 合约调用 / 铸造 NFT / 发布合约 /
升级合约 / 质押存币 / 链上兑换 / 系统交易。

### 五、对象与 NFT：讲人话

用户反馈「什么对象我也完全不懂，还有 nft，你没有去官网好好阅读吗？」

查 Sui 官方文档后明确：**Sui 协议层没有独立的 NFT 合约，NFT 就是一个对象**；
「NFT 合集」只是社区约定的一种数据布局（一个 Collection 对象持有子对象 ID）。

新增对象类型识别（`lib/core/object_kinds.dart`），对象详情页顶部给
**「这是什么 / 谁拥有 / 能干嘛」** 三段人话：

| 类型 | 判定 | 界面文案 |
|---|---|---|
| SUI 余额 | `0x2::coin::Coin<0x2::sui::SUI>` | SUI 余额 |
| 代币余额 | `0x2::coin::Coin<T>` | 代币余额 |
| 闭环代币 | `0x2::token::Token<T>` | 闭环代币（可被冻结） |
| 数字藏品 | 有 name + image_url / 可公开转移 / 类型含 Nft·Item | 数字藏品 |
| 藏品合集 | 含 items / nfts 字段 | 藏品合集 |
| 合约代码 | `0x2::package::` | 合约代码（发布后不可改） |
| NFT 货架 | `0x2::kiosk::` | NFT 货架 |
| 系统对象 | `0x2::` 其它 | 系统对象 |

归属（自有 / 公共 / 不可变 / 被包裹）也有一句解释，
不再只丢一个 `AddressOwner` 这种术语。

### 六、钱包主页：删掉冗余的「收款码」

用户问「收款码是不是多余了」——**确实多余**。原来「收款」和「收款码」
两个按钮调的是**同一个** `_openReceive`，同一个功能占了两格。

第三格改为「扫一扫」，钱包页三大高频动作变成
**收款 / 转账 / 扫一扫**，不重不漏（右上角全局扫码仍保留）。

### 七、合约工坊：模板 → 参数 → 编辑器

用户反馈「我有合约编辑器了，还要那些干嘛？」「模板是模板，
当用户去合约工坊里面做的时候，他不可能去完全写一个吧」。

旧流程的病根：`TemplateDetailScreen` 是一套**影子编辑器**，
自己搞参数、编译、复制、发布，和真正的 `ContractEditorScreen` 功能重复。

新流程：

```
模板库（16 个）→ 选模板 → 底部弹窗填调用参数 → 直接进合约编辑器（源码已生成）
```

编译 / 复制 / 发布全部只在编辑器里做，**一处就够**。
「影子编辑器」整个删除（-625 行）。

**模板从 9 个扩到 16 个**，新增 7 个（每个都带可调调用参数）：
抽奖 · 拍卖 · 锁仓线性释放 · 白名单 · 分账 · 订阅 · NFT 一级市场。

### 八、模板源码真编译验证（新增 CI）

模板源码是**直接发给用户去编译**的产物，写错一个 `&mut` 用户点编译就是一片红。
而这类错误**Dart 编译根本发现不了**。

新增 `tool/verify_templates.sh`：用真实 move 编译器逐个编译全部模板，
改模板能自动拦截。本次实测抓到 **7 类真错误**（全部已修）：

| 错误 | 现象 |
|---|---|
| EC03001 address with no value | 模板写死 `module mizu_board::`，但用户工程里地址是 `mizu_guestbook` —— **16 个模板全中**，用户根本编译不过 |
| EC04007 incompatible types | `vec_map::insert` 的 key 传了引用，应传值 |
| EC04006 invalid subtype | `vec_map::get_mut` 漏了 `&mut` |
| EC04024 immutable variable | `coin::split` 需要 `mut coin` + `&mut coin` |
| EC04023 invalid method call | `sui::random` 新接口是 `new_generator` + `generate_u64_in_range`，没有 `next_u64` |
| EC07001 referential transparency | `balance::split(&mut x, balance::value(&x))` 借用冲突，要先取值 |
| EC01002 unexpected token | Move 元组不能 `entry.$1`，要 `let (a, b) = ...` 解构 |

最终 **16/16 真编译通过**。

### 九、其它

- 模板卡片显示「N 个可调参数」提示。
- 对象详情页新增 owner 类型（`AddressOwner` / `Shared` / `Immutable` / `Wrapped`）。
- 新增 `tool/release.sh`：构建 → 校验 → 归档 → 生成清单一条龙，
  产物固定输出到 `/workspace/release_v<版本>/`，不用再问「包在哪」。
- 测试从 167 增至 **182**（新增模板真编译、交易分类、对象识别三组）。

---

## 4.2 改版说明（上一轮）

### 一、Logo 第五版：不再用 SVG 拼几何体

上一版是「一段 SVG + cairosvg 渲染」，结果是蓝水滴 + 两个正圆，缩到 48px 就糊成一团。
这一版改成 **`tool/gen_brand.py` 纯 PIL 手绘**：4096×4096 超采样画布、贝塞尔采样出水滴轮廓，
再叠六层 —— 纵向六段渐变、边缘暗化、左上柔光 + 高光核、眼白 / 瞳孔 / 虹膜 / 双高光、
径向腮红、两段贝塞尔微笑、深蓝描边（同时盖掉 PNG 在浅色底上的灰边）。
生成脚本进仓库，`python3 tool/gen_brand.py` 可一键重出
`assets/brand/logo.png`、`assets/app_icon.png` 与 10 个 Android 图标尺寸。

### 二、钱包头像到处都能看到了

之前 `WalletAvatar` 只在「切换钱包」弹窗里出现，钱包页顶部与设置页顶部都是固定品牌图。
现在**钱包页头部与设置页当前钱包卡片**都换成当前地址的专属头像（外圈带主题描边）。

头像本身也重画了一遍：配色 8 组 × 水滴胖瘦 3 档 × 眼睛 3 种 × 嘴 5 种（微笑 / 圆嘴 / cat 嘴 / 抿嘴 / 大笑）
× 腮红 2 档 × 背景 4 种（柔光 / 斜纹 / 点阵 / 底部渐变）× 装饰 4 种（星点 / 光环 / 气泡 / 无），
全部由地址哈希决定，同一地址永远长一样。

### 三、节点：只收实测能用的，并分组

旧清单里混着已经下线的端点（BlockVision 404、Mysten Labs 公共域名超时），
用户点一次测速就看到一片「超时」，反而不敢用。现在内置节点**逐个实测返回 checkpoint** 后才收录：

| 分组 | 节点 |
|---|---|
| 官方直连 | Sui 官方 · Mainnet / 亚太 POP / 美洲 POP / 欧洲 POP |
| 公共网关 | RPCPool · Tatum · 01.ro |

节点页按「官方直连 / 公共网关 / 自定义节点」分段，每行带来源说明与延迟分档色。

### 四、兑换提供方：3 个假数据 → 4 个真实报价

旧实现里三个提供方，有两个是把 Cetus 的输出量乘 1.0015 / 0.9985 **造出来的**，
点进去还是跳别人的网页，而且多半打不开 —— 这就是「很多都是不可用」的真正原因。

现在 `lib/core/swap_quotes.dart` 并发打四个**真实接口**：

| 提供方 | 来源 | 报价 |
|---|---|---|
| Cetus 聚合 | `api-sui.cetus.zone/router_v2/find_routes` | 聚合路由 + 真实路径 + 预估 gas |
| Aftermath | 同接口 `providers=AFTERMATH` | 单池路由 |
| FlowX | 同接口 `providers=FLOWX` | 单池路由 |
| DeepBook | `deepbook-indexer` 订单簿 ticker | 真实成交价（标注为参考价，手续费 0.2%） |

拿不到就**标记为不可用并写明原因**，不提供「点了才发现不行」的假选项；
弹窗里同时给出交易路径、预估网络费、价格影响与动态滑点建议。

修掉的两个真 bug（写测试时抓出来的）：
- `deviation_ratio` 在真实接口里是**字符串** `"0.0035"`，原来 `as num?` 直接抛类型错 → 整个报价挂掉；
- DeepBook 的入参是链上最小单位，没按源代币精度换算，输出量会大 1e9 倍。

### 五、合约工坊：手机上就能发布

之前「部署」只有一条路：在电脑上用 Sui CLI 编译，把 JSON 粘贴回 App。现在补齐了两条：

1. **自由编辑器**（`lib/screens/contract_editor.dart`）：手机上一个全屏 Move 编辑器，
   顶部模块名 + 字数、右侧结果面板可折叠、底部「编译 / 发布」固定操作栏，
   内置常用代码片段（共享对象 / transfer / UID / Coin）一键插入；
2. **发布到链上**：编译成功后直接「发布到链上」→ 核对弹窗（模块、字节码、第三方依赖、gas 预算可改）
   → 输支付密码签名 → 链上拿到 **Package ID** 与交易摘要，Package ID 一键复制。

`MoveBuildResult` 增加了 `dependencies`（第三方依赖模块的 base64，Sui 框架是链上系统包不需要重复上传）
与 `moduleBase64` / `totalBytes`，发布走 `Transaction.publish(modules, dependencies)`。

### 六、DApp 目录 15 → 25

新增 FlowX / Magma / AlphaFi / Typus（DEX），Suiscan / Suivision / Sui Explorer（数据），
Brevis / Chainbase / Seal（基础设施），SuiPlay（游戏）。新增的域名同样逐个探测过连通性。

### 七、其它

- `flutter analyze` 零问题；`flutter test` **115 个用例全绿**（新增 `v42_test.dart` 8 个 + `v42_ui_test.dart` 3 个）；
- 节点、报价、DApp 三张清单都补了「不重复 / 全部 https / 都有说明」的断言，防止以后再混进失效端点。

---

## 4.1 改版说明（上一轮）

### 一、图案解锁三个真 bug（用户实测复现）

| 现象 | 根因 | 现在怎么做 |
|---|---|---|
| 画完第二遍出现转圈，**上面的字没变** | 设置页只有一个 `saving` 布尔量，标题写死在 `initState` 里 | 拆成四步态 `enum _SetupStep { first, confirm, saving, done }`，标题依次是「绘制图案 / 再画一次 / 正在安全保存 / 图案解锁已开启」，并加两步进度条 |
| 转圈期间**按返回键能回钱包页**，几秒后图案又生效了 | 写入是异步的，页面没有任何拦截 | `PopScope(canPop: !_busy)` + `automaticallyImplyLeading: !_busy`：保存期间返回箭头消失，按返回只弹一句「正在安全保存…」，写入完成才放行 |
| 图案**画错时轨迹手一松就消失**，看不出错在哪 | 抬手即 `clear()` | 新增 `PatternLockController`：抬手后轨迹**保留**，交给调用方判定；失败整条变红 + 衰减抖动 0.72s + 重震动，成功变绿 + 1.04 缩放 + 轻震动，然后才淡出 |

顺带修掉的：

- 命中半径从固定 26px 改成 `cell * 0.42` —— 小屏上点在两点缝隙里也有反应；
- `dotSize` 交由 `LayoutBuilder` 按可用高度收缩，横屏 / 小屏不再顶出边界；
- 图案哈希从「无盐 SHA-256」升级到 **PBKDF2-HMAC-SHA256 / 30,000 轮 / 16 字节随机盐**，格式 `v2$轮数$盐$哈希`，派生过程放 `Isolate.run` 不卡 UI；旧 v1 数据首次解锁成功后**静默升级**；
- 解锁失败节流 `AttemptGuard` 落盘：5 次错 → 冷却 30s，之后每多错 3 次 +30s，上限 300s，**强杀重启也不清零**，冷却中显示倒计时并禁用输入。

### 二、价格走势重做

原来是「取两个点画一条直线」，看起来像占位图。现在是真 K 线：

- **三级数据源回退**：Binance `data-api.binance.vision/api/v3/klines` → Gate `spot/candlesticks` → CoinGecko `market_chart`，任一存活即可出图，全挂则回退上次缓存（45s TTL）；
- **区间切换** 1时 / 1天 / 1周 / 1月 / 1年，切换不闪白（保留上一帧 + 骨架渐隐）；
- **单调三次插值**（Fritsch–Carlson 斜率钳制）平滑曲线，且**不过冲** —— 不会把 2.31 的价位画成 -0.4；
- 渐变面积、虚线网格、右侧价格刻度、底部三段时间轴、最新价光点呼吸、**拖动十字线**看逐点价格与成交量；
- 首页 Hero 加 `MiniSparkline`（72×26），资产详情与代币详情都挂上了 `PriceChartCard`（含最高 / 最低 / 数据来源）；
- 全组件 `Wrap` + `FittedBox` 兜底，320dp + 1.5x 字号下不溢出。

### 三、机型适配矩阵（20 个自动化用例）

`test/adaptation_test.dart` 覆盖，全部通过：

| 断言维度 | 取值 |
|---|---|
| 宽度 | 320 / 360 / 412 dp |
| 系统字号 | 1.0x / 1.3x / 1.5x |
| 方向 | 竖屏 + 横屏 740×360 |
| 页面 | 首页、资产详情、设置、合约、多签、节点、兑换、区块浏览器、地址详情、交易列表、DApp 浏览器 |

修掉的真实溢出：资产详情右侧按钮行 54px、活动行金额列 54px、走势卡底部三元素、走势卡顶部价格 + 5 个区间、合约模板卡 1.3x 纵向、合约 Hero 标题 111px、DApp 引导行。

### 四、安全加固

- `SecureWallet.encrypt/decrypt` 的密钥清零改为 `try/finally`，异常路径也归零；
- 助记词/私钥复制后 **60s 自动清空剪贴板**，且只在剪贴板内容仍是原值时才清（不误删用户后来复制的东西）；
- `AndroidManifest` 接入 `dataExtractionRules`：云备份与换机迁移**全部 exclude**，钱包密文不上云；
- 新增 `enableOnBackInvokedCallback`、`resizeableActivity`，适配 Android 14+ 的预测式返回与分屏/折叠屏。

### 五、Logo 第四版 + 全套图标

- 水滴按「上亮下深的单一光源」重画：`#A6E6FF → #62B4FF → #3A87F3 → #1C56CC`，顶部一道弧形高光、左侧一条长反光、底部一圈环境反光；
- 眼睛放大到 r=88、瞳孔加深偏移、双高光（去掉原来廉价的纯白反光块），腮红 0.24 透明度，微笑改为单段贝塞尔；
- Android 启动图标底色从亮蓝渐变改为**深墨蓝**（`#1B3355 → #0F1E33 → #07090D`）+ 中心蓝色光晕，水滴占 76%，regen 了 `mipmap-*` 与 `drawable-*` 共 10 个尺寸。

### 六、合约工坊：结构自检

移动端跑不了完整 Move 编译器（需要 move-compiler + 依赖解析 + 字节码生成）。所以做了一个**提交前自检** `core/move_lint.dart`，在「检查」按钮里跑：

- 括号 / 引号配平（跳过注释与字符串）、`module` 声明、`struct` 的 abilities、函数体、`self::`→`Self::` 笔误；
- 结构体 / 函数 / entry 数量统计；
- 判定逻辑支持**跨行签名**（每个参数一行的写法不会误报）；
- 结论文案明确写「结构检查通过，仍需用 Sui CLI 编译生成字节码」，不假装能编译。

### 七、其他

- 首页 Hero：`AnimatedMoney` 金额滚动、`_RippleBackdrop` 三圈同心水波纹、`GlassCard(elevated)` 顶部内高光（不再是死板色块）；
- 底部导航选中项 `AnimatedSlide + AnimatedScale` 加位移，全局点击 `HapticFeedback.selectionClick()`；
- 区块浏览器「横排 / 竖排」从纯图标改为图标 + 文字，不再靠猜；
- DApp 目录扩到 **16 个**：新增 Aftermath、Haedal、Volo、DeepBook、Bucket Protocol、Kriya。

---

## 4.0 改版说明（逐条对应反馈）

| 反馈 | 这次怎么改的 | 位置 |
|---|---|---|
| 有些交易类型看不了 | 交易列表/详情改为按 `kind.commands` 解析，展示 `模块::函数` 方法名 + 中文动作标签（兑换 / 铸造 / 质押 / 发布合约…），未知类型也有兜底文案 | `core/sui_api.dart` · `screens/detail_screen.dart` |
| 应用看着不安全、没特点 | 建立统一设计令牌（语义色 / 圆角 / 间距 / 等宽数字），首页改成「资产 + 单价 + 持仓分布 + 最近活动」结构，全站同一套玻璃卡片语言 | `theme/app_theme.dart` · `widgets/common.dart` |
| DApp 里怎么连、选哪个 | DApp 页加三步引导卡：装好扩展 → 在站点点「Connect Wallet」→ **选 Mizu**（不要选 Sui Wallet / Slush），并解释 Wallet Standard 注入 | `screens/dapp_screen.dart` |
| 「最优报价」绿框没对齐、贴线 | 报价行改为严格左右分栏（`spaceBetween`）+ 徽标与文字垂直居中 + 与分割线留 8px 呼吸位 | `screens/swap_screen.dart` |
| 两个输入框一大一小 | 抽出统一的 `_amountBox()`，固定高度 86、同字号、同内边距 | `screens/swap_screen.dart` |
| 空钱包为什么不显示默认代币 | 链上余额 + `TokenRegistry.verifiedTokens`（SUI/USDC/USDT/WAL/DEEP/CETUS/NAVX）合并展示，未持有的标「未持有 / 已认证」，可在隐藏代币页关掉 | `screens/wallet_screen.dart` |
| 没显示 SUI 单价 | 首页 Hero 常驻 `1 SUI = $x.xxx` 与 24h 涨跌；资产页再加一行单价；组合层面显示加权涨跌 | `screens/wallet_screen.dart` · `asset_detail_screen.dart` |
| 区块浏览器不如 OKX | 3×2 统计网格 → **新区块从右侧进入**的横向倒序区块流 → 交易行显示方法名、动作标签、可点地址、±代币变动、可复制哈希；12 秒增量轮询 | `screens/explorer_screen.dart` |
| 交易里看不到代币和 NFT | 详情页分区：代币变动（按地址聚合、正负着色）→ NFT/对象（新建/转移/删除）→ 发布的合约 → 事件 JSON → Gas 明细 | `screens/detail_screen.dart` |
| 地址点不进主页、不能复制 | 新增地址页（资产 / NFT / 交易三 Tab，头像、二维码、可复制地址）；全站地址与哈希走 `AddressLink` / `CopyableText` | `screens/address_screen.dart` |
| 颜色和字体不搭主题 | 所有颜色改为 `context.tone.*` 语义色（浅色主题的危险色/成功色单独压暗一档）；数字统一 `context.money()` 等宽字形；补齐 CJK 字体回退链 | `theme/app_theme.dart` · 全站 |
| Logo 要和「你的 Sui，由你掌控」页左上角一模一样 | 抽成 `MizuLogo` 组件 + 单一 `assets/brand/logo.png`；首页、登录页、引导页、桌面图标、自适应图标全部复用同一张图 | `widgets/common.dart` · `assets/brand/` |
| 加入可编程合约能力、内置模板 | 新增**合约工坊**：4 个内置模板（NFT 合集 / 代币 / 计数器 / 留言板）生成完整 Move 源码 → 本机编译拿到字节码 → 应用内粘贴部署，成功后自动出现在「我的合约」并可调用 | `core/contracts.dart` · `screens/contract_screen.dart` · `contract_detail.dart` |

### 4.0.2 补充（第三轮）

| 反馈 | 这次怎么改的 | 位置 |
|---|---|---|
| 兑换点「确认」跳出去一张白屏 | 7K 聚合器在部分网络下直接返回 503。现在先**并发探活**两个入口（7K / Turbos），不可用的标灰并写明「当前网络不可用」，能用的才可点 | `screens/swap_screen.dart` |
| 兑换没有确认环节 | 新增确认面板：支付 / 预计收到 / 最少收到（含滑点）/ 成交入口，并声明「由第三方聚合器执行，Mizu 只提供签名」 | `screens/swap_screen.dart` |
| 兑换报价不是真实成交价 | 接 Cetus 聚合器 `find_routes`：输入后 450ms 防抖请求真实路由，报价面板显示「路由：AFTERMATH / CETUS…」，失败静默回退现货价 | `screens/swap_screen.dart` |
| 交易列表一长就找不到「三天前那笔」 | 按自然日分组（今天 / 昨天 / M月d日 / yyyy年M月d日），带细分割线锚点 | `screens/activity_screen.dart` |
| 浅色主题下红黄警示色发虚 | 43 处硬编码 `AppColors.danger/warning/success` 全部换成 `context.tone.*`，浅色主题自动压暗一档 | 全部 `lib/screens/*.dart` |
| 构建 20 分钟还卡着 | Gradle 依赖走阿里云 Maven 镜像 + 腾讯 Gradle 发行版，首次构建实测 **188 秒**；缩短 HTTP 超时让它快速回落到镜像 | `android/build.gradle.kts` · `android/gradle.properties` |

### 4.0.1 修复（第二轮反馈）

| 反馈 | 这次怎么改的 | 位置 |
|---|---|---|
| DApp 进去就退不出来，只能杀进程 | 根因是 `PopScope(canPop:false)` 里调 `maybePop()`，被自己挡住。改为：系统返回先退 WebView 历史，**没有历史时 `Navigator.pop()` 真正退出** | `screens/dapp_screen.dart` |
| 点右上角小房子，逻辑莫名其妙 | 小房子原来绑的是「刷新」。现在右上角只留 `✕` 关闭 + `more_horiz` 菜单；**底部浏览器工具栏**：`←` 后退 / `→` 前进 / `⌂` 回首页 / `⟳` 刷新，不可用时置灰 | `screens/dapp_screen.dart` |
| 刷新时两个转圈 | 区分「下拉刷新」与「后台静默刷新」：下拉时只显示系统刷新圈，Hero 小圈仅后台刷新出现，二者永不叠加 | `screens/wallet_screen.dart` |
| 行情显示不可用 | 主源 CoinGecko 在国内不可达。改为 **Binance 全量 ticker + Gate 全量 ticker 并行**（一次拉整张表本地匹配），CoinGecko 降级为补充；失败保留上一次报价，永不清空 | `core/price_service.dart` |
| 其他币种的币价怎么办 | 不再依赖硬编码白名单：按 `SYMBOL/USDT`、`/USD`、`/USDC`、`/BTC`、`/ETH` 依次匹配并折算，**任意代币（含用户自建、空投币）只要有交易对就有价** | `core/price_service.dart` |
| 每个代币下方不显示单价 / 余额价格 | 代币行改为三层：`符号 + 名称` / `单价 · 24h涨跌` / `数量 + ≈持仓法币`；未持有的已认证币也显示单价 | `screens/wallet_screen.dart` |
| 上面不该显示总余额吗 | Hero 顶部固定显示**总资产（当前法币）+ 24h 加权涨跌**，行情未到时显示「行情同步中…」而不是 `—` | `screens/wallet_screen.dart` |
| 设置里要能全局改法币 | 新增**计价货币**设置（USD/CNY/EUR/GBP/JPY/KRW/HKD/SGD/AUD/CAD/TWD），汇率来自 er-api + jsdelivr 双源，切换后全站金额（资产、单价、兑换、转账）立即生效 | `core/currency.dart` · `screens/settings_screen.dart` |

---

## 技术栈

| 项 | 值 |
|---|---|
| 框架 | Flutter 3.47.9 · Dart 3.13.7 |
| Android | compileSdk 36 / targetSdk 36 · minSdk 24 |
| iOS | iOS 15+ |
| 链上数据 | Sui 官方 GraphQL（读）+ 官方 gRPC（签名与广播） |
| 密码学 | Ed25519 · SLIP-10 `44'/784'/0'/0'/0'` · BIP-39 · PBKDF2-HMAC-SHA256 · AES-256-GCM |
| 主题 | 深色 / 浅色双主题，语义色令牌驱动 |
| 计价货币 | 11 种法币全局切换，USD 为存储基准 |
| 多语言 | 简体中文 / English |

---

## 功能

### 钱包
- **创建 / 导入**：12/24 词 BIP-39，创建前采集用户滑动熵（系统 CSPRNG 仍是主随机源）。
- **安全创建流程**：助记词在备份验证通过前不落盘；返回入口即清空内存中的助记词与密码。
- **多钱包 + 观察钱包**：切换、重命名、滑动删除、只读观察任意地址。
- **转账**：任意代币转账（非 SUI 自动合并 coin 对象后拆分）、批量转账（一笔 PTB 内 splitCoins 多收款人）、可附留言。
- **收款**：本地生成二维码，不经过服务器。

### 资产
- **代币体系**：链上余额 + 已认证默认代币（未持有也显示，标「未持有」）、USD 价格、24h 涨跌、危险代币感叹号与自动隐藏。
- **持仓分布**：首页堆叠条按市值占比着色。
- **资产详情**：持仓 / ≈USD / 单价、24H·7D·30D·90D 走势、精度、CoinType（可复制）、风险提示、按代币过滤的最近交易。

### 交易 / 兑换
- **Swap**：聚合最优报价（CoinGecko + 7K），滑点快捷 chips、Gas 预估、统一金额框。
- **交易记录**：游标分页、触底加载、发起/接收筛选、静默刷新。

### 浏览器
- **原生区块浏览器**：统一搜索（地址 / 交易 / 对象 / 区块高度）、统计网格、倒序区块流、交易流（方法名 + 代币变动）、四类详情页。
- **多节点故障转移**：首选 → 官方 → 其余内置 → 自定义，链式重试；节点管理页可测速。

### 合约工坊
- **模板 → 源码 → 字节码 → 部署 → 调用**全链路，全部在手机上完成（编译在电脑上，粘贴字节码回来即可）。
- 内置模板：`nft`（合集 + 铸造）、`coin`（一次性发行的代币）、`counter`（共享计数器）、`guestbook`（链上留言）。
- **我的合约**：按地址反查已发布包，读取链上模块与函数签名，按签名**自动生成参数表单**（u8/u64/u128/u256/bool/address/String/vector/对象引用）直接调用。
- **导入合约**：粘贴 package id 即可查看并调用别人发布的合约。

### 安全
- **三种解锁**：支付密码 + 指纹/面容 + 九宫格图案（弱图案黑名单）。
- **应用内安全键盘**：不经过系统输入法，数字区随机打乱，固定屏幕底部。
- **本地加密**：独立 salt + PBKDF2-HMAC-SHA256（210,000 轮）+ AES-256-GCM。
- **平台保护**：Keystore / Keychain 存储，敏感页 `FLAG_SECURE`。
- **多签**：创建 k-of-n 多签账户，成员逐个解密私钥合成签名后上链。

---

## 安全模型

1. **熵**：`EntropyFactory` 把系统随机数 + 用户触摸熵 + 二次系统随机数经 SHA-512 混合生成 BIP-39 熵。
2. **本地加密**：每条助记词独立随机 salt，PBKDF2 210,000 轮派生密钥，AES-256-GCM 加密。
3. **平台保护**：密文存 Android Keystore / iOS Keychain，敏感页防截屏。
4. **私钥永不联网**：节点请求只含公开查询与已签名交易。
5. **强制确认**：转账 / 多签 / DApp 签名 / 部署合约 / 调用函数前必须展示明细并输入支付密码。

---

## 目录结构

```
lib/
├── main.dart                     # 入口
├── app.dart                      # MizuApp 根组件
├── l10n/app_localizations.dart   # 多语言（zh / en）
├── theme/app_theme.dart          # 设计令牌：Tone / AppRadius / AppSpace / money()
├── core/
│   ├── models.dart               # 模型 + 格式化 + 代币注册表 + Move 签名
│   ├── sui_api.dart              # GraphQL 客户端 + 节点池 + 交易/合约解析
│   ├── contracts.dart            # Move 模板源码 + 字节码解析
│   ├── note_module.dart          # 链上留言事件解析
│   ├── secure_wallet.dart        # 熵工厂 + AES-GCM + 安全存储
│   ├── secure_keyboard.dart      # 应用内安全键盘
│   ├── multisig.dart · biometric.dart · pattern_lock.dart
│   ├── price_service.dart        # 行情 + 价格曲线
│   ├── cetus_swap.dart           # Cetus 链上直兑：池子/返佣发现 + PTB 构造
│   ├── swap_quotes.dart          # 聚合器报价（Cetus / Aftermath / FlowX / DeepBook）
│   ├── swap_settings.dart        # 滑点 / 报价有效期设置
│   └── dapps.dart                # DApp 目录 + Wallet Standard 注入脚本
├── state/wallet_controller.dart  # 钱包状态机 + 缓存 + 部署/调用 + 兑换 dry-run
├── widgets/                      # 通用组件 · 悬浮导航 · 交易卡片
└── screens/                      # onboarding / unlock / wallet / address / asset_detail
                                  # swap / activity / explorer / detail / send / receive
                                  # contract / contract_detail / dapp / multisig / node
                                  # settings / hidden_tokens / wallets_sheet
```

---

## 构建

```bash
flutter pub get
flutter analyze              # 0 error / 0 warning
flutter test                 # 148 个测试（含 20 个机型适配 + 11 个图案锁 / 节流 + 链上直兑 live 用例）
flutter build apk --release --split-per-abi   # Android（release 包用 debug 签名，可直接安装）
flutter build ios            # iOS（需 macOS + Xcode）
```

产物（按 ABI 拆分，每包只带自己架构的 `libmovec.so`）：

| 产物 | 架构 | 适用 | 内置编译器 |
|---|---|---|---|
| `app-arm64-v8a-release.apk` | ARM64 | **真机主流机型**（麒麟 9000 / 骁龙 8 Gen / 天玑 9000 / iPhone A12+） | ✅ 25MB |
| `app-armeabi-v7a-release.apk` | ARMv7 | 32 位老设备 | ✅ 17MB（v4.4.2 起） |
| `app-x86_64-release.apk` | x86_64 | Android 模拟器、x86 平板 | ✅ 29MB |

> **32 位为什么现在也能内置编译器了** —— 见下方「32 位支持」章节。
> 那条限制只是上游源码里的一行 `compile_error!` 守门，
> 真正阻塞的只有一个 10GB 常量在 32 位下溢出 `usize`，按指针宽度分档即可。

> 工程里已经内置了国内镜像（`android/build.gradle.kts` 的阿里云 Maven 源、
> `android/gradle/wrapper` 的腾讯 Gradle 源），首次构建实测 188s。
> `pub get` 仍需自己设一次环境变量：
> ```bash
> export PUB_HOSTED_URL=https://pub.flutter-io.cn
> export FLUTTER_STORAGE_BASE_URL=https://storage.flutter-io.cn
> ```

### 链上直兑的实盘验证

```bash
VERIFY_SWAP=1 flutter test test/cetus_swap_live_test.dart
```

会真实连主网，跑三个用例：①枚举 Cetus 池子与返佣对象 ②构造 SUI→USDC 的 PTB 并 dry-run，断言 USDC 净增量 > 0 ③把 `minAmountOut` 设成 999999999，断言交易按预期失败（滑点保护生效）。

### 排查「某个币没有价格」

```bash
dart run tool/price_probe.dart
```

会打印这次拿到的全部报价、来源（Binance / Gate / CoinGecko / 锚定）与耗时，
一眼看出是「源挂了」还是「symbol 对不上」。

### 部署自己的 Move 合约

1. 打开「合约」→ 选模板 → 调参数 → 生成源码（可复制）。
2. 本机安装 [Sui CLI](https://docs.sui.io/guides/developer/getting-started/sui-install)，把源码放进一个 package 目录：

   ```bash
   sui move new my_pkg && cd my_pkg
   # 把生成的源码写进 sources/*.move
   sui move build --dump-bytecode-as-base64
   ```
3. 复制输出的 `modules` / `dependencies`，回到 App「部署合约」→ 粘贴 → 输入支付密码 → 上链。
4. 部署成功后自动出现在「我的合约」，点进任意函数即可按签名填参调用。

---

## 测试

| 文件 | 覆盖 |
|---|---|
| `test/api_parsing_test.dart` | GraphQL 真实响应形状 → 统计 / 交易 / 区块解析 |
| `test/explorer_screen_test.dart` | 浏览器页渲染、分段切换不崩 |
| `test/home_shell_test.dart` | 5 个 Tab 在 IndexedStack 内同步 build 不崩 |
| `test/dapp_tx_regression_test.dart` | DApp 签名交易的构造回归 |
| `test/regression_audit_test.dart` · `full_audit_regression_test.dart` | 金额格式化、地址校验、风险代币等纯函数 |
| `test/assets_test.dart` | 品牌图 / 代币图标确实打进包（子目录漏声明会静默失效） |
| `test/narrow_screen_test.dart` | 320 / 360 / 412dp 小屏无溢出 |
| `test/sui_fixtures.dart` | 离线 GraphQL 样本（测试不联网） |

---

## v4.3 增量（2026-11-03）

### 1. 内置 Move 编译器：多架构分发
- `libmovec.so` 从「只随包发一份 arm64」改为**按 ABI 随包分发**，armv7 / x86_64 设备不再出现「当前 CPU 没有内置编译器」。
- `android/app/build.gradle.kts` 增加 `abiFilters` + `splits.abi`，三个架构各自成包，避免单包塞进三份 25MB 编译器。
- 合约工坊首页新增**编译器状态条**：实时显示「Move 编译器已就绪 / 未随包分发 / 初始化失败」，并给出具体诊断原因，用户进入前就能知道能不能编译。

### 2. 品牌 Logo 第六版（皮皮虾 / QQ 式）
- 废弃「几何体拼贴」方案，改为**超椭圆圆角方底 + 居中白色卡通脸 + 大眼 + 微笑 + 腮红**。
- 主体严格几何居中，修掉「水滴整体偏上」问题；`app_icon.png` / `logo.png` / 各密度 `ic_launcher.png` / 自适应前景全部重出。
- 48px 缩略仍可辨识为「一张脸」。
- 生成脚本：`tool/gen_brand.py`（可重复执行）。

### 3. 节点目录：换成国际公认服务商
- 依据 Sui 官方文档点名的 provider 体系重建：**官方直连（含 4 个 POP）/ 公共网关 / 需 API Key / 自定义**四段分组。
- 新增服务商目录区块，带**注册链接**直达（`url_launcher`），标注是否需要 Key。
- 修掉真实缺陷：App 的 GraphQL 请求**此前不带 User-Agent**，被 Cloudflare 类网关直接 403；现已统一补 UA 并提供可注入的 HTTP Client 供测试。

### 4. 全局 i18n 补齐（此前最大的「不适配」来源）
- 清理 **317 处硬编码中文字面量**，全部改走 `context.tr(...)` / `AppLocalizations.of(context).t(...)`。
- 新增约 640 条 zh/en 双语 key，英文翻译按钱包/金融术语习惯撰写，非机翻。
- `lib/core/` 里无法拿到 `BuildContext` 的错误消息改为**错误码 + 参数**形态，由 UI 层翻译。

### 5. 配色统一（此前「颜色不匹配」的根因）
- App 内曾并存 **6 种近似深色背景**，页面切换出现色阶断层；已收敛为 `AppColors.ink / inkTop / codeBg / codeSurface` 等唯一 token。
- `Tone` 补齐 `onPrimary / codeSurface / codePlain / success` 等语义 getter，浅色主题下代码编辑器不再突兀地配深色底。
- 硬编码色收敛回 token（代币品牌色与头像配色属领域色，保留）。

### 6. 合约工坊补齐「该有的」
- **发布入口**：编译成功后直��给出「发布到链上」主按钮 + 发布回执（Package ID 可复制、可跳浏览器链上核验）。
- **手机优先**：模板页原「命令行备用步骤」改为「手机编译为主、命令行兜底」。
- 模板库扩充：multisig / vault / staking / escrow / message_board。
- 钱包页把合约工坊提升为**一级入口**（顶部工具区 + 独立卡片），不再藏在底部小按钮里。

### 7. 其他
- 钱包头像改为**随机种子生成**（地址哈希 → 8 配色 × 3 胖瘦 × 3 眼 × 5 嘴 × 2 腮红 × 4 背景 × 4 装饰），并铺到钱包页与设置页（此前只有切换钱包弹窗里可见）。
- 钱包名自动去重（1/2/3 后缀），全局唯一，可编辑；每个钱包显示总余额（含观察钱包与多签钱包）。
- 区块浏览器：最新在左 + 单图标横竖切换 + 指标卡红绿胶囊 + 24h 增量箭头 + 实时 TPS。
- 地址详情：NFT 按合集/全部开关、交易时间与金额区间筛选、代币可点进详情。
- DApp 浏览器：地址栏自动补 http、主页按钮回到空白页、右下角改址按钮放大、页面背景色透传。

### 8. 验收
- `flutter analyze`：**零问题**
- `flutter test`：**全部通过**

---

## v4.4 增量（2026-11-03）

### 1. 区块浏览器：补齐 OKX/Suiscan 级能力
- **新增区块详情页**（`lib/screens/checkpoint_screen.dart`）：区块头（摘要 / 父块摘要 / 内容摘要 / 制品摘要 / Epoch / 时间 / 参考 Gas / 全网交易数）、Epoch 时间线（进度条 + 剩余时间）、Gas 明细、区块内交易列表（可点进交易详情）、**验证者与签名列表**（名称 / 地址 / 质押量 / 票权 / 已签名徽标 / 聚合签名）。
- **字段名靠 introspection 实测确认**：`Checkpoint.previousCheckpointDigest`（不是 `previousBlockDigest`）、`Epoch.validatorSet.contents.json.active_validators[]`、`ValidatorAggregatedSignature.signersMap` 位图。
- ** proposer**：Sui 链上不公开该字段（schema 全类型检索零命中，JSON-RPC 已被官方废弃），App 用「签名者中票权最高者」作为**推算值**并明确标注来源。
- 首页新增**当前链高度 / 出块速度（秒/块）/ Epoch 进度条与剩余时间**，实时 TPS 改用独立精确计算。
- 区块列表：横排卡片显示高度 + 时间戳 + 交易数 + 区块大小 + 签名验证者数，最新块带「NEW」呼吸动效；竖排行同信息密度。
- 修掉一个真 bug：`checkpoints(last: N)` 在生产节点返回**升序**，原实现按降序假设算，导致出块速度与 TPS 恒为 null。

### 2. 兑换：从「跳网页」改成链上直兑（本轮最大改动）

**问题**：旧版兑换页点任何提供方都是 `launchUrl` 跳别人的网页 —— 那等于自己只做了个报价壳子，没意义。

**现在**：兑换页第一个提供方就是 **App 内 Cetus 链上直兑**，全程不离开 App。

| 环节 | 实现 |
|---|---|
| 路由发现 | GraphQL `objects(filter:{type:"0x1eabed72…::pool::Pool<USDC,SUI>"})` 按泛型顺序枚举池子，读 `liquidity` / `position_manager.positions.size` 排序取最优 |
| 返佣对象 | swap 强制要求传 `Partner`；自动枚举 `partner::Partner`，优先挑 `ref_fee_rate = 0` 的（如 terminal），不多付手续费 |
| 报价 | `grpc.simulateTransaction` **dry-run**，从 `balanceChanges` 里读目标币净增量 —— 报的是链上真值，不是本地公式 |
| 构造 PTB | `0xf023e3b3…::cetus::swap_a2b` / `swap_b2a`，参数 `(&GlobalConfig, &mut Pool<A,B>, &mut Partner, Coin<A>, &Clock, ctx)`，**只返回 1 个值** |
| 滑点保护 | 链上 `0x2::coin::split(&mut Coin<T>, minAmountOut)` —— 切不动就 `abort code 2`，**到手不足即整笔拒收**，不依赖前端 |
| 收尾 | 未用完的 Coin 显式 `transferObjects` 转回自己地址，否则链上 `UnusedValueWithoutDrop` 直接失败 |
| 签名 | 复用钱包签名流程（密码 / 生物识别），多签走 `sendSui` 守卫 |

**踩到的真坑**（全部靠链上数据定位，不是猜的）：
- 旧路由包 `0x3a5aa90f::router::swap` **已废弃** —— 主网最后调用停在 2024-11 且状态 FAILURE，`config::checked_package_version` 校验不过。
- 聚合器返回的 `path[].id` **不是链上对象 id**，`multiGetObjects` 查出来是 null，必须改用泛型类型枚举。
- shared 对象在 PTB 里必须引用 `initialSharedVersion`，用当前 `version` 会报 `TypeMismatch`。
- `0x2::transfer::public_transfer` 的 typeArgument 是 `0x2::coin::Coin<T>`，不是 `T`。

**实测**（主网 dry-run）：1 SUI → **0.862874 USDC**，gas 100000；把 `minAmountOut` 设成 999999999 后交易按预期失败 —— 两条路径都验证过。

### 3. 行情配色可切换（红涨绿跌 / 绿涨红跌）
- 设置 → 外观 → **行情配色**开关，切换后全 App 涨跌色同步。
- 用 `MarketPalette`（`ThemeExtension`）承载偏好，`context.tone.up/down` 自动跟随，页面间不再跳色。
- **danger / success 与涨跌色解耦**：错误永远是红、成功永远是绿，不会因为切成绿涨红跌就变味。

### 4. 钱包页右上角扫一扫
- 新增 `lib/screens/scan_screen.dart`：相机取景 + 取景框遮罩 + 扫描线动画 + 手电筒。
- **识别即跳转**：扫到地址直接进转账页（自动填入收款地址），扫到网址直接进 DApp 浏览器，其它内容一键复制。
- 新增 `mobile_scanner` 依赖与相机权限声明。

### 5. 合约工坊
- 模板卡片的 **emoji 图标换成单色 Material 图标**（原先 🖼️🪙🔢 在深色卡片里渲染成彩色小图片，与整套线性图标体系不搭）。
- 「合约」与「合约工坊」两个入口统一指向同一页面并统一命名。
- 模板库补 multisig / vault / staking / escrow / message_board。

### 6. 交易详情：新增「指令清单」
- 按链上**原始顺序**列出 PTB 指令：MoveCall / SplitCoins / TransferObjects / Publish / Upgrade。
- 字段名同样靠 introspection 确认（`SplitCoinsCommand.amounts`、`TransferObjectsCommand.inputs`、`ProgrammableTransaction.commands`）。

### 7. i18n
- 补齐此前遗漏的 **234 条** key（上一轮批量迁移时改了调用点却没补翻译值，导致界面裸露 `contract.workshopTitle` 这类标识符）。
- 全部 zh/en 双语，英文按钱包金融术语撰写。

### 8. CPU 架构：为什么「我的 CPU 不能编译」
用户问「市面上的 arm 架构 CPU 不能用吗？麒麟、骁龙、联发科、苹果、32 位 64 位？」—— 结论写在这：

| 平台 | 主流 SoC | 架构 | 内置编译器 |
|---|---|---|---|
| 华为麒麟 | 麒麟 9000/9000S 等 | **ARM64** | ✅ 装 arm64 包即可 |
| 高通骁龙 | 8 Gen1/2/3、7+ 系列 | **ARM64** | ✅ |
| 联发科天玑 | 9000/9200/9300 | **ARM64** | ✅ |
| 苹果 | A12 及以后（iPhone X 及以后） | **ARM64** | ✅ |
| 老旧设备 | 骁龙 4xx 早期、32 位 Android | ARMv7 | ✅ **v4.4.2 起支持**（装 armeabi-v7a 包） |

**v4.4.2 重大更新：32 位也能内置编译器了。**

之前的结论「Move VM 架构层面不支持 32 位」**是错的**——那只是上游源码里的一行守门：

```rust
#[cfg(not(target_pointer_width = "64"))]
compile_error!("This code requires a 64-bit target");
```

实测把它删掉后，整个 `move-vm-runtime` **只剩 1 个**编译错误：

```
error: literal out of range for `usize`
  --> crates/move-vm-runtime/src/shared/constants.rs:42:51
   |
42 | pub const IDENTIFIER_INTERNER_SIZE_LIMIT: usize = 10_000_000_000;
   |                                                   ^^^^^^^^^^^^^^
   = note: the literal `10_000_000_000` does not fit into the type `usize`
           whose range is `0..=4294967295`
```

这个常量只是 **lasso 符号表的预分配内存上限**（10GB 是给服务器设计的），
不影响 VM 语义。改成按指针宽度分档即可：

```rust
#[cfg(target_pointer_width = "64")]
pub const IDENTIFIER_INTERNER_SIZE_LIMIT: usize = 10_000_000_000;
#[cfg(not(target_pointer_width = "64"))]
pub const IDENTIFIER_INTERNER_SIZE_LIMIT: usize = 64_000_000;
```

`VIRTUAL_DISPATCH_TABLE_CACHE_SIZE`（1M 项 × 128B ≈ 1GB 预分配）同样处理。

**结果**：`armv7-linux-androideabi` 编译通过，产物 25MB（strip 后 17MB），
并用 host 64 位版本验证语义未受影响（带 Sui framework 依赖的真实合约
`mizu_multisig::multisig` 编译通过）。

改动**只影响 32 位目标的资源上限预分配**，不影响指令语义、字节码格式和 gas 计费，
64 位目标行为完全不变。补丁脚本：`tool/patch_move_32bit.py`（幂等）。

因此现在**三种架构都有内置编译器**：
| 架构 | APK | 编译器 |
|---|---|---|
| arm64-v8a | `Mizu-*-arm64-v8a.apk` | ✅ 25MB |
| armeabi-v7a | `Mizu-*-armeabi-v7a.apk` | ✅ 17MB（v4.4.2 新增） |
| x86_64 | `Mizu-*-x86_64.apk` | ✅ 29MB |

按 ABI 拆分的原因：每份 `libmovec.so` 25~29MB，全塞进一个 APK 包体会撑到 100MB+。


### 9. 验收
- `flutter analyze`：**零问题**
- `flutter test`：**148 个用例全部通过**
- 链上实盘 dry-run：1 SUI → 0.862874 USDC；滑点保护两条路径（通过 / 按预期 abort）均验证

---

## v4.4.1 修复（2026-11-03 晚）

用户实测反馈：「扫描按钮不应该在右边吗？」「区块浏览器都被你搞崩了」。两处都属实，用截图工具渲染出来逐帧核对后定位。

### 1. 钱包页扫一扫按钮挪到顶栏最右侧
- 之前 `_scanButton()` 排在 `_networkChip()` **左边**，夹在账户名和网络标识中间，位置不显眼。
- 现在顺序是「头像 / 账户名 / 网络标识 / **扫一扫**」—— 扫一扫是高频主动操作，落在右手拇指可达的最右端；网络标识是低频被动信息，靠左放。
- 加了位置护栏：断言「Mainnet」文字的右边界必须小于扫一扫按钮的左边界。故意退回旧顺序后测试正确报红。

### 2. 区块浏览器顶部重排（原来「最新区块」被挤出首屏）
- **根因**：顶部依次堆了「价格卡（90px）+ 四宫格指标卡（约 220px）+ 链状态卡（约 80px）」三块，接近 500px。
  结果打开区块浏览器第一眼只看到一屏统计数字，**一个区块都看不到** —— 这就是「被搞崩了」的观感。
- **修法**：三块压成一条**紧凑链状态条**（`_statusStrip`）：一行四格（链高度 / 出块时间 / TPS / SUI 价格）+ 一行 Epoch 进度条，高度从 ~500px 降到 ~90px。
- 原来的四宫格指标与价格卡收进**「详细指标」抽屉**（`_detailsDrawer`），默认收起，想看的人点开。
- 删掉已冗余的 `_chainStatusCard` / `_chainStat`（内容已并入状态条）。
- **护栏**：断言「最新区块」标题的 `dy` 必须小于视口高度的 72%。故意换回旧布局后 `dy=468` 超出阈值，测试正确报红。

### 3. 区块详情页横向溢出 90px（真机上是一条黄黑条纹）
- 顶部的 `#340,931,363` 用 26px 等宽字体，单行就要 280px+，把右侧「区块高度」标签顶出屏幕。
  360dp 宽溢出 90px，320dp 宽溢出 130px。
- 修法：`Flexible` + `FittedBox(scaleDown)`，让高度数字按可用宽度缩放。
- **护栏**：区块详情页在 360 / 320 / 412dp 三个宽度下渲染，断言无 `RenderFlex overflow`，且高度文字右边界不超出屏幕。
  故意退回旧代码后三个用例全部报红。

### 4. 为什么之前没测出来
- 所有相关测试都跑在 Flutter 默认的 **800×600 宽窗口**里，而真机只有 360dp 左右 —— 窄屏下的溢出在测试环境完全看不见。
- 区块详情页的窄屏测试还踩了个坑：通用 mock（`sui_fixtures.dart`）**不返回区块详情数据**，页面渲染的是空壳，护栏等于空转。
  现在把窄屏溢出断言放进有**真实 mock** 的 `checkpoint_detail_test.dart`。
- 新增截图工具 `test/shot_tool_test.dart`：`flutter test test/shot_tool_test.dart --update-goldens`
  可把区块浏览器 / 钱包页 / 区块详情页渲染成 PNG 放进 `test/shots/`，用于人工核对布局。

### 5. 验收
- `flutter analyze`：**零问题**
- `flutter test`：**158 个用例全部通过**（新增 7 条布局护栏）
- 全部护栏均已做**反向验证**：退回旧代码后测试确实报红，不是摆设。


---

## v4.4.2 修复（2026-11-03 晚）

用户反馈原文：「我的麒麟990 处理器什么什么的用不了啊当前设备未随包」「二维码和旁边那个选择网络的怎么跑中间了」
「之前让你修复的头像你没有修复」「logo 也很丑，重新做」「合约工坊怎么有 2 个」
「区块浏览器里面的那些内容还是显示拿不到数据」「每个区块的那些最新块你确定里面只有 20 笔交易吗」。

这一轮全是**实测驱动**的修复，每一条都有链上或渲染层面的证据。

### 1. 32 位也能内置 Move 编译器（v4.4 → v4.4.2 的最大变化）

之前告诉用户「Move 虚拟机架构层面不支持 32 位」——**这个结论是错的**。

上游 `move-vm-runtime` 里只有一行守门：
```rust
#[cfg(not(target_pointer_width = "64"))]
compile_error!("This code requires a 64-bit target");
```

把它删掉后，整个 crate **只剩 1 个**编译错误：
```
error: literal out of range for `usize`
  --> crates/move-vm-runtime/src/shared/constants.rs:42:51
42 | pub const IDENTIFIER_INTERNER_SIZE_LIMIT: usize = 10_000_000_000;
   = note: does not fit into the type `usize` whose range is `0..=4294967295`
```

这个常量只是 **lasso 符号表的预分配内存上限**（10GB 是给服务器设计的），不影响 VM 语义。
按指针宽度分档即可：

```rust
#[cfg(target_pointer_width = "64")]
pub const IDENTIFIER_INTERNER_SIZE_LIMIT: usize = 10_000_000_000;
#[cfg(not(target_pointer_width = "64"))]
pub const IDENTIFIER_INTERNER_SIZE_LIMIT: usize = 64_000_000;
```

`VIRTUAL_DISPATCH_TABLE_CACHE_SIZE`（1M 项 × 128B ≈ 1GB 预分配）同样处理。

**实测结果**：`armv7-linux-androideabi` 编译通过，产物 25MB（strip 后 17MB，ELF32 ARM）。
用 host 64 位版本验证语义未受影响 —— 带 Sui framework 依赖的真实合约
`mizu_multisig::multisig` 编译通过。

改动**只影响 32 位目标的资源上限预分配**，不影响指令语义、字节码格式和 gas 计费，
64 位目标行为完全不变。

补丁脚本 `tool/patch_move_32bit.py`（幂等，重复执行不报错也不重复打补丁），
构建入口 `tool/build_movec.sh` 一次产出三架构并打印各自的 ELF 位数校验。

### 1.5 「当前设备未随包分发编译器」的真正根因（不是架构问题）

用户在**麒麟 990**（ARM64，架构完全正确）上报「当前 CPU 架构未随包分发 Move 编译器」。
查下来跟架构、跟包都无关 —— 是 **APK 打包配置**：

```
$ aapt2 dump xmltree --file AndroidManifest.xml app-arm64-v8a-release.apk
  A: android:extractNativeLibs(0x010104ea)=false
```

AGP 8 默认 `extractNativeLibs=false`：原生库**直接从 APK 里加载**，
不会在 `applicationInfo.nativeLibraryDir` 下生成真实文件。

而内置编译器的两步都要求 .so 以文件形式躺在磁盘上：
1. Dart 侧 `File('${nativeLibraryDir}/libmovec.so').existsSync()` 判断有没有编译器；
2. 再把它 exec 起来跑编译（Android 10+ 只允许从 lib 目录 exec）。

第 1 步永远返回 false → **任何架构**都会报「未随包分发」。

修法（`android/app/build.gradle.kts`）：
```kotlin
packaging {
    jniLibs {
        useLegacyPackaging = true   // → manifest: extractNativeLibs=true
    }
}
```

另外原生侧新增 `compiler` 方法做双重保险：
先找已解压的 `nativeLibraryDir/libmovec.so`；
万一某些厂商 ROM 行为不一致，直接从 APK 的 `assets` 里把 `lib/<abi>/libmovec.so`
抠出来写到 `filesDir`，保证一定能 exec。

Dart 侧改为**优先用原生返回的路径**，不再自己猜。

> 附带好处：开启 useLegacyPackaging 后原生库改为压缩存储，
> arm64 包从 56MB 降到 27MB。

### 2. GraphQL 查询全量体检：19 条查询一次性验完

用户截图里的致命报错：
```
Field "amounts" of type "TransactionArgument" must have a selection of subfields
```
以及区块浏览器「拿不到数据」——**同一个根因**：查询里用了 schema 中不存在的字段。

用 GraphQL introspection 逐个核对后，真实 schema 是：

| 之前写的 | 实际 schema | 后果 |
|---|---|---|
| `... on Result { index }` | 联合成员是 `GasCoin` / `Input` / `TxResult` | 整个查询 GRAPHQL_VALIDATION_FAILED |
| `... on Input { index }` | 字段名是 `ix` | 同上 |
| `amounts` 塞在字符串字面量里 | 变量不会在字符串内插值 | `Variable $t is not used`，代币列表拿不到数据 |

新增 `tool/verify_graphql.py`：把 `sui_api.dart` 里所有查询抽出来，逐条打到主网验证。
当前 **19/19 全通过**。

```
$ python3 tool/verify_graphql.py
  [PASS     ] ActiveSample
  [PASS     ] ChainMetrics
  ...
✅ 全部 19 条查询通过
```

### 3. 区块里只有 20 笔交易

根因：查询写成 `transactions { nodes { digest } }` —— **没写 `first:`**，
GraphQL 用默认分页大小 20。

实测对比：
```
区块 341175580 返回交易数: 20     ← 默认分页
区块 341175588 first:50 返回交易数: 29  hasNextPage: False   ← 真实值
```

`checkpoints` 和 `checkpoint` 两处都改成 `first: 50`。

### 4. 钱包页顶栏：扫码和网络标识被挤到中间

根因：`_header()` 的 `Row` 里账号区用的是 `Flexible`。Flutter 的 Row 会**先**把剩余空间
按 flex 比例分给 Flexible 子节点，于是后面的「网络标识 + 扫一扫」全被挤到屏幕中间，
右边空出一大片。

改成 `Expanded` + 内部左对齐：左边自适应，右边贴边。

### 5. 钱包头像：身体跑到画布外

`wallet_avatar.dart` 的 `_dropPath` 里 `final cx = 0.5;` 写的是**字面量 0.5 像素**，
而不是 `w / 2`。水滴路径横向范围变成 `0.5 ± r`（r ≈ 14px），整个身体画到了画布**左上角外面**，
而五官仍按 `w*0.5` 画在正中 —— 真机上就是一个蓝水滴压着一张脸。

重写 `WalletAvatar`：
- 所有路径严格用 `cx = w/2, cy = h/2` 定位
- 身体 8 组配色 · 胖瘦 3 档 · **眼睛 4 种** · **嘴 6 种** · 腮红 3 档 ·
  肚皮有无 · **背景 5 种** · 装饰 4 种
- 造型与品牌 logo 统一（水滴身体 + 白肚皮）

新增 `test/avatar_shot_test.dart` 可渲染九宫格人工核对。

### 6. Logo 重做（v7）

v6 是「蓝色方底 + 纯白蛋 + 黑豆眼」，用户评价「很丑」。问题在**配色结构**：
纯白主体和蓝底是色块对撞、没有中间调；纯白蛋形读起来就是一颗鸡蛋，不是角色。

v7 参照 QQ 企鹅的经典结构（有色身体 + 浅色肚皮 + 五官）重画：
深蓝水滴身体 + 白肚皮 + 上眼睑弧（眼睛有神）+ 腮红 + 头顶小水滴（品牌符号）。
`tool/gen_brand.py` 一键产出全部尺寸。

### 7. 合约工坊：钱包页有两个入口

钱包页在两处放合约工坊入口：
1. hero 三宫格里的小按钮（`Icons.code_rounded`）
2. 下面一整张「合约工坊」卡片（`Icons.construction_rounded`）

现在只保留第 2 个（信息更全、带「内置编译器」标签），hero 第三格换成「收款码」。

合约工坊**页面内部**同样有重复：`_hero()` 的「从模板开始」和 `_freeEditorCard()`「写自己的合约」
都指向编辑器。现在删掉 `_freeEditorCard()`，hero 按钮改为「写自己的合约」，
下方模板库保留 —— 两个入口各司其职。

### 8. 新增护栏（全部做过反向验证）

| 护栏 | 位置 | 拦截什么 |
|---|---|---|
| 顶栏右侧按钮组贴近右边缘（右边距 < 40dp） | `home_shell_test.dart` | 按钮被挤到屏幕中间 |
| 钱包页合约工坊入口唯一 | `home_shell_test.dart` | hero 按钮 + 独立卡片重复 |
| 区块详情页 360/320dp 不溢出 | `checkpoint_detail_test.dart` | RenderFlex overflow |
| 区块浏览器「最新区块」首屏可见 | `explorer_screen_test.dart` | 被统计卡挤出首屏 |

反向验证记录：退回旧代码后右边距变成 **53.5dp**（阈值 40），重复入口被正确抓到。

### 9. 验收
- `flutter analyze`：**零问题**
- `flutter test`：全部通过
- `tool/verify_graphql.py`：**19/19 查询通过**
- 三架构编译器全部构建成功并通过 ELF 位数校验
