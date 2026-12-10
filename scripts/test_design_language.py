#!/usr/bin/env python3
"""判据：全 App 一套设计语言 —— 圆角 / 间距 / 字号 / 语义色只有一处定义。

用户原话：「app 的样式主题外观都要保持一套语言设计风格」。
这件事没法靠"每次注意一下"保证：几轮下来同一个东西在各页面各有各的数
（发现卡片 16、设置行 12、面板 18；次要文字一处 .secondary、一处 #8E8E93）。
所以钉一条结构判据：

  1. neox/DYDesignTokens.swift 必须存在，且四组 token 齐全（Radius / Space / Font / Palette）；
  2. 被"接管"的界面文件里不许再写裸圆角数字、裸十六进制色（颜色必须走语义 token）；
  3. 每个接管文件都要真的用上 DYDesign（不然 token 只是摆设）。

新页面要不要纳入：先把自己的数换成 token，再把文件名加进 SURFACES。
没纳入的文件不在判据范围内 —— 这样这条判据永远绿得有意义，不会一上线就一片红。

Run: python3 scripts/test_design_language.py
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
TOKENS = ROOT / "neox/DYDesignTokens.swift"

# 已经统一到 token 的界面（新增页面按上面说明往里加）
SURFACES = [
    "neox/IM/DYIMChatListScreen.swift",
    "neox/DYLibraryScreens.swift",
    "neox/DYVideoLongPressPanel.swift",
    "neox/DYMediaPlayerViews.swift",
    "neox/DYMineScreen.swift",
]

REQUIRED = {
    "Radius": ("small", "card", "panel", "capsule"),
    "Space": ("xs", "s", "m", "l", "xl", "page"),
    "Font": ("pageTitle", "sectionTitle", "rowTitle", "cardTitle", "body", "caption", "tiny"),
    "Palette": ("textPrimary", "textSecondary", "cardFill", "pageFill", "glassStroke", "glassTint",
                "onMedia", "onMediaSecondary", "danger", "success"),
}

problems: list[str] = []

if not TOKENS.exists():
    problems.append("缺 neox/DYDesignTokens.swift —— 没有单一真源，设计语言就只能靠人记")
else:
    tokens = TOKENS.read_text(encoding="utf-8")
    for group, names in REQUIRED.items():
        block = re.search(rf"enum {group} \{{(.*?)\n    \}}", tokens, re.S)
        if not block:
            problems.append(f"token 组 {group} 不存在")
            continue
        for name in names:
            if not re.search(rf"static (?:let|var) {name}\b", block.group(1)):
                problems.append(f"token 组 {group} 缺 {name}")

for relative in SURFACES:
    path = ROOT / relative
    if not path.exists():
        problems.append(f"{relative} 不存在（SURFACES 该更新了）")
        continue
    text = path.read_text(encoding="utf-8")
    code = "\n".join(line for line in text.splitlines()
                     if not line.strip().startswith(("//", "///")))
    if "DYDesign." not in code:
        problems.append(f"{relative} 没有用 DYDesign token（列进 SURFACES 却不接，等于没统一）")
    for match in re.finditer(r"Color\(hex:\s*0x([0-9A-Fa-f]{6})", code):
        problems.append(f"{relative} 里有裸十六进制色 0x{match.group(1)}：颜色要走语义 token")
    for match in re.finditer(r"cornerRadius:\s*(\d+(?:\.\d+)?)", code):
        if f"DYDesign.Radius" in match.group(0):
            continue
        problems.append(f"{relative} 里有裸圆角 {match.group(1)}：用 DYDesign.Radius.*")

# 落地台账必须在（用户给的手感/体验清单，逐条要有"落到哪儿"）
LEDGER = ROOT / "docs/interaction-principles.md"
if not LEDGER.exists():
    problems.append("缺 docs/interaction-principles.md —— 交互原则没有落地台账")
else:
    ledger = LEDGER.read_text(encoding="utf-8")
    for section in ("操作手感", "响应速度", "状态管理", "软件架构", "人机交互",
                    "信息架构", "视觉感知", "人体工学", "视觉工艺", "无障碍",
                    "AI 交互", "容错", "设计系统"):
        if section not in ledger:
            problems.append(f"台账缺「{section}」这一节")



# ---- 液玻璃（Mac 语言）必须有出处，且真的被列表页用上
tokens_text = TOKENS.read_text(encoding="utf-8") if TOKENS.exists() else ""
for need, why in (
    ("struct GlassBackdrop", "没有页面级玻璃底（GlassBackdrop）"),
    ("struct GlassRow", "没有行级玻璃卡（GlassRow）"),
    ("struct GlassBar", "没有导航栏玻璃（GlassBar）"),
    (".fill(.ultraThinMaterial)", "玻璃不是材质做的（纯色调不出液玻璃）"),
):
    if need not in tokens_text:
        problems.append(why)

GLASS_SURFACES = ["neox/DYSettingsScreen.swift", "neox/Features/DYFeature.swift",
                  "neox/DYSourceCenterScreen.swift", "neox/IM/DYIMChatListScreen.swift"]
for relative in GLASS_SURFACES:
    body = (ROOT / relative).read_text(encoding="utf-8") if (ROOT / relative).exists() else ""
    if "DYDesign.GlassBackdrop()" not in body:
        problems.append(f"{relative} 还没有换成玻璃底（列表还是系统分组灰）")


# ---- 弹层统一 + 深色玻璃校色
if "struct GlassSheet" not in tokens_text:
    problems.append("没有 GlassSheet：弹层材质还在各写各的")
if "userInterfaceStyle == .dark" not in tokens_text:
    problems.append("玻璃描边/染色没有按深浅两套走（深色下会发灰）")

# 弹层场景不许再用 regularMaterial（比 ultraThin 更"实"，压住内容）
for relative in ("neox/DYLibraryScreens.swift", "neox/DYMediaPlayerViews.swift",
                 "neox/DYOfflinePlaybackIndicator.swift", "neox/DYDMBanner.swift",
                 "neox/DYMessagesScreen.swift", "neox/Theme.swift"):
    body = (ROOT / relative).read_text(encoding="utf-8") if (ROOT / relative).exists() else ""
    if "regularMaterial" in body:
        problems.append(f"{relative} 还在用 regularMaterial（弹层统一到 ultraThinMaterial + GlassSheet）")


# ---- 玻璃"两种料" + 手感（参考 Liquid Glass 的 play material / spring ζ 0.42）
for need, why in (
    ("enum GlassMaterial", "没有把玻璃料做成枚举（会调出六种玻璃）"),
    ("case clear", "缺 clear（透）料"),
    ("case frosted", "缺 frosted（磨砂）料"),
    ("static let spring = Animation.spring(response: 0.42, dampingFraction: 0.42)",
     "没有统一的弹簧手感（ζ 0.42）"),
    ("struct Swell", "没有按压鼓包（swell）"),
):
    if need not in tokens_text:
        problems.append(why)

# 至少两个地方真的用上了 swell（否则手感只是定义）
swell_users = [p for p in (ROOT / "neox").rglob("*.swift")
               if "DYDesign.Swell()" in p.read_text(encoding="utf-8", errors="replace")]
if len(swell_users) < 2:
    problems.append(f"只有 {len(swell_users)} 处用 Swell：手感要落在真实控件上")

if problems:
    print(f"设计语言判据：{len(problems)} 个问题")
    for problem in problems[:20]:
        print("  ✗ " + problem)
    sys.exit(1)
print(f"设计语言判据：{len(REQUIRED)} 组 token 齐全，{len(SURFACES)} 个页面已接 token")
