#!/usr/bin/env python3
"""数据源中心 + 三标签结构判据。

这一层是「App 的主张」所在，光有界面不算数，四件事必须同时成立：
  1. 底栏顺序 发现 / 信息 / 我 —— 顺序就是产品主张
  2. 每个数据源能单独做连通性测试，且能一键全测
  3. 每个源能选身份（匿名 / 账号），选择要落盘
  4. 融合流真的去重 + 排序（不是把 JSON 顺序铺出来）
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
problems: list[str] = []


def read(path: Path) -> str:
    return path.read_text() if path.exists() else ""


def require(condition: bool, message: str) -> None:
    if not condition:
        problems.append(message)


tabs = read(ROOT / "neox/DYBottomTab.swift")
require("case discover, messages, mine" in tabs,
        "底栏顺序不是 发现 / 信息 / 我（顺序即主张）")
for title in ('case .discover: "发现"', 'case .messages: "信息"', 'case .mine: "我"'):
    require(title in tabs, f"底栏标题没对上：{title}")

feed_screen = read(ROOT / "neox/DYUpstreamFeedScreen.swift")
require("DYBottomTabBar(selected: .discover" in feed_screen,
        "底栏默认选中项还是旧的（打开 App 应该落在「发现」）")

center = read(ROOT / "neox/DYSourceCenterScreen.swift")
require(bool(center), "缺数据源中心页")
require('accessibilityIdentifier("source.test.\\(source.id)")' in center,
        "数据源没有单独的连通性测试键")
require('accessibilityIdentifier("source.test.all")' in center, "没有「全部测试」")
require("httpMethod = \"HEAD\"" in center and "timeoutInterval" in center,
        "连通性测试必须是带超时的轻量请求（GET 整页会把一批源拖死）")
require('accessibilityIdentifier("source.auth.\\(source.id)")' in center,
        "每个源不能单独选身份（匿名 / 账号）")
require("DYSourcePreferenceStore.save" in center, "源配置没落盘（重开就丢）")
require("NSURLErrorTimedOut" in center, "失败原因没有分类（只显示一串英文错误码等于没说）")

settings = read(ROOT / "neox/DYSettingsScreen.swift")
require('accessibilityIdentifier("settings.sources")' in settings,
        "「我」里没有数据源入口")

discover = read(ROOT / "neox/DYDiscoverScreen.swift")
require("DYDiscoverDedupe.collapse(" in discover, "融合流没去重（多个源收录同一部片子会重复出现）")
require("DYDiscoverRank.rank(" in discover, "融合流没走推荐排序")
require("recommend = true" in discover, "默认视图不是推荐（混排）")
require('accessibilityIdentifier("discover.search")' in discover, "搜索键不在右上角")
require("ForEach(availableKinds)" in discover, "筛选器仍在罗列没有数据的类型")

# 登录/匿名双身份必须在两处都可见：发现页与数据源中心
account = read(ROOT / "neox/Account/DYIdentity.swift")
require("DYIdentityStore.load()" in discover and "DYIdentityStore.load()" in center,
        "匿名/登录身份没有同时出现在发现页与数据源中心")
require("buvid" in account, "匿名身份缺 buvid（服务端会当新设备）")

if problems:
    print(f"数据源判据：{len(problems)} 个问题")
    for p in problems:
        print("  ✗ " + p)
    sys.exit(1)
print("数据源判据：0 个问题（标签顺序 / 单源测试 / 全量测试 / 身份选择 / 落盘 / 去重 / 排序）")
