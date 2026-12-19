#!/usr/bin/env bash
# Mizu · 模板源码真编译验证
#
# 为什么必须有这个：
#   模板源码是直接发给用户去编译的产物。写错一个 `&mut`、漏一个 import、
#   模块地址对不上，用户点「编译」就是一片红 —— 那是废品。
#   而且这类错误**编译 Dart 根本发现不了**，只有真编译器能发现。
#
# 踩过的坑（都已被本脚本拦住）：
#   1. EC03001 address with no value
#      模板写死 `module mizu_board::xxx`，但 cliSteps 让用户执行
#      `sui move new mizu_guestbook` —— 工程里声明的地址是 mizu_guestbook，
#      两边对不上。现在模块地址由 template.id 推导，保证一致。
#   2. vec_map::insert 的 key 要**值**（&buyer 会报 EC04007）。
#   3. vec_map::get_mut 要 &mut（漏了 mut 报 EC04006）。
#   4. coin::split 要 &mut Coin，且 coin 变量本身要声明 mut。
#   5. sui::random 新接口是 new_generator + generate_u64_in_range，
#      没有 next_u64 方法。
#   6. balance::split(&mut x, balance::value(&x)) 借用冲突，
#      要先把值取到局部变量。
#   7. Move 的元组不能 entry.$1 取，要 let (a, b) = ... 解构。
#
# 用法：
#   bash tool/verify_templates.sh
#
# 前置：先跑 flutter test test/template_export_test.dart 把源码导出到 /tmp/tmpl_test

set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

export PATH="/opt/flutter_new/flutter/bin:$PATH"
export ANDROID_HOME="${ANDROID_HOME:-/opt/android-sdk}"

MOVE_BIN="${MOVE_BIN:-/tmp/sui-fw/external-crates/move/target/release/move}"
SRC_DIR=/tmp/tmpl_test
BUILD_DIR=/tmp/tmpl_build
FW="$ROOT/assets/move"

if [ ! -x "$MOVE_BIN" ]; then
  echo "!! 找不到 move 编译器：$MOVE_BIN" >&2
  echo "   （可用 MOVE_BIN=/path/to/move 指定）" >&2
  exit 2
fi

echo "==> 导出模板源码"
rm -rf "$SRC_DIR"
flutter test test/template_export_test.dart > /tmp/template_export.log 2>&1
if [ ! -d "$SRC_DIR" ]; then
  echo "!! 导出失败，见 /tmp/template_export.log" >&2
  tail -20 /tmp/template_export.log >&2
  exit 1
fi

echo "==> 逐个真编译"
rm -rf "$BUILD_DIR"; mkdir -p "$BUILD_DIR"

PASS=0; FAIL=0; FAILED=""
for f in "$SRC_DIR"/*.move; do
  id="$(basename "$f" .move)"
  d="$BUILD_DIR/$id"
  mkdir -p "$d/sources"
  cp "$f" "$d/sources/"
  cp -r "$FW/move-stdlib" "$d/" 2>/dev/null
  cp -r "$FW/sui-framework" "$d/" 2>/dev/null
  # 包名必须与模板源码里的模块地址一致（mizu_<id>）。
  cat > "$d/Move.toml" <<TOML
[package]
name = "mizu_$id"
edition = "2024.beta"

[addresses]
mizu_$id = "0x0"

[dependencies]
Sui = { local = "./sui-framework" }

[dev-dependencies]
MoveStdlib = { local = "./move-stdlib" }
TOML
  if out=$(cd "$d" && "$MOVE_BIN" build 2>&1); then
    echo "  PASS  $id"
    PASS=$((PASS + 1))
  else
    echo "  FAIL  $id"
    echo "$out" | grep -E "error\[|error:" | head -5 | sed 's/^/        /'
    FAIL=$((FAIL + 1)); FAILED="$FAILED $id"
  fi
done

echo "-------------------------------"
echo "PASS=$PASS  FAIL=$FAIL"
if [ "$FAIL" -ne 0 ]; then
  echo "失败列表:$FAILED"
  exit 1
fi
echo "全部模板源码真编译通过。"
