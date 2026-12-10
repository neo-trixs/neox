#!/usr/bin/env python3
"""统计每个 SwiftUI View 表达式的体量（行数）。

为什么需要：这台 Mac 只有 Command Line Tools，`swiftc -parse` 只查语法不查类型，
而 CI 的 Xcode 用的是**整模块编译**，报错只给一句
  "the compiler is unable to type-check this expression in reasonable time"
**不点名是哪个文件/哪个 var** —— 已经为此连续红了 5 个 build。

既然编译器不点名，就自己量：把所有 > BUDGET 行的 View 表达式列出来，
配 body-size-baseline.txt（只许变少不许变多）就能防回归、并逼着逐步拆小。

用法：
  python3 scripts/body_size_report.py            # 打印报告
  python3 scripts/body_size_report.py --baseline # 生成/更新基线（只在确实拆小时改）
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUDGET = 90
BASELINE = ROOT / "config/body-size-baseline.txt"

VIEW_VAR = re.compile(r"\n    (?:@ViewBuilder\n    )?(?:private )?var (\w+): some View \{")


def measure() -> list[tuple[int, str]]:
    rows: list[tuple[int, str]] = []
    for path in (ROOT / "neox").rglob("*.swift"):
        text = path.read_text(encoding="utf-8", errors="replace")
        for match in VIEW_VAR.finditer(text):
            i = text.index("{", match.end() - 1)
            depth, end = 0, None
            for j in range(i, len(text)):
                if text[j] == "{":
                    depth += 1
                elif text[j] == "}":
                    depth -= 1
                    if depth == 0:
                        end = j
                        break
            if end is None:
                continue
            lines = text[i:end].count("\n")
            if lines > BUDGET:
                rows.append((lines, f"{path.relative_to(ROOT)}:{match.group(1)}"))
    rows.sort(reverse=True)
    return rows


def main() -> int:
    rows = measure()
    if "--baseline" in sys.argv:
        BASELINE.parent.mkdir(parents=True, exist_ok=True)
        BASELINE.write_text("".join(f"{where}\n" for _, where in rows), encoding="utf-8")
        print(f"已写入基线：{len(rows)} 处超过 {BUDGET} 行")
        return 0
    print(f"超过 {BUDGET} 行的 View 表达式：{len(rows)} 处")
    for lines, where in rows:
        print(f"  {lines:4d}  {where}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
