#!/usr/bin/env python3
"""判据：只许用 iOS 16.0 能用的 API。

真机是 iOS 16.0.2，但 CI 用最新 SDK 编译 —— 结果就是"本地/CI 都能编，装到手机上才崩/编不过"。
已经吃过两次教训：
  · `.presentationBackground`（16.4+）
  · `.onChange(of:) { _, new in }` 两参数版（17.0+）
所以把"最低版本"钉成一条机械判据：源码里出现这些 API 而没加 #available 就直接红。
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "neox"

# (正则, 需要的版本, 说明)
FORBIDDEN = [
    (re.compile(r"\.onChange\(of:[^)]*\)\s*\{\s*_\s*,\s*\w+\s*in"), "iOS 17", "两参数版 onChange（用单参数版）"),
    (re.compile(r"\.presentationBackground\("), "iOS 16.4", "presentationBackground"),
    (re.compile(r"\.scrollTargetBehavior\("), "iOS 17", "scrollTargetBehavior（走 ddScrollTargetBehaviorPaging 兼容层）"),
    (re.compile(r"\.symbolEffect\("), "iOS 17", "symbolEffect"),
    (re.compile(r"\.scrollPosition\("), "iOS 17", "scrollPosition"),
]

problems: list[str] = []
for path in SRC.rglob("*.swift"):
    if path.name in ("DDCompat.swift",):        # 兼容层自己当然要写这些 API
        continue
    text = path.read_text(encoding="utf-8")
    for line_no, line in enumerate(text.splitlines(), 1):
        if line.strip().startswith("//"):
            continue
        for pattern, version, why in FORBIDDEN:
            if pattern.search(line):
                # 允许：同一行/上一行有 #available(iOS 17 之类的守卫
                ctx = "\n".join(text.splitlines()[max(0, line_no - 3):line_no])
                if "#available" in ctx or "dd" in line:
                    continue
                problems.append(f"{path.relative_to(ROOT)}:{line_no} 用了 {why}（{version}+）：{line.strip()[:70]}")

if problems:
    print(f"iOS 16 判据：{len(problems)} 个问题")
    for p in problems[:15]:
        print("  ✗ " + p)
    sys.exit(1)
print("iOS 16 判据：没有用到 17+ 的 API（onChange 单参数 / 无 presentationBackground / 分页走兼容层）")
