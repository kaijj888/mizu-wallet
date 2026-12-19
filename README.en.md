# Mizu · Self-Custodial Sui Wallet

[![License](https://img.shields.io/badge/license-MIT-3b82f6.svg)](LICENSE)
[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
[![Android APK](https://img.shields.io/badge/Android-APK%20download-3DDC84?logo=android&logoColor=white)](https://github.com/kaijj888/mizu-wallet/releases/latest)
[![Version](https://img.shields.io/badge/version-4.9.22-5aa0ff.svg)](https://github.com/kaijj888/mizu-wallet/releases)

[简体中文](README.md) · **English**

![Mizu — Sui self-custodial wallet](docs/images/hero.png)

**Mizu** (Japanese for "water", same root as Sui) is a **non-custodial Sui wallet** for Android / iOS with a **native block explorer**, a **Move contract workshop**, **SuiNS domain management**, **Cetus swaps**, and a new-token board (Launchpad — work in progress).

Keys never leave your device. Chain reads and writes go through Sui's official GraphQL / gRPC endpoints; prices and trades come straight from on-chain events. Mizu never takes custody, never stores your mnemonic, never fabricates data.

Current version: **4.9.22** (versionCode 67) · License: [MIT](LICENSE) · Developer docs: [Architecture](docs/ARCHITECTURE.md) / [Contributing](CONTRIBUTING.md)

---

## Contents

- [Download & Install](#download--install)
- [Feature Status](#feature-status)
- [Screenshots](#screenshots)
- [Features](#features)
- [Data Sources & External Services](#data-sources--external-services)
- [Developer Documentation](#developer-documentation)
- [Tech Stack](#tech-stack)
- [Project Structure](#project-structure)
- [Where to Change What](#where-to-change-what)
- [Quick Start](#quick-start)
- [Tests](#tests)
- [Security Model](#security-model)
- [Unfinished Work & Known Limitations](#unfinished-work--known-limitations)
- [Sponsor](#sponsor)
- [License](#license)
- [Contributing](#contributing)

---

## Download & Install

Prebuilt APKs are available — no build required:

**[Download from GitHub Releases](https://github.com/kaijj888/mizu-wallet/releases/latest)**

| File | ABI | Size | Who it is for |
|---|---|---|---|
| `Mizu-4.9.22-android-arm64-v8a.apk` | arm64-v8a | 29.1 MB | **Recommended** — most Android phones from recent years |
| `Mizu-4.9.22-android-universal.apk` | All (arm64-v8a + armeabi-v7a + x86_64) | 73 MB | Pick this if you are unsure about your device ABI |
| `Mizu-4.9.22-android-armeabi-v7a.apk` | armeabi-v7a (32-bit) | 27.6 MB | Older 32-bit Android devices |
| `Mizu-4.9.22-android-x86_64.apk` | x86_64 | 30.9 MB | Android emulators / x86 tablets |

- Package: `com.mizu.mizu_wallet` · versionName `4.9.22` (universal versionCode 67; ABI splits get architecture prefixes from the build tools)
- Signing certificate SHA-256: `7c51af4b0989ad45ac1273d7ad891725fcbe793a07c073a8207764f98e1e4ffd` (all four APKs share the same certificate, `CN=Mizu Wallet`)
- Install: allow "Install unknown apps" for your browser/file manager. Play Protect may warn about an unknown developer — expected for self-signed APKs; verify the certificate fingerprint above first
- Each Release page includes SHA-256 checksums for its APKs
- There is **no in-app auto-update**; return to Releases for new versions and install over the old one (same signature keeps your data)
- This is a self-custodial wallet: back up your mnemonic immediately after setup and **never** share it

---

## Feature Status

What works today, and what does not.

> Device status: **everything except the new-token board (Launchpad / "打狗"), which is still work in progress**, has been tested on a real device by the maintainer and works normally — wallet, transfers, receive, swap, SuiNS, multisig, block explorer, Move workshop, and DApp browser.

- ✅ Implemented: usable today
- ⚠️ Partial / with clear boundaries
- ❌ Not implemented: intentionally not offered, or not built yet

### ✅ Implemented

| Module | What you can do |
|---|---|
| Wallet management | Create, import mnemonic (BIP39 + SLIP-0010 ed25519), watch-only address; multiple wallets; signer is destroyed and open screens are closed on wallet switch / auto-lock |
| Signing & unlock | Native Android Ed25519 signing — the private key never enters the Dart heap; fingerprint / pattern are **decryption factors**; secure keyboard, sensitive clipboard handling, root / jailbreak advisory |
| Transfer & receive | Send SUI and any token, QR scanning, receive QR; use a SuiNS domain directly as recipient; on-chain notes (`mizu::note`); priority fee and gas estimation |
| Swap | Cetus-pool quotes and orders: best-pool selection, slippage settings, price-impact warnings |
| Assets & markets | Portfolio chart, token list (price / 24h change), token detail (profile, market card, Cetus pool breakdown), local profile cache (6h TTL) |
| Live trades | Subscribes to Cetus `SwapEvent`, **8-second polling**; opening a token page backfills the latest 50 on-chain trades |
| SuiNS domains | Domain list & detail, on-chain live pricing (`PricingConfig`), address records, reverse lookup, primary name, domain transfer; register / renew entry points (payment opens the official site) |
| Multisig | Device-local k-of-n multisig accounts and transfers — member wallets must be imported on this device; per-member weights and threshold |
| Block explorer | Live checkpoint feed, network overview, transaction / object / address / package / checkpoint lookup (native implementation — not a web wrapper) |
| Move workshop | Template → compile → publish → call; bundled Move compiler (arm64-v8a / armeabi-v7a / x86_64) |
| DApp browser | Built-in DApp directory; WebView injects Wallet Standard and the legacy `window.suiWallet`; signature requests verify their origin (anti-iframe phishing) |
| Networks & UX | Mainnet / testnet / devnet switch, custom nodes with latency test; Chinese / English; dark design system |

### ⚠️ Partial / In Progress

| Feature | Current boundary |
|---|---|
| **New-token board (Launchpad / "打狗")** | **Work in progress, not final**: list, detail, simple chart, recent trades and buy/sell panel exist as drafts, but are still changing and are not guaranteed to work or be complete. Do not rely on this module yet |
| SuiNS registration & renewal | Quotes, term selection and availability work; **payment** redirects to the official SuiNS site — no in-app payment |
| Multisig | Device-local only: wallets meeting the threshold must be imported on this machine to collect signatures and send. **No** cross-device proposals or remote signature collection |
| Price chart | Simple line chart (drag readout, auto downsampling); historical candles come from a bundled snapshot, only the latest trades are merged live. **No** advanced indicators or pinch/zoom gestures |
| Liquidity / depth | Counts **Cetus SUI-quoted pools only** — not whole-chain depth |
| Move compiler | Unsupported ABIs (e.g. x86) fall back to a structural self-check and cannot compile on-device |
| iOS | `ios/` project is in the repo but has **not** been fully verified on a device |

### ❌ Not Implemented

| Feature | Notes |
|---|---|
| In-app SuiNS registration / renewal payment | Two-step PTB (`init_registration` → `finalize_payment` → `register`) is not wrapped; quote + redirect only |
| Cross-device multisig proposals | No on-chain proposal object, QR signature collection, or async co-signing flow |
| Multi-level subdomains (e.g. `a.b.sui`) | The official GraphQL API does not resolve them; the UI says so explicitly |
| Pro candlesticks & indicators | MA / EMA / BOLL / VOL / MACD and pan/zoom gestures are not wired into the current pages; the old `launch_candlestick.dart` is kept but unused |
| Automatic historical candle updates | History comes from the bundled snapshot `assets/onchain/markets.json` and does not update on its own |
| WebSocket push | Trades, latest price and new-token list use HTTP polling (8 s / 20 s), not push |
| Holder count / market cap / social data | Not done: Sui has no reliable census; Mizu hides the number rather than estimate it |
| More DEXs and quote assets | Bluefin, Turbos and USDC-quoted pools are not integrated |
| Liquidity column in the home token list | Not done: the list shows balance, price, 24h change; pool depth lives on the token detail page |
| WalletConnect | Not done: DApp interaction is limited to the built-in WebView (Wallet Standard) |
| Hardware wallets | Not done: software wallet only |
| Cloud backup / mnemonic recovery | Not offered by design — non-custodial, nothing is uploaded or held |
| x86 Move compiler | Not provided: `libmovec.so` ships only for arm64-v8a / armeabi-v7a / x86_64 |
| In-app auto-update | Not provided: download a new APK from GitHub Releases and install over the old one |

---

## Screenshots

![Screenshots: Swap, Block Explorer, Launchpad (WIP), DApp browser](docs/images/showcase.png)

> Screenshots use sample data to show the UI; real values come from the chain.

<p>
<img src="docs/images/suins.png" alt="SuiNS domain detail" width="270">
<img src="docs/images/token-market.png" alt="Token market depth (Cetus pools)" width="270">
</p>

Left: SuiNS domain detail (address record, primary name, transfer) · Right: Cetus multi-pool market depth on a token page (sorted by reserve, expandable)

---

## Features

### Wallet & security
- **Create / import / watch**: BIP39 + SLIP-0010 ed25519 mnemonic import, new wallet, read-only watch address
- **Multiple wallets**: switch at will; switching or auto-locking destroys the signer and closes every open screen
- **Native signing**: private keys sign in the Android native layer and never enter the Dart heap; falls back to a zeroable in-memory signer when the platform channel is unavailable
- **Fingerprint / pattern unlock**: not a UI gate — they are **decryption keys**; without them the locally encrypted mnemonic cannot be opened
- **Hardening**: root / jailbreak detection (advisory only, never locks you out), secure keyboard, sensitive clipboard handling, cleartext traffic disabled
- **Custom & hidden tokens**: add any Sui coin by Coin Type and hide tokens you do not want to see

### Assets & markets
- Portfolio overview, 24h change, fiat conversion (follows the global currency setting)
- Token detail: profile & metadata, market card, **Cetus pool breakdown** (sorted by reserve, expandable, drained pools listed separately), simple price chart
- **Live trades**: subscribes to Cetus `SwapEvent`; recent trades and latest price follow the chain (8 s polling + backfill of the latest 50 trades on open)
- Local profile cache (`ProfileCache`, 6h TTL) for instant reopen

### Transfer & receive
- Send SUI and any token; QR scan; receive QR
- **SuiNS resolution**: use a domain directly as the recipient
- **On-chain notes**: publish a message on-chain as a transaction event via the `mizu::note` module (auto-publishes the module on first use)
- Priority fee and gas estimation; confirmation and failure reasons

### Swap
- Quotes and orders against Cetus pools
- Aggregates multiple pools for best depth; slippage settings; price-impact warnings

### SuiNS domains
- Domain list & detail; **on-chain live pricing** from `PricingConfig` (different yearly fees for 3 / 4 / 5+ character names); register & renew entry points
- Domain transfer, address record editing, reverse lookup, primary name
- Register / renew **payment** opens the official page; no in-app payment (see [Feature Status](#feature-status))

### Multisig
- **Device-local multisig**: combines imported member wallet Ed25519 public keys with weights into a k-of-n multisig account
- Multisig transfer: collects partial signatures from members and submits once the threshold is met; weights and threshold are configurable
- No cross-device proposals / remote collection

### New-token board (Launchpad / "打狗") — WIP
- New-token list and detail: price, change, stage, pool info (draft)
- Simple price chart, recent on-chain trade backfill and live increments (draft)
- Buy/sell panel (amount, slippage, quote, sign & confirm) (draft)
- **Status: work in progress, unfinished** — see [Feature Status](#feature-status)

### Block explorer
- Live checkpoint feed; network overview (SUI price, TPS, volume)
- Transaction / object / address / package / checkpoint lookup and detail

### Move contract workshop
- Template → compile → publish → call
- **Bundled Move compiler** (`libmovec.so`, shipped in the APK, works offline, includes Sui / MoveStdlib framework sources)
- Falls back to a structural self-check with next steps when the compiler is unavailable

### DApp browser
- Built-in DApp directory, opened in a WebView
- Injects Wallet Standard (plus legacy `window.suiWallet`); signature requests verify their origin (anti-iframe phishing)
- WalletConnect and external-browser connections are not supported

### Experience
- Dark design system; Chinese / English (`zh` / `en`)
- Mainnet / testnet / devnet switch; node latency test and custom node
- Page transitions are horizontal slides only; tab switches never scale

---

## Data Sources & External Services

| Data | Source | Notes |
|---|---|---|
| Chain reads / writes | Sui official GraphQL (`graphql.{mainnet,testnet,devnet}.sui.io`), gRPC / full nodes | Switch networks and add custom nodes |
| Cetus pools, quotes, trades | Cetus on-chain Pool objects and `SwapEvent` | List sorted by pool reserve; orders pick by active liquidity; trades polled every 8 s |
| SuiNS | SuiNS on-chain records, `PricingConfig`, GraphQL `nameRecord` / `address(name:)` | Falls back to the NFT owner when the target record is empty |
| Historical candles / pool snapshot | `assets/onchain/markets.json` | **Snapshot captured at release time — not live** |
| Reference token prices | Binance, Gate.io, CoinGecko public endpoints | USD reference only, converted to your display currency; falls back to on-chain SUI pricing |
| Token icons & metadata | On-chain `coinMetadata`, TrustWallet assets, jsDelivr mirror | Cached locally |
| Fiat FX rates | `open.er-api.com` and jsDelivr `currency-api` (whichever responds) | Falls back to native SUI pricing offline — never invents a rate |
| Move compiler | Bundled `libmovec.so` | Cross-compiled from [MystenLabs/sui](https://github.com/MystenLabs/sui)'s Move toolchain (Apache-2.0) |

Third-party licenses are listed in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Every external endpoint is public read-only — no API keys or accounts needed.

---

## Developer Documentation

| Document | Contents |
|---|---|
| [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) · [Chinese](docs/ARCHITECTURE.zh-CN.md) | Architecture overview, module responsibilities, signing/unlock flow, on-chain data flow, extension points |
| [CONTRIBUTING.md](CONTRIBUTING.md) | Dev setup, build, tests, code conventions, PR checklist |
| [docs/DEVLOG.md](docs/DEVLOG.md) | Per-version changelog, root-cause notes and pitfalls (Chinese) |
| [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) | Third-party components and licenses |

---

## Tech Stack

| Area | Choice |
|---|---|
| Framework | Flutter (Dart SDK `>=3.10.0 <4.0.0`) |
| Sui SDK | `sui_dart` (GraphQL / gRPC / cryptography) |
| Local storage | `flutter_secure_storage`, `shared_preferences` |
| Biometrics | `local_auth` |
| Networking | `http` |
| QR | `mobile_scanner`, `qr_flutter` |
| Browser | `webview_flutter`, `url_launcher` |
| Cryptography | `crypto`, `pointycastle`, `bip39_plus` |
| Tests | `flutter_test` (121 test files, 840 passing cases) |

---

## Project Structure

```text
mizu/
├── lib/                             # App source (~116 Dart files)
│   ├── main.dart                    # Entry: crash log, portrait lock, config load
│   ├── app.dart                     # Root widget: onboarding / unlock / home
│   ├── state/
│   │   └── wallet_controller.dart   # Wallet state machine: wallets, lock, network, assets
│   ├── core/                        # Pure logic & chain interaction (no widgets)
│   │   ├── sui_api.dart             # Sui GraphQL / gRPC client and node pool
│   │   ├── signer.dart              # Signing abstraction: native / in-memory fallback
│   │   ├── secure_wallet.dart       # Encrypted wallet storage & unlock
│   │   ├── biometric.dart / biometric_vault.dart / pattern_lock.dart  # Fingerprint / pattern decryption
│   │   ├── suins.dart / suins_domain.dart / suins_pricing.dart        # SuiNS resolution & pricing
│   │   ├── cetus_pools.dart / cetus_swap.dart / swap_quotes.dart /
│   │   │   swap_settings.dart / slippage.dart                         # Swap & slippage
│   │   ├── price_history.dart / price_service.dart / onchain_price.dart  # Markets & candles
│   │   ├── token_meta_service.dart / token_profile.dart /
│   │   │   profile_cache.dart / coin_inspect.dart                     # Token metadata & cache
│   │   ├── launchpad_*.dart                                           # Launchpad (WIP)
│   │   ├── move_compiler.dart / move_lint.dart / contracts.dart       # Move workshop
│   │   ├── multisig.dart            # Device-local multisig
│   │   ├── note_module.dart         # On-chain notes (mizu::note Move module)
│   │   ├── currency.dart / price_notation.dart / slippage.dart        # Fiat & price display
│   │   ├── tx_intent.dart / tx_kinds.dart / gas_estimate.dart /
│   │   │   priority_fee.dart                                          # Transactions & gas
│   │   └── onchain/                 # On-chain data layer
│   │       ├── market_snapshot.dart     # Bundled DEX market snapshot
│   │       ├── dex_market_repository.dart  # Market repository
│   │       └── live_swap_feed.dart      # Cetus SwapEvent live trade feed (polling)
│   ├── screens/                     # Screens (wallet, send, receive, swap, domains, multisig,
│   │                                #   explorer, contract workshop, DApp, settings, 20+ total)
│   ├── widgets/                     # Shared widgets & charts
│   │   ├── common.dart / sheets.dart / motion.dart / liquid_tabs.dart
│   │   ├── price_chart.dart         # Simple price chart (drag readout, downsampling)
│   │   ├── token_info_cards.dart    # Token market & pool cards
│   │   ├── launch_simple_chart.dart # Launchpad price chart
│   │   ├── launch_candlestick.dart  # Pro candlestick chart (kept, currently unused)
│   │   └── wallet_avatar.dart       # Brand droplet avatar
│   ├── l10n/                        # Chinese / English strings
│   └── theme/                       # Design system (colors, type, spacing, motion)
├── assets/
│   ├── app_icon.png / app_icon_foreground.png / brand/
│   ├── coins/                       # Token icons
│   ├── fonts/                       # Subscript digit subset font
│   ├── move/                        # Framework sources used by the bundled Move compiler
│   └── onchain/markets.json         # DEX market snapshot (historical candles & pools)
├── android/                         # Android project
│   ├── app/src/main/kotlin/.../MainActivity.kt   # Platform channels: signing, biometrics, Keystore
│   ├── app/src/main/java/.../SuiKeySigner.java   # Native Ed25519 signer (zeroable seed)
│   ├── app/src/main/jniLibs/<abi>/libmovec.so    # Bundled Move compiler (~71 MB)
│   └── app/build.gradle.kts         # Signing config (fail-closed when keys are missing)
├── ios/                             # iOS project (not fully verified)
├── test/                            # 121 test files / 840 cases
├── tool/                            # Dev & verification scripts
│   ├── live_probe.dart              # Mainnet live probe
│   ├── preview/                     # Screenshot scripts (incl. readme_shots_preview.dart)
│   ├── gen_readme_images.py         # Generates README hero / showcase / sponsor images
│   ├── probe/ / signer_vectors/     # On-chain & signature vector checks
│   ├── release.sh / build_apk_by_abi.sh / build_movec.sh
│   └── gen_brand.py etc.
├── docs/
│   ├── ARCHITECTURE.md / ARCHITECTURE.zh-CN.md  # Architecture (English / Chinese)
│   ├── DEVLOG.md                    # Development log (Chinese)
│   └── images/                      # README images (hero / showcase / sponsor, etc.)
├── .github/                         # Issue / PR templates
├── README.md / README.en.md         # Chinese / English docs
├── CONTRIBUTING.md                  # Contribution guide
├── THIRD_PARTY_NOTICES.md           # Third-party components & licenses
├── pubspec.yaml                     # Dependencies & version (4.9.22+67)
├── analysis_options.yaml
└── LICENSE
```

---

## Where to Change What

| Goal | Look here |
|---|---|
| App entry & startup | `lib/main.dart`, `lib/app.dart` |
| Wallet state, lock, network switch | `lib/state/wallet_controller.dart` |
| Chain reads / writes (GraphQL / gRPC, nodes) | `lib/core/sui_api.dart` |
| Transaction signing | `lib/core/signer.dart`, `android/.../SuiKeySigner.java`, `MainActivity.kt` |
| Fingerprint / pattern decryption | `lib/core/biometric_vault.dart`, `pattern_lock.dart`, `lib/screens/pattern_setup_page.dart` |
| Mnemonic encryption & wallet storage | `lib/core/secure_wallet.dart` |
| SuiNS domains & pricing | `lib/core/suins*.dart`, `lib/screens/domains_screen.dart`, `domain_register_screen.dart` |
| Swap & Cetus pools | `lib/core/cetus_pools.dart`, `cetus_swap.dart`, `lib/screens/swap_screen.dart` |
| Token detail & live trades | `lib/screens/asset_detail_screen.dart`, `lib/core/onchain/live_swap_feed.dart` |
| Charts | `lib/widgets/price_chart.dart`, `launch_simple_chart.dart` |
| Launchpad detail (WIP) | `lib/core/launchpad_*.dart`, `lib/screens/launch_detail_screen.dart` |
| Move workshop | `lib/core/move_compiler.dart`, `lib/screens/contract_*.dart` |
| Block explorer | `lib/screens/explorer_screen.dart`, `detail_screen.dart` |
| On-chain notes | `lib/core/note_module.dart` |
| Multisig | `lib/core/multisig.dart`, `lib/screens/multisig_screen.dart` |
| DApp injection | `lib/core/dapps.dart`, `lib/screens/dapp_screen.dart` |
| Translations | `lib/l10n/` |
| Design system | `lib/theme/` |
| Version history & pitfalls | `docs/DEVLOG.md` |

---

## Quick Start

### Requirements

- Flutter SDK (Dart `>= 3.10.0`)
- Android SDK (compileSdk 36) and JDK 17
- Android is the primary target; the iOS project is included but needs your own setup and verification

### Get dependencies & run

```bash
flutter pub get
flutter run
```

### Build a release APK

The repository **does not include** a release signing key. Generate your own keystore first:

```bash
keytool -genkey -v -keystore mizu-release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias mizu
```

Then create `android/key.properties` (ignored by `.gitignore`):

```properties
storePassword=your-store-password
keyPassword=your-key-password
keyAlias=mizu
storeFile=/absolute/path/mizu-release.jks
```

Then build:

```bash
flutter build apk --release
# Or split per ABI (recommended — the bundled libmovec.so is large):
flutter build apk --release --split-per-abi
```

> A missing keystore fails the build explicitly (fail-closed); it never silently falls back to debug signing.
> Never commit signing keys, `android/key.properties`, or `android/local.properties`.

`android/local.properties` at the repo root holds machine-specific SDK paths and is ignored; let `flutter pub get` / `flutter run` regenerate it for your machine.

---

## Tests

```bash
# Static analysis
flutter analyze

# Full test suite (121 files / 840 passing cases) — no network access
flutter test

# Mainnet live probes (needs network; really queries Sui mainnet)
flutter test tool/live_probe.dart
```

> Golden screenshot tests are skipped by default and only run with `flutter test --update-goldens`.

Coverage: wallet encryption & signing, SuiNS pricing, Cetus pool parsing & live trade feed, market snapshot, chart geometry (avatar outline checked point-by-point against the brand logo), UI layout (including 320 dp + 1.3× text scale without overflow), performance regressions.

Scripts under `tool/preview/` render preview screenshots (`flutter test tool/preview/xxx.dart --update-goldens`); `tool/preview/readme_shots_preview.dart` renders the README screenshots; `tool/gen_readme_images.py` composes the hero and sponsor images.

---

## Security Model

- **Non-custodial**: mnemonics / private keys exist only on your device (encrypted); nothing is uploaded to any server
- **Native signing**: keys are used in the native layer; Dart only receives the signature. The signer is destroyed on unlock change / wallet switch / lock
- **Fingerprint / pattern are decryption factors**: the locally encrypted key material requires a key derived from biometrics or the pattern — not a UI toggle
- **Cleartext traffic disabled**: Android blocks cleartext requests
- **Clipboard**: sensitive content (mnemonic, private key) is cleared automatically after copying
- **DApp signature requests verify their origin** to prevent iframe phishing
- **Root / jailbreak detection**: advisory only, never locks the app

> No wallet can defend against someone who fully controls your device. Download from official channels and back up your mnemonic safely.

See [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for the detailed signing and decryption flows.

---

## Unfinished Work & Known Limitations

The full implemented / partial / not-implemented list is in [Feature Status](#feature-status). Boundaries and reasons:

- **Launchpad ("打狗") is work in progress**: pages and data logic are still changing; do not rely on it
- **SuiNS payment**: the app only quotes on-chain prices, terms, and availability; registration / renewal payment opens the official SuiNS site
- **Multi-level subdomains** (e.g. `a.b.sui`) are not resolved; the UI says so explicitly
- **Multisig is device-local**: all required member wallets must be imported on this device; no cross-device proposals
- **Charts**: historical candles come from the bundled snapshot and never auto-update; live trades only merge into the tail; no MA / BOLL / MACD or drag-to-zoom
- **Live data is polled**: trades and latest price every 8 s, new-token list every 20 s — not WebSocket push
- **Holder count, market cap, social data**: no reliable Sui-wide census; not shown, never estimated
- **Liquidity stats** cover only Cetus SUI-quoted pools; Bluefin / Turbos / USDC-quoted pools are not included
- **Third-party endpoint dependency**: reference prices, icons and FX come from public endpoints; when unavailable the app falls back to native SUI pricing or shows "no quote" — never fake data
- **Move compiler**: bundled for arm64-v8a / armeabi-v7a / x86_64 only; other ABIs fall back to structural self-check
- **iOS**: project included, not fully verified; platform setup may be required
- **Distribution**: APKs are downloadable from GitHub Releases only; no in-app auto-update. The repo contains no signing keys — use your own keystore to build
- Nothing in this repository is investment advice or a promise of returns

---

## Sponsor

If Mizu is useful to you, consider sponsoring it on **Sui Mainnet (SUI)**:

![Sponsor Mizu](docs/images/sponsor.png)

Address (copyable):

<h3><code>0x243b9802c44cd41024dfa3082e72681e9736d7b4338de9890d78d1aabdbae1a3</code></h3>

```text
0x243b9802c44cd41024dfa3082e72681e9736d7b4338de9890d78d1aabdbae1a3
```

- Network: **Sui Mainnet**
- Asset: **SUI only**
- The QR code above encodes exactly this address (verified by the generator script)
- Double-check the address before sending (on-chain transfers are irreversible); do not send assets from other networks or other tokens

---

## License

Released under the [MIT License](LICENSE). Third-party components and trademarks belong to their respective owners — see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

---

## Contributing

Issues and Pull Requests are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) first:

1. Fork the repository and create a branch
2. Run `flutter analyze` and `flutter test` and make sure everything passes
3. Open a PR describing the purpose and how you verified it

Please do not disclose exploit details for security issues in public issues; contact the maintainer privately first.
