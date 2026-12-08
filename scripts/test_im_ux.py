#!/usr/bin/env python3
"""会话与「发现」的体验判据：可打断、有在场感、封面是真图、两套配色都不脏。

这四条对应四个具体会被用户抱怨的点：
  1. 大模型生成时不能打断 —— 只能干等
  2. 生成时界面毫无反应 —— 不知道它在想还是卡死了
  3. 「发现」的卡片只有图标 —— 看起来像占位，不像内容
  4. 深色模式下有地方写着白色/黑色 —— 白底白字那种

判据只查结构（标识符、调用点、色调引用），不做视觉判断。视觉还得看截图。
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IM = ROOT / "neox/IM"

problems: list[str] = []


def require(condition: bool, message: str) -> None:
    if not condition:
        problems.append(message)


def read(path: Path) -> str:
    return path.read_text() if path.exists() else ""


agent = read(IM / "DYIMAgent.swift")
chat = read(IM / "DYIMChatScreen.swift")
chat_list = read(IM / "DYIMChatListScreen.swift")
discover = read(ROOT / "neox/DYDiscoverScreen.swift")

# ---- 1. 生成可打断
require("func stop(in chatID: String)" in agent, "DYIMAgent 缺 stop(in:)：生成中不能打断")
require("func isGenerating(" in agent, "DYIMAgent 缺 isGenerating：界面无法判断该显示发送还是停止")
require("Task.isCancelled" in agent, "流式循环里没检查取消 —— 点了停止还会继续写")
require('accessibilityIdentifier("im.stop")' in chat, "聊天页没有停止键（im.stop）")
require("DYIMAgent.shared.stop(in:" in chat, "停止键没有真的调 stop —— 键只是摆设")
require('accessibilityIdentifier("im.retry")' in chat, "失败的消息不能点着重发（只能重新打字）")

# ---- 5. 会话级模型/角色：设置页存在，而且真的进了请求
settings = read(IM / "DYIMChatSettingsScreen.swift")
require(bool(settings), "缺会话设置页（不能给单个会话换模型/角色）")
require("DYIMChatConfigStore.save" in settings, "会话设置没保存")
agent = read(IM / "DYIMAgent.swift")
require("DYIMChatConfigStore.load(chatID)" in agent, "AI 回复没读会话级配置 —— 设置页是装饰")
require("DYIMLLM(model:" in agent, "会话级模型没传进请求")
require("systemPrompt:" in agent, "会话级角色没传进请求")

# ---- 2. 生成时有在场感
require('accessibilityIdentifier("im.typing")' in chat, "聊天页缺少「正在输入」标识（im.typing）")
require("private var generating: Bool" in chat, "没有生成态判断，typing 与停止键无从驱动")

# ---- 3. 发现页卡片是真封面
require("item.cover" in discover, "发现页没有用条目封面（item.cover）")
require("CachedAsyncImage(url: cover" in discover, "发现页封面没走统一图片缓存")
require("thumbnailMaxPixel" in discover, "封面没申请缩略图 —— 列表滚动会抖")
require("placeholder:" in discover, "封面加载中/失败没有占位（会闪白块）")
require("sourceFilter" in discover, "「发现」的来源不能点着筛选（只能靠搜索找内容）")
require("accessibilityIdentifier(\"discover.source." in discover, "来源筛选项没有可测标识")

# ---- 4. 深色模式：会话相关页面不许写死黑白色
for name, text in (("DYIMChatScreen.swift", chat),
                   ("DYIMChatListScreen.swift", chat_list),
                   ("DYDiscoverScreen.swift", discover)):
    code = "\n".join(line for line in text.splitlines()
                     if not line.strip().startswith(("//", "///")))
    for pattern, label in ((r"\.foregroundStyle\(\.white\)", "白字"),
                           (r"\.foregroundStyle\(\.black\)", "黑字"),
                           (r"Color\.white\b", "写死白"),
                           (r"Color\.black\b", "写死黑"),
                           (r"Color\(hex:", "裸十六进制")):
        require(re.search(pattern, code) is None,
                f"{name} 里有{label} —— 深色模式会瞎（应走 presentation 的 tone）")

# ---- 6. 装完不懵：空状态给下一步，AI 会话缺模型给按钮
require('accessibilityIdentifier("im.onboarding")' in chat_list,
        "空状态没有引导（用户装完不知道下一步做什么）")
require("im.step." in chat_list, "引导三步没有可测标识")
require("DYIMLLMStore.isReady" in chat_list, "引导里的勾不是按真实状态判断的")
require('accessibilityIdentifier("im.chat.needsmodel")' in chat, "AI 会话缺模型时没有提示卡")
require('accessibilityIdentifier("im.chat.configure")' in chat, "缺模型提示里没有「配置模型」按钮")

if problems:
    print(f"会话体验判据：{len(problems)} 个问题")
    for problem in problems:
        print("  ✗ " + problem)
    sys.exit(1)

print("会话体验判据：0 个问题（可打断 / 有在场感 / 真封面 / 无写死黑白）")
