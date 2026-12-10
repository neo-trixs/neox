#!/usr/bin/env python3
"""判据：View 表达式的体量只许变小，不许变大（防"类型检查超时"复发）。

背景：CI 因 "unable to type-check this expression in reasonable time" 连续红了 5 个 build，
但编译器整模块编译时**不点名文件**。既然它不点名，我们就把体量自己量出来钉住：
  · config/body-size-baseline.txt 记录当前所有超过 90 行的 View 表达式；
  · 新出现的超限项 → 红（新增代码不许再写巨型 body）；
  · 已经拆小的 → 允许（基线里的条目消失是好事，不报红）。
"""

from __future__ import annotations

import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BASELINE = ROOT / "config/body-size-baseline.txt"

if not BASELINE.exists():
    print("缺 config/body-size-baseline.txt（先跑 python3 scripts/body_size_report.py --baseline）")
    sys.exit(1)

baseline = {line.strip() for line in BASELINE.read_text(encoding="utf-8").splitlines() if line.strip()}
report = subprocess.run([sys.executable, str(ROOT / "scripts/body_size_report.py")],
                        capture_output=True, text=True).stdout
current = set()
for line in report.splitlines():
    parts = line.split()
    if len(parts) == 2 and parts[0].isdigit():
        current.add(parts[1])

new_offenders = sorted(current - baseline)
if new_offenders:
    print(f"View 体量判据：{len(new_offenders)} 处新的超大表达式（>90 行）—— 会触发类型检查超时")
    for where in new_offenders:
        print("  ✗ " + where)
    print("  处理：把它拆成几个 @ViewBuilder 属性（这个工程单体上限约 100–150 行）")
    sys.exit(1)
print(f"View 体量判据：没有新增超大表达式（基线内仍有 {len(current)} 处，可逐步拆小）")
