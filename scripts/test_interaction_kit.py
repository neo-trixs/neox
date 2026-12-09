#!/usr/bin/env python3
"""判据：触觉反馈只有一个出口，而且真的被调用、能被关掉。

用户给的那份「操作手感」清单里，第一条能立刻做且能自动查的就是**触觉反馈**：
同一件事（选中一条、点个赞、踩一条）在不同页面手写不同 FeedbackGenerator，
力道就不一致 —— 用户说不出哪里怪，但能感觉到。

这条判据钉三个结构事实（静态可查）：
  1. DYHaptics 是唯一出口：别的文件里不许直接 new FeedbackGenerator；
  2. 出口被真实使用：至少 3 处调用，且覆盖「轻 / 落定 / 负反馈」三档；
  3. 可以关掉（设置里 neox_haptics_v1），关掉后不出震。

Run: python3 scripts/test_interaction_kit.py
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
NEXX = ROOT / "neox"
HAVE_TRIGGER = (
    "UIImpactFeedbackGenerator(",
    "UISelectionFeedbackGenerator(",
    "UINotificationFeedbackGenerator(",
    "UIImpactFeedbackGenerator(",
)

problems: list[str] = []
kit = NEXX / "DYHaptics.swift"
if not kit.exists():
    problems.append("缺 neox/DYHaptics.swift —— 触觉没有单一出口")
else:
    text = kit.read_text(encoding="utf-8")
    if "static func play(" not in text:
        problems.append("DYHaptics 缺 play(_:) 入口")
    if "neox_haptics_v1" not in text:
        problems.append("DYHaptics 没有可关闭的开关键 neox_haptics_v1")
    if "guard isEnabled" not in text and "guard isEnabled else" not in text:
        problems.append("DYHaptics.play 没有尊重开关（关掉还会震）")

# 1) 唯一出口
for path in NEXX.rglob("*.swift"):
    if path.name == "DYHaptics.swift":
        continue
    body = path.read_text(encoding="utf-8")
    for trigger in HAVE_TRIGGER:
        if trigger in body:
            problems.append(f"{path.relative_to(ROOT)} 直接用了 {trigger.strip('(')}："
                            "统一走 DYHaptics.play(.…)")

# 2) 真的在用，三档都有
calls: dict[str, list[str]] = {"selection": [], "impact": [], "warn": [], "success": []}
for path in NEXX.rglob("*.swift"):
    if path.name == "DYHaptics.swift":
        continue
    for n, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        for kind in calls:
            if f"DYHaptics.play(.{kind})" in line:
                calls[kind].append(f"{path.relative_to(ROOT)}:{n}")
total = sum(len(v) for v in calls.values())
if total < 3:
    problems.append(f"只有 {total} 处调用 DYHaptics：清单里的手感要落到真实动作上")
for kind in ("selection", "impact", "warn"):
    if not calls[kind]:
        problems.append(f"没有任何 {kind} 档的调用：三档手感缺一档")

if problems:
    print(f"交互手感判据：{len(problems)} 个问题")
    for p in problems[:15]:
        print("  ✗ " + p)
    sys.exit(1)
print(f"交互手感判据：单一出口 + {total} 处调用（selection {len(calls['selection'])} / "
      f"impact {len(calls['impact'])} / warn {len(calls['warn'])}）+ 可关")
