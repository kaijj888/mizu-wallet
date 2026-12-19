# Contributing to Mizu

Thanks for wanting to help! Mizu is a self-custodial Sui wallet written in Flutter (Dart) with a small native Android signing layer.

**[中文摘要](#中文摘要)** is at the bottom.

## Before you start

- Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) (or [中文版](docs/ARCHITECTURE.zh-CN.md)) to understand the layering: UI → `WalletController` → `lib/core` → chain.
- The **Launchpad ("打狗") module is work in progress**. Changes there are welcome, but expect churn; the rest of the app is the stable surface.
- Never post mnemonics, private keys, keystore files or `key.properties` in issues, PRs or screenshots.

## Requirements

| Tool | Version |
|---|---|
| Flutter | SDK with Dart `>= 3.10.0` (project built with Flutter 3.x) |
| JDK | 17 |
| Android SDK | `compileSdk 36` (set `ANDROID_HOME` / `ANDROID_SDK_ROOT`) |

iOS is not required for day-to-day work; the iOS project is currently unverified.

## Local setup

```bash
flutter pub get
flutter run            # debug build on a device / emulator
```

Release builds need your own keystore (the repository ships none):

```bash
keytool -genkey -v -keystore mizu-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias mizu
```

Then create `android/key.properties` (ignored by git):

```properties
storePassword=...
keyPassword=...
keyAlias=mizu
storeFile=/absolute/path/mizu-release.jks
```

```bash
flutter build apk --release --split-per-abi
```

A missing keystore fails the build on purpose (fail-closed) — do not "fix" that by falling back to debug signing.

## Tests & checks

Run these before opening a PR:

```bash
flutter analyze        # must have 0 errors
flutter test           # 121 files / 840 cases, fully offline
```

- Most tests mock HTTP through `SuiApi.instance.clientForTest = MockClient(...)` and `LiveSwapHub.instance.clientForTest`. Reuse `test/sui_fixtures.dart` or add a fixture there.
- Golden screenshot tests are skipped unless you run `flutter test --update-goldens`.
- UI / layout changes should add or update a test at **320 dp width and 1.3× text scale** to catch overflows.
- Preview screenshots (for inspection only):

  ```bash
  flutter test tool/preview/<name>_preview.dart --update-goldens
  flutter test tool/preview/readme_shots_preview.dart --update-goldens
  ```

- Mainnet probes (`flutter test tool/live_probe.dart`, files in `tool/probe/`) hit real Sui endpoints. Run them manually when touching chain queries; they are not part of the offline suite.
- README images are generated with `python3 tool/gen_readme_images.py` (needs Pillow + `qrcode`); the script also verifies the sponsor QR code decodes to the address in the READMEs.

## Code conventions

- **Layering**: `lib/core/` must stay widget-free; UI goes in `lib/screens/` and `lib/widgets/`. State lives in `lib/state/wallet_controller.dart`.
- **Secrets**: never log or persist mnemonics/private keys; keep the Dart heap free of private keys. Native signing logic lives in `android/.../SuiKeySigner.java` + `MainActivity.kt`.
- **Data honesty**: if a value cannot be fetched reliably, show an explicit "no quote / unavailable" state. Never fake numbers or estimate holder counts/market caps. Label snapshots vs live data accurately.
- **Tests**: pure logic changes need unit tests; bug fixes should come with a regression test that fails before the fix.
- **Strings**: add every new UI string to the correct table under `lib/l10n/` (`app_localizations.dart`, `strings_extra.dart`, or `strings_launchpad.dart`) for **both `zh` and `en`**. A missing key renders as the raw key.
- **Theming**: use tokens from `lib/theme/` (`context.tone`, `AppType`, spacing constants) instead of hard-coded colors or font sizes.
- **Dependencies**: avoid adding packages unless necessary. If you do, make sure the license is compatible with MIT and update `THIRD_PARTY_NOTICES.md`.
- **Formatting**: follow the existing style; run `dart format` on files you touch.
- **Commits**: keep them focused; a clear summary in English or Chinese is fine.

## Pull request checklist

- [ ] `flutter analyze` reports 0 errors
- [ ] `flutter test` passes (add tests for your change)
- [ ] No keys, `android/key.properties`, `android/local.properties`, `build/` or `*.hprof` committed
- [ ] New strings exist in both `zh` and `en`
- [ ] Behavior matches the feature-status tables in `README.md` / `README.en.md` (update them if a feature was finished or its limits changed)
- [ ] PR description states **what changed and how it was verified** (device/test names)

Use the PR template; link related issues.

## Reporting security issues

Please **do not** open a public issue with exploit details. Contact the maintainer privately first (e.g. via the GitHub profile on the repository), then coordinate disclosure. Wallet vulnerabilities are handled with priority.

## 中文摘要

- 先读 [架构说明](docs/ARCHITECTURE.zh-CN.md)；分层是 UI → `WalletController` → `lib/core` → 链上
- 环境：Flutter（Dart ≥ 3.10.0）、JDK 17、Android SDK 36；`flutter pub get` 后 `flutter run`
- 签名密钥不进仓库；本机用 `keytool` 生成 keystore 并写 `android/key.properties`（已被忽略）；缺密钥时构建会 fail-closed
- 提 PR 前跑 `flutter analyze`（0 error）和 `flutter test`（121 个测试文件 / 840 条用例，全离线）；改 UI 要补 320dp + 1.3× 字号不溢出的测试
- `lib/core/` 不依赖 Widget；核心逻辑改动必须有单测；修 bug 要带回归测试
- 新文案必须同时加到 `lib/l10n/` 对应表的 `zh` 与 `en`；漏 key 会把 key 显示在界面上
- 数据要诚实：拿不到就显示「暂无报价」，不伪造数字，不估算持有人数/市值；快照与实时数据要标清楚
- 不提交 `key.properties`、`*.jks`、`local.properties`、`build/`、`*.hprof`；不贴助记词/私钥/截图里的敏感信息
- 新币板块（打狗）还在开发中，相关改动可以提，但注意它仍在变动
- 安全问题不要公开带利用细节的 Issue，先私下联系维护者
