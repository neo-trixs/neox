#!/usr/bin/env python3
"""Telegram 风格令牌的判据：先定数字，再看视图有没有真的用它们。

为什么要有这条：风格改一次要翻十几个文件，就是因为数字散在各视图里。
令牌表（neox/DYTelegramTheme.swift）是唯一真源，视图必须引用它 —— 谁又写死
`48`、`.red`、`.caption2` 这里立刻拦。

断言分三层：
  1. 令牌表本身合规：日夜两套、关键色值对得上 Telegram 官方观感、列表尺寸成比例
  2. 会话行真的用令牌：头像/标题/预览/时间/未读胶囊
  3. 不许回退：行内再出现写死的头像宽、红点角标、caption2 时间就算红
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
THEME = ROOT / "neox/DYTelegramTheme.swift"
CELL = ROOT / "neox/DYConversationCell.swift"

problems: list[str] = []


def require(condition: bool, message: str) -> None:
    if not condition:
        problems.append(message)


theme = THEME.read_text()
cell = CELL.read_text()

# ---- 1. 令牌表
require("enum DYTelegram" in theme, "缺 DYTelegram 令牌表")
for tone in ("listBackground", "listRow", "separator", "title", "subtitle", "time",
             "bubbleIn", "bubbleOut", "accent", "unreadBadge", "tabSelected", "tabIdle"):
    require(f"case {tone}" in theme or tone in theme, f"令牌表缺 {tone}")

# 每个色都要有日夜两套（用 night 三元判断出现次数兜底）
require(theme.count("night ?") >= 10, "关键色只给了一套配色（丢掉夜间模式就等于没做）")
# 配色口径：WeChat 观感（用户要求「参考 WeChat 的对话 UI」）。
# 这里只钉「产品口径」的值；**能不能读**由 scripts/test_chat_contrast.py 算 WCAG 比值来钉。
require("0x95EC69" in theme, "我的气泡日间应为 WeChat 绿 #95EC69")
require("0xEDEDED" in theme, "聊天页底色应为 WeChat 灰 #EDEDED")
require("0x111111" in theme, "日间正文应为 #111111（黑白分明）")
require("0x07C160" in theme or "0x0E7A3C" in theme, "强调色应为 WeChat 绿系")

# 列表尺寸：Telegram 观感（头像 54、标题 17 semibold、预览 15、时间 13、分隔线缩进 78）
require("avatarSize: CGFloat = 54" in theme, "头像应为 54pt（Telegram 列表行）")
require("rowHorizontalPadding: CGFloat = 16" in theme, "行左内边距应为 16pt")
require("separatorInset: CGFloat = avatarSize + rowHorizontalPadding + avatarTitleSpacing" in theme,
        "分隔线缩进应由头像/内边距/间距推导，而不是写死")
require('size: 17, weight: .semibold' in theme, "标题应为 17 semibold")
require("previewFont: Font = .system(size: 15)" in theme, "预览应为 15pt")
require("timeFont: Font = .system(size: 13)" in theme, "时间应为 13pt")
require("badgeHeight: CGFloat = 20" in theme, "未读胶囊应为 20pt 高")

# 气泡：圆角 18、最大宽度 78%
require("cornerRadius: CGFloat = 18" in theme, "气泡圆角应为 18pt")
require("maxWidthRatio: CGFloat = 0.78" in theme, "气泡最大宽度应为 78%")

# 推导检查：54 + 16 + 8 = 78（Telegram 分隔线左缩进的实际值）
avatar = int(re.search(r"avatarSize: CGFloat = (\d+)", theme).group(1))
padding = int(re.search(r"rowHorizontalPadding: CGFloat = (\d+)", theme).group(1))
spacing = int(re.search(r"avatarTitleSpacing: CGFloat = (\d+)", theme).group(1))
require(avatar + padding + spacing == 78,
        f"分隔线缩进推导出来是 {avatar + padding + spacing}，Telegram 是 78")

# ---- 2. 会话行真的用令牌
for token in ("DYTelegram.List.titleFont", "DYTelegram.List.previewFont",
              "DYTelegram.List.timeFont", "DYTelegram.List.avatarSize",
              "DYTelegram.List.separatorInset", "DYTelegram.List.badgeFont",
              "DYTelegram.color(.unreadBadge", "DYTelegram.color(.listRow"):
    require(token in cell, f"会话行没用令牌 {token}")

# ---- 3. 不许回退
require(".frame(width: 48, height: 48)" not in cell, "头像又写死 48pt 了（应走 DYTelegram.List.avatarSize）")
require(".background(.red, in: Capsule())" not in cell, "未读角标又写死红色（Telegram 是蓝色胶囊）")
require(re.search(r'Text\(row\.time\)\.font\(\.caption2\)', cell) is None,
        "时间字号又写死成 caption2（应走 DYTelegram.List.timeFont）")

print(f"Telegram 令牌：{len(problems)} 个问题（头像 {avatar} / 内边距 {padding} / 缩进 {avatar + padding + spacing}）")
for problem in problems:
    print("  ✗ " + problem)
sys.exit(0 if not problems else 1)
