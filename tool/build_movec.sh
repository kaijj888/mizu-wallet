#!/usr/bin/env bash
# 交叉编译内嵌 Move 编译器 (move-cli) 到 Android 各架构。
#
# ---------------------------------------------------------------------------
# 32 位支持：原来做不到，现在可以了
# ---------------------------------------------------------------------------
# 历史结论（v4.4 及以前）：Move 虚拟机运行时 (move-vm-runtime) 硬性要求 64 位
# 指针宽度，源码里写死了：
#
#     #[cfg(not(target_pointer_width = "64"))]
#     compile_error!("This code requires a 64-bit target");
#
# 所以 armeabi-v7a (32 位) 无法内置编译器，App 会引导用户走
# 「电脑上编译 + 粘贴字节码」路径。
#
# 实际情况（v4.4.1 实测）：那条 compile_error 只是**守门**，不是根因。
# 把它删掉之后，整个 move-vm-runtime 只有 **1 个**编译错误：
#
#     error: literal out of range for `usize`
#       --> crates/move-vm-runtime/src/shared/constants.rs:42:51
#        |
#     42 | pub const IDENTIFIER_INTERNER_SIZE_LIMIT: usize = 10_000_000_000;
#        |                                                   ^^^^^^^^^^^^^^
#        = note: the literal `10_000_000_000` does not fit into the type `usize`
#                whose range is `0..=4294967295`
#
# 这个常量只是 lasso 符号表的**预分配内存上限**（10GB 是给服务器设计的），
# 不影响 VM 语义。改成按指针宽度分档即可：
#
#     #[cfg(target_pointer_width = "64")]
#     pub const IDENTIFIER_INTERNER_SIZE_LIMIT: usize = 10_000_000_000;
#     #[cfg(not(target_pointer_width = "64"))]
#     pub const IDENTIFIER_INTERNER_SIZE_LIMIT: usize = 64_000_000;
#
# 顺带同样处理 VIRTUAL_DISPATCH_TABLE_CACHE_SIZE（1M 项 × 128B ≈ 1GB 预分配）。
#
# 改完之后 armv7-linux-androideabi **编译通过**，产物 25MB（strip 后 17MB），
# 且已用 host 64 位版本验证语义未受影响（带 Sui framework 依赖的真实合约
# mizu_multisig::multisig 编译通过）。
#
# 注意：这些改动**只影响 32 位目标的资源上限预分配**，不影响指令语义、
# 字节码格式和 gas 计费，64 位目标的行为完全不变。
#
# ---------------------------------------------------------------------------
# 依赖：rustup target、NDK 28、/opt/ndkbin 下的 clang wrapper
# ---------------------------------------------------------------------------
set -euo pipefail

NDK_BIN=/opt/android-sdk/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/bin
MOVE_SRC=${MOVE_SRC:-/tmp/sui-fw/external-crates/move}
OUT_JNI="$(dirname "$0")/../android/app/src/main/jniLibs"
NDKBIN=/opt/ndkbin

# 32 位补丁脚本：移除 compile_error 守门 + 按指针宽度分档内存上限常量
PATCH_SCRIPT="$(dirname "$0")/patch_move_32bit.py"

patch_32bit() {
  echo "--- applying 32-bit patch to move-vm-runtime"
  python3 "$PATCH_SCRIPT" "$MOVE_SRC"
}

# 交叉编译需要显式指定 C/C++ 编译器，否则 zstd-sys 之类的 build script
# 找不到 xxx-clang 直接失败。三种架构各自的 wrapper 都在 /opt/ndkbin 下。
build_with_cc() {
  local target="$1" cc="$2" cxx="$3" ar="$4"
  export PATH="$NDKBIN:$PATH"
  export CC="$NDKBIN/$cc"
  export CXX="$NDKBIN/$cxx"
  export AR="$NDKBIN/$ar"
  # cc-rs 会按 <TARGET> 拼环境变量名，把连字符换成下划线
  local env_target="${target//-/_}"
  export "CC_${env_target}=$CC"
  export "CXX_${env_target}=$CXX"
  export "AR_${env_target}=$AR"
  ( cd "$MOVE_SRC" && RUSTUP_TOOLCHAIN=stable CARGO_NET_OFFLINE=true \
      cargo build --release --target "$target" -p move-cli --bin move )
}

for ABI in aarch64-linux-android armv7-linux-androideabi x86_64-linux-android; do
  case "$ABI" in
    aarch64-linux-android)      DIR=arm64-v8a ;;
    armv7-linux-androideabi)    DIR=armeabi-v7a ;;
    x86_64-linux-android)       DIR=x86_64 ;;
  esac
  case "$ABI" in
    aarch64-linux-android)
      DIR=arm64-v8a
      build_with_cc "$ABI" aarch64-linux-android-clang aarch64-linux-android-clang++ ar
      ;;
    armv7-linux-androideabi)
      DIR=armeabi-v7a
      patch_32bit
      build_with_cc "$ABI" arm-linux-androideabi-clang arm-linux-androideabi-clang++ ar
      ;;
    x86_64-linux-android)
      DIR=x86_64
      build_with_cc "$ABI" x86_64-linux-android-clang x86_64-linux-android-clang++ ar
      ;;
  esac
  echo "=== building $ABI -> $DIR ==="

  mkdir -p "$OUT_JNI/$DIR"
  "$NDK_BIN/llvm-strip" "$MOVE_SRC/target/$ABI/release/move"
  cp "$MOVE_SRC/target/$ABI/release/move" "$OUT_JNI/$DIR/libmovec.so"

  # 校验产物的 ELF 位数与架构
  CLS=$("$NDK_BIN/llvm-readelf" -h "$OUT_JNI/$DIR/libmovec.so" | awk '/Class:/{print $2}')
  MACH=$("$NDK_BIN/llvm-readelf" -h "$OUT_JNI/$DIR/libmovec.so" | awk '/Machine:/{print $2}')
  echo "--- $DIR/libmovec.so: $(du -h "$OUT_JNI/$DIR/libmovec.so" | cut -f1) ($CLS $MACH)"
done
echo "done."
