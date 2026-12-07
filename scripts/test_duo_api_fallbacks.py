#!/usr/bin/env python3
"""静态门：`#if NEOX_DUO_APIS` 不许把视图/内容整段吃掉而没有 `#else` 兜底。

为什么需要这一条（2026-12-07 真机复现）：
    NEOX_DUO_APIS 默认不定义（CI 的 Xcode 26 编不过 iOS 27.1 API）。当初把 Duo 专属代码
    换成 `#if NEOX_DUO_APIS` 时，一批「整个 body 就是这一块」的地方没留 `#else`：

        var body: some View {
            #if NEOX_DUO_APIS
            ... 新界面 ...
            #endif          ← 少了 #else content
        }

    编译能过（EmptyView 合法），测试也能过（没有断言「根视图有东西」），
    但装出来的 App 整屏空白。改前实测 12 处，最致命的两处：
      · DYHingeStateRoot —— 挂在 App 根视图上的 modifier，吃掉整个 App 的 content
      · DouyinFeedScreen —— 根视图本身

判据（两条，都是对源码文本的静态检查，不联网、不编译）：
    1. 通用：`#if NEOX_DUO_APIS` 若是某个花括号块的**唯一内容**（上一行以 `{` 结尾、
       `#endif` 下一行就是 `}`）且没有 `#else` ⇒ 判红。这就是「整段被裁掉」的形状。
    2. 具名：几个关键面（根视图、视频页、信息页、各 ViewModifier）里必须找到 `#else`
       兜底分支；它们即使不是唯一内容、也不能只留 `#else` 里的空。
"""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
MACRO = "#if NEOX_DUO_APIS"

# 具名面：(文件, 声明锚点, 说明)
NAMED_SURFACES = [
    ("neox/DYClassicFeedScreens.swift", "struct DouyinFeedScreen: View",
     "首页根视图：没有 #else 就是白屏"),
    ("neox/DYVideoPages.swift", "struct DYVideoPage: View",
     "视频页：没有 #else 视频区是空的"),
    ("neox/DYMessagesScreen.swift", "private var messageContent: some View",
     "信息页左/右分栏：没有 #else 聊天页空白"),
    ("neox/DouyinDuoLayout.swift", "struct DYAdaptiveActionRail",
     "右侧功能栏：没有 #else 整条栏不渲染"),
    ("neox/DouyinDuoLayout.swift", "struct DYRailReservedNudge",
     "折痕避让：没有 #else 被包住的 content 消失"),
    ("neox/DouyinDuoLayout.swift", "func dyCommentStatusVisibility",
     "评论状态栏：没有 #else 返回空视图"),
    ("neox/DouyinDuoLayout.swift", "struct DYCommentBarPolicy",
     "评论竖栏策略：没有 #else content 消失"),
    ("neox/DouyinDuoLayout.swift", "struct DYStandaloneBarPolicy",
     "独立页导航栏策略：没有 #else content 消失"),
    ("neox/DouyinDuoLayout.swift", "struct DYHingeStateRoot",
     "挂在 App 根上的铰链 modifier：没有 #else 整个 App 不渲染"),
    ("neox/DYNavigationDock.swift", "struct DYSystemTabBar",
     "系统 Tab 栏：没有 #else 主页/信息页/我的页不渲染"),
    ("neox/DYSearchPresentation.swift", "struct DYSearchBackToolbar",
     "搜索返回按钮：没有 #else 搜索页没返回"),
    ("neox/DYLiveChrome.swift", "func onLiveHingeChange",
     "直播铰链回调：没有 #else 吞掉直播间画面"),
]


def block_of(source: str, marker: str) -> str:
    """取 marker 之后的第一个花括号块（含块本身）。"""
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    i = opening + 1
    while depth:
        if i >= len(source):
            raise AssertionError("unbalanced braces after " + marker)
        depth += (source[i] == "{") - (source[i] == "}")
        i += 1
    return source[opening:i]


def macro_blocks(lines):
    """产出 (start, end, has_else)：`#if NEOX_DUO_APIS` 的行区间（0 基，end 是 #endif 行）。"""
    for i, line in enumerate(lines):
        if not line.strip().startswith(MACRO):
            continue
        depth = 0
        has_else = False
        for j in range(i, len(lines)):
            token = lines[j].strip()
            if token.startswith("#if"):
                depth += 1
            elif token.startswith("#endif"):
                depth -= 1
                if depth == 0:
                    yield i, j, has_else
                    break
            elif token.startswith("#else") and depth == 1:
                has_else = True


class DuoApiFallbackTests(unittest.TestCase):
    def test_macro_never_swallows_a_whole_brace_block(self):
        """整块只有 #if 内容、没有 #else ⇒ 该块编译出来是空的（视图就是白屏）。"""
        bad = []
        for path in sorted((ROOT / "neox").glob("*.swift")):
            lines = path.read_text().split("\n")
            for start, end, has_else in macro_blocks(lines):
                if has_else or start == 0:
                    continue
                before = lines[start - 1].strip()
                after = lines[end + 1].strip() if end + 1 < len(lines) else ""
                if before.endswith("{") and after == "}":
                    bad.append(f"{path.relative_to(ROOT)}:{start + 1}（前一行 {before[-40:]!r}）")
        self.assertEqual([], bad, "这些位置整段被 NEOX_DUO_APIS 吃掉且没有 #else 兜底：\n  " + "\n  ".join(bad))

    def test_named_surfaces_keep_a_fallback(self):
        """关键面必须显式写出降级分支（不是靠「恰好还有别的内容」）。"""
        missing = []
        for rel, anchor, why in NAMED_SURFACES:
            source = (ROOT / rel).read_text()
            if anchor not in source:
                missing.append(f"{rel}: 找不到锚点 {anchor!r}（改名了就把本门一起改）")
                continue
            body = block_of(source, anchor)
            if MACRO not in body:
                continue  # 该面已经没有 Duo 分支，无需兜底
            lines = body.split("\n")
            if not any(has_else for _, _, has_else in macro_blocks(lines)):
                missing.append(f"{rel}: {anchor} —— {why}")
        self.assertEqual([], missing, "缺 #else 降级分支：\n  " + "\n  ".join(missing))

    def test_root_view_renders_outside_the_macro(self):
        """根视图必须有一句在宏之外就能编进来的子视图（哪怕宏定义了也只多不少）。"""
        source = (ROOT / "neox/DYClassicFeedScreens.swift").read_text()
        body = block_of(source, "struct DouyinFeedScreen: View")
        self.assertIn("DYUpstreamFeedScreen(bridge: shared.bridge, feed: shared.feed)", body)
        # 宏之外的那一份：把 #if/#else/#endif 三行都去掉后仍要能找到调用
        outside = re.sub(r"^\s*#(if|else|endif).*$", "", body, flags=re.M)
        self.assertGreaterEqual(outside.count("DYUpstreamFeedScreen("), 2,
                                "根视图在非 Duo 构建下必须落到 DYUpstreamFeedScreen")


if __name__ == "__main__":
    unittest.main(verbosity=2)
