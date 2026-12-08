#!/usr/bin/env python3
"""判据共用的小工具：按「符号在哪」找文件，而不是按「当年那个路径」找文件。

为什么需要它：这批判据是逐个文件写的，写的时候把路径写死了；后来模型/枚举搬去了
`Packages/NeoxCore/Sources/NeoxCore/`，判据就整片变红 —— 红的原因不是代码坏了，
而是判据还盯着旧地址。这类红比"没判据"更糟：它教人忽略红灯。

所以统一收口成两个函数：先搜符号，再读它所在的那一段。
"""

from __future__ import annotations

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

SEARCH_ROOTS = [ROOT / "neox", ROOT / "Packages", ROOT / "neoxCoreTests", ROOT / "neoxTests"]


def swift_files() -> list[Path]:
    out: list[Path] = []
    for base in SEARCH_ROOTS:
        if base.exists():
            out.extend(sorted(base.rglob("*.swift")))
    return out


def find_symbol(pattern: str) -> Path | None:
    """返回声明了 `pattern`（正则）的第一个文件；找不到返回 None。"""
    regex = re.compile(pattern, re.M)
    for path in swift_files():
        try:
            if regex.search(path.read_text(encoding="utf-8", errors="ignore")):
                return path
        except OSError:
            continue
    return None


def require_symbol(pattern: str) -> tuple[Path, str]:
    """找到就返回 (文件, 全文)；找不到直接抛 AssertionError（判据该红就红，但说清是哪一步）。"""
    path = find_symbol(pattern)
    assert path is not None, f"全仓库都找不到 {pattern!r} —— 要么符号改名了，判据该跟着改"
    return path, path.read_text(encoding="utf-8", errors="ignore")


def balanced_block(text: str, start_marker: str) -> str:
    """从 start_marker 开始，按花括号配平取出整个声明（含结尾的 `}`）。

    比按字符串切片稳：实现里插了 #if DEBUG、加了嵌套结构都不会切歪。
    """
    start = text.index(start_marker)
    depth = 0
    opened = False
    for index in range(start, len(text)):
        char = text[index]
        if char == "{":
            depth += 1
            opened = True
        elif char == "}":
            depth -= 1
            if opened and depth == 0:
                return text[start:index + 1]
    raise AssertionError(f"{start_marker} 的花括号没有配平")


def file_with_marker(marker: str) -> tuple[Path, str]:
    """按 MARK 注释找文件：源码里的分区标记搬到哪个文件，判据就跟到哪个文件。"""
    return require_symbol(re.escape(marker))


def marker_block(start_marker: str, end_marker: str) -> str:
    """取 `// MARK: - x` 到 `// MARK: - x-end` 之间的整块（含标记）。"""
    path, text = file_with_marker(start_marker)
    return block(text, start_marker, end_marker)


def block(text: str, start: str, end: str | None = None) -> str:
    """取一段源码：从 start 到 end（不含）。找不到 start 就抛错，避免「取到空串也算通过」。"""
    index = text.find(start)
    assert index != -1, f"源码里找不到锚点 {start!r}"
    if end is None:
        return text[index:]
    end_index = text.find(end, index)
    assert end_index != -1, f"源码里找不到结束锚点 {end!r}"
    return text[index:end_index]


if __name__ == "__main__":
    import sys

    if len(sys.argv) < 2:
        print("用法：python3 scripts/gate_support.py <正则>")
        raise SystemExit(2)
    found = find_symbol(sys.argv[1])
    print(found or "（没找到）")
