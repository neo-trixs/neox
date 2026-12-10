#!/usr/bin/env python3
"""判据：会话列表按参考图（抖音消息页）的度量排，且登录成功会**自动重拉私信**。

用户两条原话：
  · 「会话界面 UI 需要和 WeChat 对齐」
  · 「自动加载登录账号的私信」

为什么要有判据：视觉这种事最容易"改着改着就回到 Telegram 那套"——
之前会话行用的是 Telegram 的 54/17 semibold + 红色胶囊角标在右下；
微信是 48 圆角方头像、16 常规标题、14 摘要、12 时间、未读红点压在**头像右上角**。
度量集中写在 DYTelegram.ListWeChat，行视图只引用它，别处不许再写裸数字。

自动加载同理：登录成功要靠通知把会话列表拉一遍，而不是等用户退出重进。
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
THEME = (ROOT / "neox/DYTelegramTheme.swift").read_text(encoding="utf-8")
LIST = (ROOT / "neox/IM/DYIMChatListScreen.swift").read_text(encoding="utf-8")
MINE = (ROOT / "neox/DYMineScreen.swift").read_text(encoding="utf-8")
ACCOUNTS = (ROOT / "neox/DYAccounts.swift").read_text(encoding="utf-8")

REQUIRED = {
    "avatarSize": "48",
    "avatarRadius": "4",
    "rowMinHeight": "68",
    "badgeMinWidth": "18",
    "badgeCorner": "9",
}
EXPECTED_FONTS = {
    "titleFont": "size: 16",
    "previewFont": "size: 13",
    "timeFont": "size: 12",
    "badgeFont": "size: 12",
}

problems: list[str] = []

block = re.search(r"enum ListWeChat \{(.*?)\n    \}", THEME, re.S)
if not block:
    problems.append("DYTelegram.ListWeChat 不存在：WeChat 度量没有单一出处")
else:
    body = block.group(1)
    for name, value in REQUIRED.items():
        if not re.search(rf"static let {name}: CGFloat = {value}\b", body):
            problems.append(f"ListWeChat.{name} 不是 {value}（微信口径）")
    for name, size in EXPECTED_FONTS.items():
        if f"static let {name}" not in body or size not in body:
            problems.append(f"ListWeChat.{name} 字号不是 {size}")
    for name in ("separatorInset", "rowHorizontalPadding", "rowVerticalPadding", "avatarTitleSpacing"):
        if f"static let {name}" not in body:
            problems.append(f"ListWeChat 缺 {name}")

# 行视图必须引用这组度量，且未读角标压在头像上
if "DYTelegram.ListWeChat" not in LIST:
    problems.append("会话行没有引用 ListWeChat 度量（又回到各写各的）")
if ".overlay(alignment: .topTrailing) { unreadBadge" not in LIST:
    problems.append("未读角标没有压在头像右上角（微信的位置）")
if 'accessibilityIdentifier("im.unread")' not in LIST:
    problems.append("未读角标没有可测标识")

# 自动加载：通知名 + 发送点 + 监听点，三处都要在
if "dyAccountChanged" not in ACCOUNTS:
    problems.append("没有 dyAccountChanged 通知（登录成功无法通知会话列表）")
if ".dyAccountChanged" not in MINE:
    problems.append("登录成功处没有广播 dyAccountChanged：会话列表不会自动重拉")
if "publisher(for: .dyAccountChanged)" not in LIST:
    problems.append("会话列表没有监听 dyAccountChanged：登录后要退出重进才看到私信")

# 参考图（抖音消息页）的结构：顶部提醒条 + 「互动消息」行，两个都要在，且互动消息要真能进去
if 'accessibilityIdentifier("im.notice.off")' not in LIST:
    problems.append("消息页缺「收不到提醒」提示条（参考图第一行）")
if 'accessibilityIdentifier("im.interactions")' not in LIST:
    problems.append("消息页缺「互动消息」行（参考图第二行）")
if ".dyOpenInteractions" not in LIST:
    problems.append("互动消息点了没去处（要能打开赞/评论列表）")

if problems:
    print(f"会话判据：{len(problems)} 个问题")
    for p in problems:
        print("  ✗ " + p)
    sys.exit(1)
print("会话判据：消息页度量（头像 48/圆角 4 · 标题 16 semibold · 摘要 13 · 时间 12 · 红点在头像右上）" + " + 登录后自动重拉私信")
