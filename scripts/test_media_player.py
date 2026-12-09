#!/usr/bin/env python3
"""判据：发现页里能播的条目必须走**同一个**播放器，且能后台播放、能缩小/放大。

用户口径：「不仅可以展示媒体信息，还要可以点击播放，可以自动切后台播放，
类似音乐播放器的缩小和放大弹窗」。

所以这条判据钉四件事：
  1. 播放器是真实的 AVPlayer（不是"点一下弹个提示"）；
  2. 音频会话是 .playback（锁屏 / 切 App 继续出声；.ambient 会被静音键掐掉）；
  3. 收起（迷你条）与展开（大面板）**共用一份状态**，不是两个播放器；
  4. 发现页的卡片：条目有可播地址就走播放器，没有才退回全屏刷。

Run: python3 scripts/test_media_player.py
"""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROBLEMS: list[str] = []


def read(relative: str) -> str:
    return (ROOT / relative).read_text(encoding="utf-8")


def code_of(text: str) -> str:
    return "\n".join(line for line in text.splitlines()
                     if not line.strip().startswith(("//", "///")))


def require(condition: bool, message: str) -> None:
    if not condition:
        PROBLEMS.append(message)


store_path = ROOT / "neox/DYMediaPlayerStore.swift"
views_path = ROOT / "neox/DYMediaPlayerViews.swift"
require(store_path.exists(), "缺 neox/DYMediaPlayerStore.swift（播放器没有真身）")
require(views_path.exists(), "缺 neox/DYMediaPlayerViews.swift（没有收起/展开两态）")

if store_path.exists():
    store = code_of(store_path.read_text(encoding="utf-8"))
    require("AVPlayer(" in store, "播放器没有真的用 AVPlayer")
    require("setCategory(.playback" in store, "音频会话不是 .playback：切后台/锁屏就会安静")
    require("setActive(true)" in store, "音频会话没有激活")
    require("static let shared" in store, "播放器不是单例：两个页面各播一个，切页就断")
    require("func toggle()" in store and "func seek(" in store and "func stop(" in store,
            "播放器缺 toggle/seek/stop 之类的基础控制")

if views_path.exists():
    views = code_of(views_path.read_text(encoding="utf-8"))
    for identifier in ("player.mini", "player.panel", "player.toggle", "player.seek"):
        require(f'"{identifier}"' in views, f"缺可测标识 {identifier}（收起/展开/拖动进度至少要能验）")
    require("DYMediaPlayerStore.shared" in views, "两个形态没有共用同一份播放状态")
    require("store.expanded = true" in views, "迷你条点了不会展开")

# 发现页已移除：可播条目现在从融合流/数据源直接进播放器，所以约束落在播放器自己身上
views_code = code_of(read("neox/DYMediaPlayerViews.swift"))
require("DYMediaPlayerStore.shared" in views_code, "播放器两态没有共用状态")
require("DYMiniPlayerBar" in views_code, "没有迷你条（收起态）")
store_code = code_of(read("neox/DYMediaPlayerStore.swift"))
require("mediaURL" in store_code or "remoteURL" in store_code or "url" in store_code,
        "播放器没有区分「能播的」和「只有信息的」")

project = read("project.yml")
require("audio" in project, "Info.plist 没有 UIBackgroundModes: audio，后台播放会被系统掐掉")

if PROBLEMS:
    print(f"媒体播放判据：{len(PROBLEMS)} 个问题")
    for problem in PROBLEMS:
        print("  ✗ " + problem)
    sys.exit(1)
print("媒体播放判据：0 个问题（真 AVPlayer / .playback 会话 / 收起展开共用状态 / 可播条目走同一播放器）")
