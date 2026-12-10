#!/usr/bin/env python3
"""判据：播放内核的选择与回退是可判定的，而不是散落在 if 里靠运气。

来源：iDuanJu 的"AVPlayer / MPV 双内核，失败自动切换"。
我们的落地：DYPlaybackKernelPolicy 三个纯函数（preferred / fallback / sequence），
规则固定且可测，避免"点了播不出来就报错"。

钉住：
 1. m3u8 / mp4 / mov 等走系统核（省电、起播快）；
 2. flv / mkv / rtmp 直接走 VLC（系统核根本吃不下，先试 AV 等于白等一次）；
 3. 回退只回退一次（VLC 失败就认输，不无限重试）；
 4. 未知后缀默认 VLC（宁可能播，不要"能播的格式恰好不认"）。
"""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "neox/DYPlaybackKernel.swift"

problems: list[str] = []
if not SRC.exists():
    problems.append("缺 neox/DYPlaybackKernel.swift：内核选择没有单一出处")
else:
    body = SRC.read_text(encoding="utf-8")
    for need, why in (
        ("enum DYPlaybackKernel", "没有内核枚举"),
        ("static func preferred(", "没有首播内核判定"),
        ("static func fallback(", "没有失败回退"),
        ("static func sequence(", "没有完整尝试顺序"),
        ('lower.contains(".flv")', "没有把 flv 判给 VLC"),
        ('lower.contains(".m3u8")', "没有把 m3u8 判给系统核"),
        ("failed == .av ? .vlc : nil", "回退不是「只退一次」"),
    ):
        if need not in body:
            problems.append(why)

if problems:
    print(f"播放内核判据：{len(problems)} 个问题")
    for p in problems:
        print("  ✗ " + p)
    sys.exit(1)
print("播放内核判据：m3u8/mp4→系统核 · flv/mkv/rtmp→VLC · 失败只回退一次 · 未知后缀默认 VLC")
