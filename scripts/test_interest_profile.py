#!/usr/bin/env python3
"""判据：「不感兴趣」必须**留下后果**，而不是只把当前这条删掉。

用户原话：「增加视频的不感兴趣的按钮，下次不再推送此类视频」。
现在的实现里，点「不感兴趣」只做两件事：从当前列表拿掉、发一次抖音接口请求。
这两件都不够：
  · 接口只在**登录态**下影响账号侧推荐，没登录等于白发；
  · 它只作用于服务端下一次下发 —— 本地已排好的列表、本地缓存、以及
    「同一个作者换了条新视频」照样会回来；
  · 重启 App 之后，本地什么都不知道。

所以这条判据钉三件事：
  1. 有负反馈的存储层（DYDislikeLedger）：落盘、有上限、会过期；
  2. 它挂在**入列表的唯一漏斗**上（DYFeedModel.allowedRecommendations），不是某个分支；
  3. 两个「不感兴趣」入口（推荐页 / 作者主页·收藏播放器）都真的记录。

Run: python3 scripts/test_interest_profile.py
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read(relative: str) -> str:
    return (ROOT / relative).read_text(encoding="utf-8")


def code_of(text: str) -> str:
    return "\n".join(line for line in text.splitlines()
                     if not line.strip().startswith(("//", "///")))


def main() -> int:
    problems: list[str] = []

    profile_path = ROOT / "neox/DYDislikeLedger.swift"
    if not profile_path.exists():
        print("不感兴趣判据：缺 neox/DYDislikeLedger.swift（负反馈没地方存）")
        return 1
    profile = code_of(profile_path.read_text(encoding="utf-8"))

    # 1. 存储层
    for required, why in (
        ("static let storageKey", "没有存储键 = 重启就忘"),
        ("maxRecords", "没有条数上限 = UserDefaults 会无限长"),
        ("static let ttl", "没有过期时间 = 三个月前不喜欢的现在还挡着"),
        ("func record(", "没有写入入口"),
        ("func blocks(", "没有判定入口"),
        ("secUid ?? item.author.uid", "作者信号没取到（只按视频 id 记，换个视频就失效）"),
        ("hashtagNames", "没记话题标签（同类视频还是会被推）"),
    ):
        if required not in profile:
            problems.append(f"DYDislikeLedger 缺 {required}：{why}")

    # 2. 挂在入列表的漏斗上
    feed_model = code_of(read("neox/DYFeedModel.swift"))
    funnel = re.search(r"func allowedRecommendations\([^)]*\)[^{]*\{(.*?)\n    \}", feed_model, re.S)
    if not funnel:
        problems.append("DYFeedModel 里找不到 allowedRecommendations（入列表的漏斗被改名了？）")
    elif "DYDislikeLedger.blocks" not in funnel.group(1):
        problems.append("负反馈没挂在 allowedRecommendations 上：只挡某个分支 = 换个入口又推回来")

    # 3. 两个入口都记录
    if "DYDislikeLedger.record" not in code_of(read("neox/DYRecommendFeedHost.swift")):
        problems.append("推荐页点「不感兴趣」没有记录负反馈")
    if "DYDislikeLedger.record" not in code_of(read("neox/DYListPlayer.swift")):
        problems.append("作者主页/收藏的播放器没有记录负反馈")
    if "onDislike:" not in code_of(read("neox/DYListPlayer.swift")):
        problems.append("DYListPlayer 没把 onDislike 传给视频页 = 那个按钮根本不出现")

    # 按钮本身
    panel = code_of(read("neox/DYVideoOptionsPanel.swift"))
    if "douyin.dislike" not in panel:
        problems.append("视频面板里没有「不感兴趣」按钮（标识 douyin.dislike）")

    if problems:
        print(f"不感兴趣判据：{len(problems)} 个问题")
        for problem in problems:
            print("  ✗ " + problem)
        return 1
    print("不感兴趣判据：0 个问题（落盘 + 入列表漏斗 + 两个入口都记）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
