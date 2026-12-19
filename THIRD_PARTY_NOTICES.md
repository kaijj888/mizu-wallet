# 第三方组件与许可说明

Mizu 本体以 [MIT License](LICENSE) 开源。下面列出随项目分发或依赖的主要第三方组件及其许可；具体条款以各项目仓库 / `pubspec.lock` 中对应包的 `LICENSE` 为准。

## 运行时与框架

| 组件 | 许可 | 说明 |
|---|---|---|
| [Flutter](https://github.com/flutter/flutter) / Dart | BSD-3-Clause | 跨平台 UI 框架与运行时 |
| [sui_dart](https://pub.dev/packages/sui_dart) | MIT（© Mofa Labs） | Sui GraphQL / gRPC 与密码学 |
| [bip39_plus](https://pub.dev/packages/bip39_plus) | BSD-3-Clause | BIP39 助记词 |
| [pointycastle](https://pub.dev/packages/pointycastle) | Bouncy Castle License | 密码学原语 |
| 其他 pub 依赖 | 各包自身许可 | 见 `pubspec.lock` 与对应 pub.dev 页面 |

## 内置 Move 编译器

- `android/app/src/main/jniLibs/*/libmovec.so` 由 [MystenLabs/sui](https://github.com/MystenLabs/sui) 的 Move 工具链（`move-cli`）交叉编译而来
- 上游许可以 Sui 仓库为准（Apache-2.0）
- 由 `tool/build_movec.sh` 构建；为 32 位架构做的补丁见 `tool/patch_move_32bit.py`

## 数据与素材

- 代币图标来自链上 `coinMetadata`、TrustWallet assets 与公开图标集；品牌与代币标识归各自所有者
- `assets/onchain/markets.json` 为公开链上数据生成的应用内快照
- 应用内的自有品牌素材（`assets/app_icon*.png`、`assets/brand/`）随本仓库以 MIT 许可提供

如果你认为某项内容侵犯了你的权利，请提交 Issue 或联系维护者处理。
