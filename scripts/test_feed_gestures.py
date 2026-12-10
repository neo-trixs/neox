#!/usr/bin/env python3
"""判据：推荐页的手势三条底线。

真机上暴露过的问题，全部来自"手势之间互相抢"：
  1. **上下滑必须能翻视频**：页内任何附加手势都不许独占手势区。
     一个 `.onLongPressGesture`（独占）就能把外层纵向翻页吃掉 ——
     表现是"上下划不动"，而代码看起来一切正常。
  2. 单击「推荐」标签（已经在推荐页上）= 刷新，不是什么都不做。
  3. 底栏是 推荐 / 信息 / 我：信息必须能收私信并直接回复（入口与「我 → 信息」双通道都通）。
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PAGES = (ROOT / "neox/DYVideoPages.swift").read_text(encoding="utf-8")
FEED = (ROOT / "neox/DYUpstreamFeedScreen.swift").read_text(encoding="utf-8")
TAB = (ROOT / "neox/DYBottomTab.swift").read_text(encoding="utf-8")
MINE = (ROOT / "neox/DYMineScreen.swift").read_text(encoding="utf-8")
ACCOUNTS = (ROOT / "neox/DYAccounts.swift").read_text(encoding="utf-8")

problems: list[str] = []

# 1. 页内不许有独占式长按/拖拽（会吃掉翻页）
code = "\n".join(line for line in PAGES.splitlines() if not line.strip().startswith("//"))
if ".onLongPressGesture(" in code:
    problems.append("DYVideoPage 用了独占的 onLongPressGesture：会把上下翻页的拖拽吃掉（改成 simultaneousGesture）")
if "simultaneousGesture(" not in code:
    problems.append("长按没有用 simultaneousGesture：与翻页手势必有一个失灵")

# 2. 点「推荐」= 刷新
if "refreshRecommend()" not in FEED:
    problems.append("点已经在的「推荐」标签没有刷新动作")
if "feed.items = []" not in FEED:
    problems.append("刷新没有清掉当前列表（会变成「又插一批」而不是刷新）")

# 3. 底栏 = 推荐 / 我，信息入口移到「我」
if "case recommend, mine" not in TAB:
    problems.append("底栏应为 首页/我（消息标签已移除）")
if "dyOpenMessages" not in ACCOUNTS:
    problems.append("没有 dyOpenMessages 通知：信息标签移除后就没入口了")
if "dyOpenMessages" not in MINE:
    problems.append("「我」里没有信息入口")
# 底栏常驻：不许因为评论/沉浸/盖层而消失
if "if tab != .live, !commentsOpen, !immersiveOn" in FEED:
    problems.append("底栏还会因为评论/沉浸而消失（用户口径：底栏常驻）")

if "publisher(for: .dyOpenMessages)" not in FEED:
    problems.append("宿主页没有监听 dyOpenMessages：点了打不开信息页")



# ---- 右栏只两个 + 面板给全（裁决 001：docs/decisions/001-video-rail.md）
rail = re.search(r"private func railSlots\(_ fg: Color\) -> \[DYRailSlot\] \{(.*?)\n    \}", PAGES, re.S)
if not rail:
    problems.append("找不到 railSlots：右栏动作没法核")
else:
    slots = re.findall(r'DYRailSlot\(id: "([^"]+)"', rail.group(1))
    want = ["douyin.like", "douyin.comments", "douyin.collect", "douyin.share"]
    if slots != want:
        problems.append(f"右栏应为 {want}（高频四件），实际 {slots}")

panel = (ROOT / "neox/DYVideoLongPressPanel.swift").read_text(encoding="utf-8")
# 长按面板只留两件事：下载 + 不感兴趣（用户口径）
for need in ("douyin.save", "douyin.dislike"):
    if f'accessibilityIdentifier("{need}")' not in panel:
        problems.append(f"长按面板缺 {need}")
for gone in ("douyin.like", "douyin.comments", "douyin.collect", "douyin.share"):
    if f'accessibilityIdentifier("{gone}")' in panel:
        problems.append(f"长按面板不该再有 {gone}（它属于右栏，高频动作塞面板反而更难找）")


# ---- 底栏常驻：消息 / 我 必须是**嵌入**，不能是 fullScreenCover（盖层之上画不出底栏）
for cover in ("fullScreenCover(isPresented: $showMine", "fullScreenCover(isPresented: $showMessages"):
    if cover in FEED:
        problems.append(f"「{cover.split('$')[-1]}」还是全屏盖层：底栏会被它盖住（用户口径：底栏常驻）")
for need, why in (("coverLayers", "没有嵌入层（消息/我 应该嵌入在内容层里）"),
                  ("if showMessages {", "消息页没有嵌入到内容层"),
                  ("if showMine {", "「我」没有嵌入到内容层")):
    if need not in FEED:
        problems.append(why)
# 底栏要画在这两页之后（顺序错了就被压住）
i_msgs = FEED.find("coverLayers")
i_bar = FEED.find("DYBottomTabBar(selected:")
if i_msgs == -1 or i_bar == -1 or i_bar < i_msgs:
    problems.append("底栏没有画在消息/我之后：会被压在下面")


# ---- 上下滑切视频：iOS 16 没有分页吸附，必须自己按位移判定翻页
PAGER = (ROOT / "neox/DYFeedPager.swift").read_text(encoding="utf-8")
for need, why in (
    ("func step(by delta: Int)", "没有整页翻页的实现（step）"),
    ("abs(value.translation.height) > 60", "没有竖向位移阈值判定"),
    ("jumpToken &+= 1", "翻页没有走既有的 jump 通道（会与小窗/预加载错位）"),
):
    if need not in PAGER:
        problems.append(why)

# ---- 设置里不许有重复分组、不许有「推荐」分组（开关都在功能中心）
SETTINGS = (ROOT / "neox/DYSettingsScreen.swift").read_text(encoding="utf-8")
if SETTINGS.count('Text("播放")') > 1:
    problems.append("设置里有多个「播放」分组（重复设置冗余）")
if 'Text("推荐")' in SETTINGS:
    problems.append("设置里还有「推荐」分组（用户要求移除）")
if "feedAds = true" in SETTINGS:
    problems.append("广告开关默认还是 true（要求默认去广告）")

if problems:
    print(f"推荐页手势判据：{len(problems)} 个问题")
    for p in problems:
        print("  ✗ " + p)
    sys.exit(1)
print("推荐页手势判据：上下滑翻页不被长按抢占 · 单击推荐即刷新 · 底栏 推荐/信息/我 且信息双通道入口")
