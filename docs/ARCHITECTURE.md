# Architecture

Mizu is a Flutter (Dart) app with a thin native Android signing layer. All chain access, pricing and transaction construction live in pure Dart under `lib/core/`; screens only render state and call into `WalletController` or the core services.

> This document describes the code as of **4.9.22**. The Launchpad ("打狗") module is work in progress — see [Feature Status](../README.md#feature-status).

## 1. Layers

```mermaid
flowchart TD
  subgraph UI["UI layer (lib/screens, lib/widgets, lib/theme, lib/l10n)"]
    Screens[20+ screens]
    Widgets[Shared widgets & charts]
  end

  subgraph STATE["State (lib/state)"]
    WC[WalletController<br/>wallets · active address · network · lock state]
  end

  subgraph CORE["Core logic (lib/core) — pure Dart, no widgets"]
    Signer[signer.dart<br/>native / in-memory fallback]
    Vault[secure_wallet.dart<br/>biometric_vault.dart · pattern_lock.dart]
    Tx[tx_intent · tx_kinds · gas_estimate · priority_fee]
    Swap[cetus_pools · cetus_swap · swap_quotes · slippage]
    NS[suins · suins_domain · suins_pricing]
    Mkt[price_history · price_service · token_meta_service · profile_cache]
    LP[launchpad_* (WIP)]
    Tools[move_compiler · move_lint · contracts · multisig · note_module]
  end

  subgraph DATA["Chain & data (lib/core/onchain, lib/core/sui_api.dart)"]
    API[SuiApi<br/>GraphQL · gRPC · node pool]
    DEX[DexMarketRepository<br/>bundled markets.json snapshot]
    Live[LiveSwapHub<br/>Cetus SwapEvent polling]
    Meta[coinMetadata / token icons]
  end

  subgraph NATIVE["Android native"]
    Main[MainActivity.kt<br/>MethodChannel]
    KeySigner[SuiKeySigner.java<br/>Ed25519, zeroable seed]
    Store[Android Keystore / secure storage]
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

- `lib/core/` is deliberately widget-free so it can be unit-tested with plain Dart + mocked HTTP clients.
- `lib/state/wallet_controller.dart` is the single source of truth for wallet list, active address, network and lock state.
- `lib/l10n/` holds three string tables (`app_localizations.dart`, `strings_extra.dart`, `strings_launchpad.dart`). **Every new UI string must be added to all locales (`zh` + `en`) in the right table** — a missing key renders as the raw key.

## 2. Wallet lifecycle & signing

1. **Creation / import** — a BIP39 mnemonic is converted with SLIP-0010 (ed25519) into the Sui account; the mnemonic is encrypted at rest by `secure_wallet.dart`. Fingerprint / pattern are **key material** for unlocking the encrypted vault (`biometric_vault.dart`, `pattern_lock.dart`), not just a UI check.
2. **Session** — `WalletController` keeps the active wallet and a signer. Switching wallets or locking calls `SuiKeySigner` teardown: the native seed is zeroed and the Dart-side signer is replaced by the locked state; open screens are closed.
3. **Signing** — transactions are described as intents (`tx_intent.dart` / `tx_kinds.dart`), gas and priority fees are estimated (`gas_estimate.dart`, `priority_fee.dart`), then the digest is signed by the native signer through `MainActivity.kt`'s platform channel. The Dart heap never holds the private key. If the platform channel is unavailable (e.g. tests), a zeroable in-memory Ed25519 signer is used as a fallback.
4. **Submission** — `SuiApi` executes the signed transaction and returns the digest; failures surface the node's reason instead of a generic error.

```mermaid
sequenceDiagram
  participant UI as Screen
  participant WC as WalletController
  participant Core as tx_intent / gas_estimate
  participant S as signer.dart
  participant N as MainActivity.kt + SuiKeySigner.java
  participant API as SuiApi (GraphQL/gRPC)

  UI->>Core: build intent (kind, coin, amount, gas)
  Core->>WC: needs signature
  WC->>S: sign(bytes)
  alt native channel available
    S->>N: MethodChannel sign
    N-->>S: signature bytes
  else fallback
    S->>S: in-memory zeroable signer
  end
  S-->>WC: signature
  WC->>API: executeTransaction(signed)
  API-->>UI: digest / error reason
```

## 3. Chain access (`lib/core/sui_api.dart`)

- One client abstraction for Sui GraphQL and gRPC/fullnode calls, with a node pool and user-configurable node per network (`mainnet`, `testnet`, `devnet`).
- Network switching is persisted and validated in `WalletController`.
- Tests inject HTTP responses with `SuiApi.instance.clientForTest = MockClient(...)` (see `test/sui_fixtures.dart`); production code never depends on test fixtures.
- The block explorer screens (`explorer_screen.dart`, `detail_screen.dart`, `address_screen.dart`, `checkpoint_screen.dart`) read directly from `SuiApi`; the explorer is native UI over chain queries, not a web view.

## 4. Markets, caches & the live trade feed

| Concern | File(s) | Behaviour |
|---|---|---|
| Bundled DEX snapshot | `onchain/market_snapshot.dart`, `onchain/market_snapshot` loader, `assets/onchain/markets.json` | Historical candles, pool metrics and the initial token list. Captured at build time — not live. |
| Market repository | `onchain/dex_market_repository.dart` | Exposes snapshot coins to the Launchpad and market widgets; test fixture data lives in `launchpad_demo_data.dart`. |
| Live trades | `onchain/live_swap_feed.dart` (`LiveSwapHub`) | Registers Cetus pools, polls Cetus `SwapEvent` every **8 s**, exposes per-pool streams. `fetchRecent(poolId)` uses GraphQL `transactions(last: 50, filter: {affectedObject: pool})` to backfill recent trades when a detail page opens. |
| Token prices | `price_service.dart` | Public Binance / Gate.io / CoinGecko endpoints for USD reference prices + 24h change; falls back to on-chain SUI-denominated prices. |
| Token metadata | `token_meta_service.dart` | On-chain `coinMetadata`, TrustWallet assets, jsDelivr icon mirror. |
| Profile cache | `profile_cache.dart` (`ProfileCache`) | SharedPreferences cache for token profile / inspection data, 6 h TTL, max 80 entries, optional stale read for instant reopen. |
| Fiat FX | `currency.dart` | `open.er-api.com` and jsDelivr `currency-api`, first reachable wins. |

The detail page (`screens/asset_detail_screen.dart`) restores cached profile data first, shows a skeleton/progress card while refreshing, and merges live trades into the tail of the bundled candles. The chart widget (`widgets/price_chart.dart`) is a lightweight custom painter with downsampling and drag readout.

## 5. Swap & Cetus pools

- `cetus_pools.dart` queries Cetus pool objects by coin type (`allFor(coinType)`). Two different orderings exist on purpose:
  - **display list** sorted by `reserveSui` (what a human expects to see top-down);
  - **order routing** picks by active `liquidity`, skipping drained pools (`isEmpty`).
- `cetus_swap.dart` / `swap_quotes.dart` build the swap PTB, apply slippage from `swap_settings.dart` / `slippage.dart`, and surface price impact.
- Only Cetus SUI-quoted pools are integrated today. Adding another DEX means implementing the same quote/build interface and extending the pool registry — see [Feature Status](../README.md#feature-status).

## 6. SuiNS

- `suins.dart` / `suins_domain.dart` resolve names to addresses through SuiNS GraphQL (`nameRecord`, `address(name:)`); when the target address record is empty the NFT owner is used.
- `suins_pricing.dart` reads the on-chain `PricingConfig` object (cached 10 minutes) and returns a quote (`available`, `reclaimable`, `taken`, `unsupported`, `invalid`) with yearly price by name length.
- Registration and renewal screens (`domain_register_screen.dart`, `domains_screen.dart`) show the live quote and open the official SuiNS page for payment. In-app payment is **not** implemented.
- Multi-level names (`a.b.sui`) are explicitly reported as unsupported.

## 7. Multisig, notes & the Move workshop

- **Multisig** (`multisig.dart`): accounts are composed from Ed25519 public keys of member wallets imported on this device, with per-member weights and a threshold (k-of-n). Sending collects partial signatures locally and submits once the threshold is met. It is not an on-chain proposal system; see Feature Status.
- **On-chain notes** (`note_module.dart`): publishes and calls the `mizu::note` Move module so a message is recorded as a transaction event. The module is published automatically on first use.
- **Move workshop**:
  - `move_compiler.dart` loads the bundled `libmovec.so` from the app's native library directory, verifies the ABI, and compiles Move source using the framework sources in `assets/move/`.
  - Availability is reported as an enum (`MoveCompilerAvailability`: ready / unsupported / archUnsupported / failed); on unsupported ABIs the UI falls back to a structural self-check (`move_lint.dart`).
  - `screens/contract_screen.dart`, `contract_editor.dart`, `contract_detail.dart` cover template → compile → publish → call, with gas budgets estimated from real publish transactions.
  - The compiler binaries are built with `tool/build_movec.sh` (upstream: MystenLabs/sui `move-cli`, Apache-2.0; a 32-bit patch lives in `tool/patch_move_32bit.py`).

## 8. DApp browser

- `dapps.dart` holds the built-in DApp directory and generates the injected JS provider script.
- `screens/dapp_screen.dart` hosts a WebView, registers a `MizuBridge` JavaScript channel, and injects:
  - a Wallet Standard wallet (`wallet-standard:register-wallet`, `standard:connect`, `standard:disconnect`, `sui:signAndExecuteTransaction`, `sui:signTransaction`, `sui:signPersonalMessage`);
  - legacy globals `window.mizuWallet` and `window.suiWallet`.
- Requests are validated for origin before prompting, to prevent iframe phishing. WalletConnect and external browsers are not supported.

## 9. Tests & verification tooling

- **121 test files / 840 passing cases** under `test/`, run offline with `flutter test`. HTTP is mocked through `clientForTest` hooks.
- Key guards: wallet encryption & signing, SuiNS pricing, Cetus pool parsing/ordering, `LiveSwapHub` polling & backfill, market snapshot, chart geometry (avatar outline sampled from the brand logo, `test/avatar_outline_test.dart`), 320 dp + 1.3× layout overflow checks, performance regressions.
- Golden screenshot scripts live in `tool/preview/` (skipped unless `--update-goldens`); `readme_shots_preview.dart` renders README screenshots in the real dark theme with real fonts.
- Live mainnet probes: `tool/live_probe.dart`, `tool/probe/`. These hit real Sui endpoints and are meant to be run manually.
- `tool/gen_readme_images.py` composes the README hero/showcase/sponsor images and verifies the sponsor QR code decodes to the README address.

## 10. Common extension points

| Task | Where to start |
|---|---|
| Add a token quote source | `lib/core/price_service.dart` + a test with `MockClient` |
| Add a new chain query | `lib/core/sui_api.dart` (+ fixture in `test/sui_fixtures.dart`) |
| Add a screen | `lib/screens/` and route it from `home_shell.dart` / the owning screen |
| Add UI text | the right table in `lib/l10n/` — both `zh` and `en` |
| Change theme tokens | `lib/theme/` |
| Change the Launchpad data source | `lib/core/onchain/dex_market_repository.dart`, `lib/core/launchpad_*.dart` |
| Release APKs | `tool/build_apk_by_abi.sh` / `tool/release.sh`, then attach to a GitHub Release |

## 11. Current known gaps

See [Unfinished Work & Known Limitations](../README.md#unfinished-work--known-limitations) in the README for the authoritative list (Launchpad WIP, SuiNS in-app payment, cross-device multisig, pro chart indicators, DEX coverage, polling instead of WebSocket, iOS verification, etc.).
