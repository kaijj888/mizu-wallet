#!/usr/bin/env bash
# Mizu · 按 ABI 构建 release APK
#
# 背景（踩坑记录）：
#   Mizu 内置了 Move 编译器 libmovec.so，arm64-v8a / x86_64 各一份，每份 25~29MB。
#   如果不分包，一个 APK 塞两份就是 60MB+ 编译器，再加引擎库和第三方插件库，
#   包体会到 100MB 以上。移动端下载/安装体验很差。
#
#   架构过滤的坑：
#   1. ndk.abiFilters 只管 NDK 自编译产物，**管不到预编译的 jniLibs**。
#      而 jni / jni_flutter / shared_preferences_android / path_provider_android
#      这些插件都会带全架构的 .so，必须在**打包期**过滤。
#   2. Gradle 不允许 ndk.abiFilters 与 splits.abi 同时存在（直接报错
#      "Conflicting configuration ... in ndk abiFilters cannot be present
#       when splits abi filters are set"）。
#   3. Flutter 插件自身在**非** --split-per-abi 模式下会强行把 abiFilters
#      覆盖成全架构（FlutterPlugin.kt: configureAbiWithoutSplits），
#      所以手写 abiFilters 一定被覆盖 —— 这是之前反复构建出三架构巨型包的原因。
#
#   正解：只走 `flutter build apk --release --split-per-abi`，
#   由 Flutter 设置 splits.abi（isEnable/reset/isUniversalApk=false），
#   由 Gradle 在打包期按 ABI 过滤**所有** native 库（含第三方插件的）。
#   构建脚本里**不要**再写 abiFilters，也**不要**写手写 splits。
#
# 用法（§七.1：默认只出 arm64 真机包，不再出模拟器与 32 位包）：
#   bash tool/build_apk_by_abi.sh              # 只构建 arm64-v8a（默认）
#   bash tool/build_apk_by_abi.sh arm64-v8a    # 显式只构建 arm64
#   bash tool/build_apk_by_abi.sh x86_64       # 需要模拟器包时显式指定
#   bash tool/build_apk_by_abi.sh arm64-v8a armeabi-v7a x86_64  # 显式出全部
#
# 产物：build/app/outputs/flutter-apk/app-<abi>-release.apk
#
# 注意：flutter build apk --split-per-abi 会一次产出全部架构的 apk，
# 无法只让 Gradle 产出单个架构（不能带 --target-platform / 手写 abiFilters，
# 理由见文件头）。所以在构建完成后删除非目标架构的 apk，保证交付目录里
# 只留下 arm64（或显式指定的架构）。

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

export ANDROID_HOME="${ANDROID_HOME:-/opt/android-sdk}"
export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-$ANDROID_HOME}"
export PATH="/opt/flutter_new/flutter/bin:$PATH"

JLIBS="android/app/src/main/jniLibs"
ALL_ABIS=(arm64-v8a armeabi-v7a x86_64)

if [ "$#" -gt 0 ]; then
  TARGETS=("$@")
else
  # §七.1 默认只交付 arm64-v8a（真机主流），不再出 armeabi-v7a / x86_64。
  TARGETS=(arm64-v8a)
fi

echo "==> 清理旧产物"
rm -f build/app/outputs/flutter-apk/*.apk
rm -rf build/app/intermediates/merged_native_libs \
       build/app/intermediates/stripped_native_libs \
       build/app/generated/jniLibs

echo "==> 确认 jniLibs 齐备"
for abi in "${ALL_ABIS[@]}"; do
  if [ ! -f "$JLIBS/$abi/libmovec.so" ]; then
    echo "!! 缺少 $JLIBS/$abi/libmovec.so —— 重新编译见 tool/build_movec.sh" >&2
    exit 1
  fi
done

echo "==> 构建（--split-per-abi，由 Gradle 在打包期按 ABI 过滤所有 native 库）"
# 注意：不能带 --target-platform，它会覆盖引擎库的 ABI 分配；
#       也不能带 abiFilters/splits 手写配置，理由见文件头注释。
flutter build apk --release --split-per-abi

# §七.1 --split-per-abi 会产出全部架构，这里删掉非目标架构的 apk，
# 使产物目录只留下本次要交付的架构（默认 arm64-v8a）。
APK_DIR="build/app/outputs/flutter-apk"
for apk in "$APK_DIR"/app-*-release.apk; do
  [ -f "$apk" ] || continue
  name="$(basename "$apk")"
  abi="${name#app-}"
  abi="${abi%-release.apk}"
  keep=0
  for target in "${TARGETS[@]}"; do
    [ "$abi" = "$target" ] && keep=1 && break
  done
  if [ "$keep" -eq 0 ]; then
    echo "==> 移除非目标架构产物：$name"
    rm -f "$apk"
  fi
done

for target in "${TARGETS[@]}"; do
  out="build/app/outputs/flutter-apk/app-${target}-release.apk"
  if [ ! -f "$out" ]; then
    echo "!! $target 构建失败，产物缺失：$out" >&2
    exit 1
  fi

  # 把包内文件列表**先落到变量**，再判断。
  #
  # 不能写成 `printf ... | grep -qx ...`：
  # 本脚本开了 `set -o pipefail`，grep -q 一匹配就关管道，
  # printf 写剩余几百行时收到 SIGPIPE（exit 141）→
  # 整条管道返回非零 → 校验器**误报**「产物里没有 libmovec.so」。
  # 之前注释写对了但实现还是管道，导致完整构建必定报错一次。
  # 现在改成纯 shell 数组比对，零管道。
  listing="$(unzip -Z1 "$out" 2>/dev/null || true)"
  lib_paths=()
  while IFS= read -r line; do
    case "$line" in lib/*) lib_paths+=("$line") ;; esac
  done <<< "$listing"

  # 校验 1：目标架构的编译器必须在（三种架构现在都带）
  # （v4.4.2 起 32 位也支持了 —— Move VM 的 64 位限制已通过
  #   tool/patch_move_32bit.py 解除，armeabi-v7a 现在带 17MB 的编译器）
  has_movec=0
  for path in "${lib_paths[@]}"; do
    [ "$path" = "lib/${target}/libmovec.so" ] && has_movec=1 && break
  done
  if [ "$has_movec" -eq 0 ]; then
    echo "!! $target 产物缺少 lib/${target}/libmovec.so —— 该架构装上后无法在手机上编译 Move" >&2
    exit 1
  fi

  # 校验 2：不能混入其它架构
  for other in "${ALL_ABIS[@]}"; do
    [ "$other" = "$target" ] && continue
    for path in "${lib_paths[@]}"; do
      case "$path" in
        "lib/${other}/"*)
          echo "!! $target 产物混入了 $other 的库" >&2
          exit 1
          ;;
      esac
    done
  done

  echo "==> $target 完成: $out ($(du -h "$out" | cut -f1))"
done

echo
echo "全部完成，产物在 build/app/outputs/flutter-apk/"
ls -la build/app/outputs/flutter-apk/*.apk
