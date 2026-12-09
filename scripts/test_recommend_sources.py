#!/usr/bin/env python3
"""判据：推荐流只推「能加载的 抖音 / B 站 / 小红书」。

用户口径两句话，缺一不可：
  1. 推荐流里只该有 抖音 / B 站 / 小红书 —— 公版书、电台、资讯不进推荐流；
  2. 只推**能加载的**：视频/音频必须有直链，图/文必须有原站地址，
     否则用户点下去就是一张死卡（比不推更糟）。

这条判据同时看住第三个事实：**取不到的源要如实缺席**而不假装。
小红书现在拿不到内容（签名 + JS 现拉），所以它在名单里但会被数据层自然剔除，
并且数据源页要写明原因。
"""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MEDIA = (ROOT / "neox/DYMediaSource.swift").read_text(encoding="utf-8")
FEED = (ROOT / "neox/DYFeedModel.swift").read_text(encoding="utf-8")

problems: list[str] = []

# 1. 名单 = 恰好这三家
if 'static let allowed: Set<String> = ["douyin", "bilibili", "xiaohongshu"]' not in MEDIA:
    problems.append("DYRecommendSources.allowed 不是 抖音/B站/小红书 三家（多一家少一家都算跑偏）")

# 2. 可加载判定存在，且按类型分（视频音频要直链、图文要原站）
for need, why in (
    ("static func isLoadable(", "没有「能不能加载」的判定"),
    ("case .video, .audio:", "没有按类型区分可加载（视频音频必须直链）"),
    ("case .image, .text:", "图文也必须要求原站/封面地址"),
    ('url.hasPrefix("http")', "直链没校验协议（空串/相对路径会当成功）"),
):
    if need not in MEDIA:
        problems.append(why)

# 3. 合并时真的用上了（不然判定只是一段死代码）
if "DYRecommendSources.accepts($0)" not in FEED:
    problems.append("合并外部源时没有用 DYRecommendSources.accepts 过滤：不可加载的条目还会进推荐流")

# 4. 取不到的源要如实说明，不许静默
if "xiaohongshu" not in MEDIA.split("unwired")[-1]:
    problems.append("小红书没有出现在「未接通」名单里（静默缺席 = 用户以为漏了）")
if "noteIds" not in MEDIA and "签名" not in MEDIA:
    problems.append("小红书未接通的原因没写清（签名 / 取不到内容）")

if problems:
    print(f"推荐流判据：{len(problems)} 个问题")
    for p in problems:
        print("  ✗ " + p)
    sys.exit(1)
print("推荐流判据：只推 抖音/B站/小红书 的可加载条目（取不到的源如实缺席并写明原因）")
