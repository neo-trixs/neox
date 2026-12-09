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
                     if not line.strip().startswith(("//", "///"))
                     # 例外：压在固定黑遮罩上的字（遮罩不跟随主题，白字永远可见），
                     # 必须显式写 `// scrim:` 说明自己在干什么，不能默默写死。
                     and "scrim:" not in line)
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
# 口径变了（信息只放登录账号的私信）：勾要按「有没有登录」与「真实会话数」判，
# 不再是「配了模型没有」—— 那是 AI 会话的入口，已经不在这个列表里。
require("isSignedIn" in chat_list, "信息页的引导没有按登录状态判断")
require("store.conversationSnapshot().isEmpty" in chat_list, "引导里的勾不是按真实会话数判断的")
require("showLogin" in chat_list, "没登录时没有登录入口（空状态成了死胡同）")
# 信息页只留登录账号的私信：列表必须按 peer kind 过滤，AI/群聊不许混进来
require(".filter { $0.kind == .direct }" in chat_list, "信息页没有过滤掉非私信会话（AI/群聊会混进来）")
require('accessibilityIdentifier("im.chat.needsmodel")' in chat, "AI 会话缺模型时没有提示卡")
require('accessibilityIdentifier("im.chat.configure")' in chat, "缺模型提示里没有「配置模型」按钮")



# ---- 7. 可点元素必须可测：没有标识 = 交互扫描摸不到 = 那个功能没被测过
import re as _re

_INTERACTIVE = _re.compile(r"\bButton\b\s*[\({]|TextField\(|Toggle\(|\.searchable\(|contextMenu\s*\{")


def _block_end(lines, start):
    """从 start 行开始，圆括号与花括号都配平后，再带 10 行放修饰链。

    只数花括号不够：`Toggle("x", isOn: Binding(get: { ... }))` 里内层闭包先配平，
    就会把结尾判早了，于是写在语句末尾的 accessibilityIdentifier 被漏掉 —— 假红。
    """
    braces = 0
    parens = 0
    seen = False
    for i in range(start, len(lines)):
        in_string = False
        for ch in lines[i]:
            if ch == '"':
                in_string = not in_string
                continue
            if in_string:
                continue
            if ch == "{":
                braces += 1
                seen = True
            elif ch == "}":
                braces -= 1
            elif ch == "(":
                parens += 1
            elif ch == ")":
                parens -= 1
        if seen and braces <= 0 and parens <= 0:
            return min(i + 10, len(lines) - 1)
    return len(lines) - 1


def _untagged(path):
    if not path.exists():
        problems.append(f"扫描清单里写了不存在的文件：{path.name}（清单本身要维护）")
        return []
    lines = path.read_text().splitlines()
    out = []
    for i, line in enumerate(lines):
        if _INTERACTIVE.search(line):
            body = "\n".join(lines[i:_block_end(lines, i) + 1])
            if "accessibilityIdentifier" not in body:
                out.append(f"{path.name}:{i + 1}")
    return out


# 广度：本轮真正重构过的界面都算"产品面"，不只 IM。
# 少扫一处，那一处的按钮就永远点不到、永远没被测过。
scanned = sorted(IM.glob("*.swift")) + [
    ROOT / f"neox/{name}" for name in (
        "DYDiscoverScreen.swift",
        "DYSourceCenterScreen.swift",
        "Proxy/DYProxySettingsScreen.swift",
        "Account/DYIdentityLoginScreen.swift",
    )
]
missing = [m for p in scanned for m in _untagged(p)]
for m in missing:
    problems.append(f"可点元素没有 accessibilityIdentifier: {m}")

# ---- 8. 死标签与本地错误可见（这两条都是"界面看着正常但事情没发生"）
discover = read(ROOT / "neox/DYDiscoverScreen.swift")
require("ForEach(availableKinds)" in discover,
        "类型选择器罗列了没有数据的类型（点进去只有一句「暂时没有」= 死标签）")
require("kinds.isEmpty ? [kind] : kinds" in discover,
        "全空时 Picker 没有选项（SwiftUI 会崩）")
require('accessibilityIdentifier("im.chat.error")' in chat,
        "聊天页看不到发送/LAN 的报错（只有列表页弹，而人正待在聊天页里）")
require("messages.last?.state == .failed" in chat,
        "错误条没去重：气泡已经写了失败，顶上再说一遍")

if problems:
    print("会话体验判据：%d 个问题" % len(problems))
    for pr in problems:
        print("  ✗", pr)
    raise SystemExit(1)
print("会话体验判据：0 个问题（可打断 / 有在场感 / 真封面 / 无写死黑白 / 可点即可测 / 无死标签）")
