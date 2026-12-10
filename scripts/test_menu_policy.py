#!/usr/bin/env python3
"""菜单/入口策略：开关到底该在哪一处出现（2026-12 重写，旧断言已随设计废弃）。

为什么重写：原判据锁的是「顶栏频道页签 + 设置页里的弹幕开关 + 信息红点写在顶栏」，
那是 INS 底部页签改造**之前**的设计：
  - 顶栏整行已删除（状态栏遮挡的结构性修法）
  - 弹幕/清晰度/环境光等 14 项不再给入口，按默认厂商行为跑，只在「功能中心」可调
  - 未读红点集中在底部页签与功能中心徽标
继续断言旧结构只会挡住新设计，所以按判据纪律「判据过时了就废弃并写清理由」重写，
只锁现在真正要守的四条：

  1. 底部三个页签存在，且 id 可被 UI 测试与真机驱动定点
  2. 顶栏页签行不再负责频道切换（避免谁又把它加回来挡住状态栏）
  3. 弹幕键只在功能中心登记一次，设置页不再有第二个开关（单一真源）
  4. 设置页仍能找到功能中心入口

不联网、不编译、不碰设备。
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TAB = (ROOT / "neox/DYBottomTab.swift").read_text()
FEED = (ROOT / "neox/DYUpstreamFeedScreen.swift").read_text()
SETTINGS = (ROOT / "neox/DYSettingsScreen.swift").read_text()
CATALOG = (ROOT / "neox/Features/DYFeature.swift").read_text()

problems: list[str] = []

# 1. 三个页签 + 可定位的 id
cases = re.search(r"^\s*case ([\w\s,]+)$", TAB, re.M)
names = {item.strip() for item in cases.group(1).split(",")} if cases else set()
# 发现页已移除（用户口径）：页签就是 推荐 / 信息 / 我 —— 少一个入口，就少一次"我该点哪儿"
if names != {"recommend", "messages", "mine"}:
    problems.append(f"底部页签应为 recommend/messages/mine（发现页已移除），实际 {sorted(names)}")
if "douyin.tab." not in TAB:
    problems.append("页签缺少 douyin.tab.<case> 标识符（UI 测试与真机驱动靠它定点）")

# 2. 顶栏不再承载频道切换（页签在底部；顶栏留着会盖住状态栏）
# 顶栏频道按钮的标识符前缀是 douyin.channel.<slug>；极简模式的模块气泡菜单不算顶栏
if "douyin.channel." in FEED:
    problems.append("信息流里又出现了顶栏频道按钮（douyin.channel.*）—— 页签只该在底部（顶栏会压状态栏）")

# 3. 弹幕开关单一真源
if 'DYFeature(id: "danmaku"' not in CATALOG:
    problems.append("功能中心没有登记弹幕开关（DYFeature(id: \"danmaku\")）")
if re.search(r'Toggle\("显示弹幕"', SETTINGS):
    problems.append("设置页又出现 Toggle(\"显示弹幕\") —— 与功能中心构成两个真源")

# 4. 设置页仍能进功能中心
if "settings.feature.center" not in SETTINGS:
    problems.append("设置页丢了功能中心入口（settings.feature.center）")

if problems:
    for problem in problems:
        print("FAIL " + problem)
    sys.exit(1)
print("PASS 菜单/入口策略：底部三页签（首页/消息/我）、顶栏不承载频道切换、弹幕开关单一真源、设置页保留功能中心入口")
