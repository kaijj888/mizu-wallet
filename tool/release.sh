#!/usr/bin/env bash
# Mizu · 一键出包（构建 → 校验 → 归档 → 生成清单）
#
# 解决的问题：以前每次出包，产物散落在 build/ 下、文件名带随机哈希，
# 用户找不到、也不知道哪个是最新。这个脚本把流程固定成一条命令。
#
# 用法（§七.1：默认只出 arm64 签名包，不再出模拟器与 32 位包）：
#   bash tool/release.sh                # 只出 arm64-v8a + 源码包 + 清单（默认）
#   bash tool/release.sh x86_64         # 需要模拟器包时显式指定
#   bash tool/release.sh arm64-v8a armeabi-v7a x86_64  # 显式出全部
#   bash tool/release.sh --skip-build   # 只重新归档已有产物
#
# 产物固定输出到：/workspace/release_v<ver>/
#   Mizu-<ver>-arm64-v8a.apk         ← 真机（麒麟/骁龙/天玑等主流，默认唯一）
#   Mizu-<ver>-src.zip               ← 完整源码
#   SHA256SUMS.txt                   ← 校验和
#   RELEASE.md                       ← 给用户看的说明（装哪个、怎么装）
#
# 注意：release 目录名里的版本号从 pubspec.yaml 读取，改版本后重跑即可。

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

export ANDROID_HOME="${ANDROID_HOME:-/opt/android-sdk}"
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-$ANDROID_HOME}"
export PATH="/opt/flutter_new/flutter/bin:$PATH"

SKIP_BUILD=0
TARGETS=()
for a in "$@"; do
  case "$a" in
    --skip-build) SKIP_BUILD=1 ;;
    arm64-v8a|armeabi-v7a|x86_64) TARGETS+=("$a") ;;
    *) echo "未知参数：$a" >&2; exit 2 ;;
  esac
done

if [ "${#TARGETS[@]}" -eq 0 ]; then
  # §七.1 默认只交付 arm64-v8a 真机包（约 26MB，已签名）。
  TARGETS=(arm64-v8a)
fi

# ---- 版本号 ----
VER="$(grep -m1 '^version:' pubspec.yaml | sed 's/.*version: *//' | cut -d'+' -f1)"
OUT="/workspace/release_v${VER}"
mkdir -p "$OUT"

echo "==> 版本 $VER ，输出目录 $OUT"

# --skip-build 保护：先确认源 apk 齐备，再动归档目录。
# 2026-11-06 踩过坑：先删了 $OUT 里的 apk、再发现 build/ 已被清空，
# 结果交付物被删空、脚本只报「缺少产物」。现在改为 fail-closed，先查后删。
if [ "$SKIP_BUILD" -eq 1 ]; then
  for target in "${TARGETS[@]}"; do
    if [ ! -f "$ROOT/build/app/outputs/flutter-apk/app-${target}-release.apk" ]; then
      echo "!! --skip-build 找不到构建产物：build/app/outputs/flutter-apk/app-${target}-release.apk" >&2
      echo "   现有归档未改动。请去掉 --skip-build 重新构建。" >&2
      exit 1
    fi
  done
fi

# §七.1 归档前清掉输出目录里其它架构的旧 apk，保证发布目录只留本次目标架构。
# 否则上次打包的 armeabi-v7a / x86_64 会残留，还会被算进 SHA256SUMS。
for old in "$OUT"/Mizu-*.apk; do
  [ -f "$old" ] || continue
  rm -f "$old"
done

# ---- 构建 ----
if [ "$SKIP_BUILD" -eq 0 ]; then
  bash tool/build_apk_by_abi.sh "${TARGETS[@]}"
else
  echo "==> 跳过构建，复用已有产物"
fi

# ---- 校验 + 归档 ----
FLUTTER_APK="$ROOT/build/app/outputs/flutter-apk"
FAILED=0

for target in "${TARGETS[@]}"; do
  src="$FLUTTER_APK/app-${target}-release.apk"
  if [ ! -f "$src" ]; then
    echo "!! 缺少产物：$src" >&2
    FAILED=1
    continue
  fi

  # ⚠️ 不用 `printf ... | grep -q`：本脚本 `set -o pipefail`，
  # grep -q 一命中就关闭管道，printf 写剩余几百行时收到 SIGPIPE →
  # 管道退出码 141 → `if !` 误判为「缺少 libmovec.so」（历史上误报过两次）。
  # 改成先把清单里所有 lib/ 路径存进数组，再用纯 shell 循环比对，零管道。
  listing="$(unzip -Z1 "$src" 2>/dev/null || true)"
  lib_paths=()
  while IFS= read -r line; do
    case "$line" in lib/*) lib_paths+=("$line") ;; esac
  done <<< "$listing"

  # 每个架构都必须自带 Move 编译器（否则装上后无法在手机上编译合约）
  has_movec=0
  for path in "${lib_paths[@]}"; do
    [ "$path" = "lib/${target}/libmovec.so" ] && has_movec=1 && break
  done
  if [ "$has_movec" -eq 0 ]; then
    echo "!! $target 缺少 libmovec.so" >&2
    FAILED=1
    continue
  fi

  # 不得混入其它架构
  for other in arm64-v8a armeabi-v7a x86_64; do
    if [ "$other" != "$target" ]; then
      for path in "${lib_paths[@]}"; do
        case "$path" in
          "lib/${other}/"*)
            echo "!! $target 混入了 $other 的库" >&2
            FAILED=1
            break
            ;;
        esac
      done
    fi
  done

  dest="$OUT/Mizu-${VER}-${target}.apk"
  cp -f "$src" "$dest"
  echo "==> $target -> $(basename "$dest")  ($(du -h "$dest" | cut -f1))"
done

if [ "$FAILED" -ne 0 ]; then
  echo "!! 校验未通过，中止归档" >&2
  exit 1
fi

# ---- 源码包 ----
SRC_ZIP="$OUT/Mizu-${VER}-src.zip"
rm -f "$SRC_ZIP"
zip -qr "$SRC_ZIP" \
  lib android/app/src/main/kotlin android/app/src/main/jniLibs \
  android/app/build.gradle.kts android/build.gradle.kts \
  android/gradle.properties android/settings.gradle.kts \
  assets tool test pubspec.yaml pubspec.lock \
  README.md "Mizu_任务模板.md" \
  -x "*.git*" "*/build/*" ".dart_tool/*" "*.apk" \
     "*.jks" "*.keystore" "*/key.properties" "key.properties"
echo "==> 源码包 -> $(basename "$SRC_ZIP")"

# ---- 校验和（只列本次实际交付的文件，不扫全目录防旧文件混入）----
cd "$OUT"
rm -f SHA256SUMS.txt
CHECKSUM_FILES=()
for target in "${TARGETS[@]}"; do
  CHECKSUM_FILES+=("Mizu-${VER}-${target}.apk")
done
CHECKSUM_FILES+=("Mizu-${VER}-src.zip")
sha256sum "${CHECKSUM_FILES[@]}" > SHA256SUMS.txt
echo "==> SHA256SUMS.txt 已生成"

# ---- 说明文件 ----
# 按本次实际交付的架构动态生成表格（§七.1 默认只有 arm64-v8a）。
ABI_DESC_arm64='**真机主流机型**（麒麟 9000/990、骁龙 8 Gen、天玑 9000 等 64 位）'
ABI_DESC_armeabi='32 位老设备'
ABI_DESC_x86='Android 模拟器 / x86 平板'

TABLE_ROWS=""
for target in "${TARGETS[@]}"; do
  case "$target" in
    arm64-v8a) desc="$ABI_DESC_arm64" ;;
    armeabi-v7a) desc="$ABI_DESC_armeabi" ;;
    x86_64) desc="$ABI_DESC_x86" ;;
    *) desc="$target" ;;
  esac
  size="$(du -h "$OUT/Mizu-${VER}-${target}.apk" 2>/dev/null | cut -f1)"
  TABLE_ROWS="${TABLE_ROWS}| \`Mizu-${VER}-${target}.apk\` | ${desc} | ${size} | ✅ |"
  TABLE_ROWS="${TABLE_ROWS}
"
done
SRC_SIZE="$(du -h "$OUT/Mizu-${VER}-src.zip" 2>/dev/null | cut -f1)"
TABLE_ROWS="${TABLE_ROWS}| \`Mizu-${VER}-src.zip\` | 完整源码（lib / test / tool / assets / android 配置 + README.md + 任务模板.md；不含构建缓存与签名密钥） | ${SRC_SIZE} | — |"

cat > "$OUT/RELEASE.md" <<EOF
# Mizu v${VER} 发布说明

> 本轮构建架构：${TARGETS[*]}
> 默认只出 arm64-v8a 真机签名包；不再出模拟器（x86_64）与 32 位
> （armeabi-v7a）包。需要其它架构时用 \`bash tool/release.sh <abi>\` 显式指定。

| 文件 | 装什么设备 | 大小 | 内置编译器 |
|---|---|---|---|
${TABLE_ROWS}

## 安装

1. 确认设备架构：设置 → 关于手机 → 型号/架构，或用 \`adb shell getprop ro.product.cpu.abi\`
   - \`arm64-v8a\` → 装 arm64 版（绝大多数手机，本轮默认唯一产物）
2. 允许「安装未知来源应用」，然后直接点 APK 安装
3. 本包为 release 构建，使用**独立的 Mizu 自签名证书**（CN=Mizu Wallet，2048 位 RSA，
   有效至 2054-03-24），**不再是 Android debug key**。可用
   \`apksigner verify --print-certs <apk>\` 核对证书 DN/指纹。
   签名私钥（\`mizu-release.jks\` / \`key.properties\`）**未随源码包分发**；
   换机重建需在本机自备 keystore，缺密钥时构建 fail-closed 不偷用 debug key。

## 校验

\`\`\`bash
cd $OUT
sha256sum -c SHA256SUMS.txt
\`\`\`

## 架构拆包原因

每份 \`libmovec.so\`（内置 Move 编译器）25~29MB，全塞进一个 APK 会撑到 100MB+，
所以按 ABI 分包。**装之前务必确认架构**，装错架构装不上。

生成时间：$(date '+%Y-%m-%d %H:%M:%S %Z')
EOF
echo "==> RELEASE.md 已生成"

echo
echo "全部完成，产物在：$OUT"
ls -la "$OUT"
