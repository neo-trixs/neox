#!/usr/bin/env python3
"""判据：视频播放只有**一套**分页/起播机制，所有入口都走它。

为什么单列一条（用户原话）：「点击推荐页用户主页，播放视频保持和推荐界面一致的播放机制，
现在无法正确播放」。这不是某一行代码错，而是**两套实现并存**：
  · 推荐页走 `DYFeedPager`（滚动收尾 → 判定当前条 → 起播，时机自己算）
  · 作者主页/收藏/我的 走进来的 `DYListPlayer` 另一套 `ScrollView + DYPagerStack`

第二套在「全屏 cover 打开」这个场景下拿不到收尾事件，`currentID` 永远不切 ⇒
封面在、播放器不起播。两套代码都在，就会反复这种"某个入口点进来不播"。

判据管三件事：
  1. `DYListPlayer` 必须用 `DYFeedPager`（和推荐同一条路径），不许再出现第二套分页；
  2. 作者主页的作品必须进 `DYListPlayer`（而不是自己拼一个播放器）；
  3. 视频页 `DYVideoPage` 只允许由 `DYFeedPager` 的 page 闭包产出 —— 新入口直接复用。

Run: python3 scripts/test_playback_consistency.py
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(relative: str) -> str:
    return (ROOT / relative).read_text(encoding="utf-8")


def main() -> int:
    problems: list[str] = []

    list_player = read("neox/DYListPlayer.swift")
    author = read("neox/DYAuthorScreen.swift")
    feed_pager = read("neox/DYFeedPager.swift")

    # 1. 一套分页器
    if "DYFeedPager(" not in list_player:
        problems.append("DYListPlayer 没有用 DYFeedPager：又多了一套分页/起播实现")
    for forbidden in ("DYPagerStack(", "ddScrollPosition(", "ddScrollTargetBehaviorPaging()"):
        # 允许出现在注释里（说明历史），不允许出现在代码里
        code = "\n".join(line for line in list_player.splitlines()
                         if not line.strip().startswith(("//", "///")))
        if forbidden in code:
            problems.append(f"DYListPlayer 里还留着第二套分页：{forbidden}（recommend 用的是 DYFeedPager）")

    # 「当前条」必须由分页器判（page 闭包第二个参数），不能在页面里自己再算一遍
    if not re.search(r"page\(item, insets: insets, isCurrentItem: isCurrentItem\)", list_player):
        problems.append("DYListPlayer 的当前条不是由分页器判出来的（会在 cover 里永远不起播）")
    if "item.id == playback.currentID" in "\n".join(
            line for line in list_player.splitlines() if not line.strip().startswith("//")):
        problems.append("DYListPlayer 里还在用 `item.id == playback.currentID` 自算当前条")

    # 2. 作者主页的作品进同一个播放器
    if "DYListPlayer(" not in author:
        problems.append("作者主页没有用 DYListPlayer 播作品（自己拼播放器就会各走各的）")
    if "DYListPlayback(" not in author:
        problems.append("作者主页没有把作品列表交给 DYListPlayback")

    # 3. 分页器是唯一出口：DYFeedPager 的 page 闭包带「是不是当前条」
    if "(DYAweme, Bool) -> Page" not in feed_pager:
        problems.append("DYFeedPager 的 page 闭包没有「是不是当前条」这一维（各页面只能自己猜）")
    if "DYPagingSpeedBridge" not in feed_pager:
        problems.append("DYFeedPager 没接 DYPagingSpeedBridge（起播时机不在这里判）")

    if problems:
        print(f"播放一致性判据：{len(problems)} 个问题")
        for problem in problems:
            print("  ✗ " + problem)
        return 1
    print("播放一致性判据：0 个问题（推荐 / 作者主页 / 收藏 / 离线库同一套分页与起播）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
