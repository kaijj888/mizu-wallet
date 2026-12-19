#!/usr/bin/env python3
"""给 Move 源码打上「支持 32 位目标」的补丁。

背景见 tool/build_movec.sh 的长注释。核心只有两处改动：

1. crates/move-vm-runtime/src/lib.rs
   移除 `compile_error!("This code requires a 64-bit target")` 守门。

2. crates/move-vm-runtime/src/shared/constants.rs
   把两个「按 64 位地址空间设计」的资源上限常量改成按指针宽度分档。
   这两个常量只控制 lasso 符号表和虚分派表的**预分配容量**，
   不影响 VM 语义、字节码格式和 gas 计费。

脚本是幂等的：重复执行不会出错，也不会重复打补丁。
"""

import re
import sys
from pathlib import Path

VM_RUNTIME = "crates/move-vm-runtime/src/lib.rs"
CONSTANTS = "crates/move-vm-runtime/src/shared/constants.rs"


def patch_lib_rs(root: Path) -> bool:
    path = root / VM_RUNTIME
    if not path.exists():
        sys.exit(f"!! 找不到 {path}")
    text = path.read_text()

    block = (
        '#[cfg(not(target_pointer_width = "64"))]\n'
        'compile_error!("This code requires a 64-bit target");\n'
    )
    if block in text:
        text = text.replace(block, "")
        path.write_text(text)
        print("  [1/2] 已移除 64-bit compile_error 守门")
        return True

    if 'compile_error!("This code requires a 64-bit target")' not in text:
        print("  [1/2] 守门已不存在，跳过")
    else:
        print("  [1/2] ! 守门形态与预期不符，请手工检查")
    return False


def _ensure_cfg_variant(text: str, name: str, value_64: str, value_32: str) -> str:
    """把 `pub const NAME: usize = <v>;` 改成分 cfg 的两条。

    已经是分档形态就原样返回。
    """
    pattern = re.compile(
        r"(?:#\[cfg\(target_pointer_width = \"64\"\)\]\n)?"
        r"pub const " + re.escape(name) + r": usize = [^;]+;"
    )
    m = pattern.search(text)
    if not m:
        sys.exit(f"!! 找不到常量 {name}，源码结构可能变了")
    if '#[cfg(target_pointer_width = "64")]' in m.group(0):
        print(f"  [2/2] {name} 已分档，跳过")
        return text

    replacement = (
        f'#[cfg(target_pointer_width = "64")]\n'
        f'pub const {name}: usize = {value_64};\n'
        f'#[cfg(not(target_pointer_width = "64"))]\n'
        f'pub const {name}: usize = {value_32};'
    )
    return text[: m.start()] + replacement + text[m.end() :]


def patch_constants(root: Path) -> bool:
    path = root / CONSTANTS
    if not path.exists():
        sys.exit(f"!! 找不到 {path}")
    text = path.read_text()

    # 符号表内存上限：64 位 10B，32 位 64M（32 位 usize 上限 ~4.29B）
    text = _ensure_cfg_variant(
        text, "IDENTIFIER_INTERNER_SIZE_LIMIT", "10_000_000_000", "64_000_000"
    )
    # 虚分派表 LRU：64 位 1M 项（≈1GB 预分配），32 位取 1/16
    text = _ensure_cfg_variant(
        text, "VIRTUAL_DISPATCH_TABLE_CACHE_SIZE", "1_000_000", "62_500"
    )

    path.write_text(text)
    print("  [2/2] 常量已按指针宽度分档")
    return True


def main() -> None:
    if len(sys.argv) < 2:
        sys.exit("用法: patch_move_32bit.py <move 源码目录>")
    root = Path(sys.argv[1])
    if not (root / VM_RUNTIME).exists():
        sys.exit(f"!! {root} 不是 move 源码目录（找不到 {VM_RUNTIME}）")

    print(f"--- patch 32-bit support into {root}")
    patch_lib_rs(root)
    patch_constants(root)
    print("--- patch done")


if __name__ == "__main__":
    main()
