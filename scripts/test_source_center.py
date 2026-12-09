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
require("case recommend, discover, messages, mine" in tabs,
        "底栏顺序不是 推荐 / 发现 / 信息 / 我（顺序即主张：第一眼是内容）")
for title in ('case .recommend: "推荐"', 'case .discover: "发现"',
              'case .messages: "信息"', 'case .mine: "我"'):
    require(title in tabs, f"底栏标题没对上：{title}")

feed_screen = read(ROOT / "neox/DYUpstreamFeedScreen.swift")
require("DYBottomTabBar(selected: .recommend" in feed_screen,
        "底栏默认选中项还是旧的（打开 App 应该落在「推荐」）")
require("case .recommend:" in feed_screen,
        "底栏「推荐」没接线：点它应该关掉盖层回到视频流")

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


# ---- 高度：三个标签页共用同一套骨架（大标题 + 同底色 + 右上角动作）
# 少一处，用户就会觉得"这三个页面不是一个 App"。
tabs_spec = {
    "发现": ("neox/DYDiscoverScreen.swift", 'navigationBarTitleDisplayMode(.large)'),
    "信息": ("neox/IM/DYIMChatListScreen.swift", 'navigationBarTitleDisplayMode(.large)'),
    "我": ("neox/DYMineScreen.swift", 'navigationBarTitleDisplayMode(.large)'),
}
# ---- 「我」是两级：一级是登录的多平台账号列表，点进去才是某个平台的主页（用户口径）
mine = read(ROOT / "neox/DYMineScreen.swift")
require("enum DYMineStage" in mine and "case accounts" in mine and "case profile" in mine,
        "「我」没有分成两级（账号列表 → 个人主页）")
require('accessibilityIdentifier("mine.accounts.list")' in mine,
        "「我」的第一级不是账号列表（又直接把抖音主页当一级了）")
require('accessibilityIdentifier("mine.account.bilibili")' in mine,
        "账号列表里没有第二个平台（多平台账号根本没地方列）")

# ---- 只下发「验证过能用」的源：其余源数据加载失败，先下架
media = read(ROOT / "neox/DYMediaSource.swift")
require("enum DYSourcePolicy" in media, "没有源可用性清单（下架的源依旧会下发内容）")
require("\"douyin\"" in media, "可用源里必须包含抖音（它是现在唯一能播的）")
require("DYSourcePolicy.isLive" in media, "加载 media_feed.json 时没按可用性过滤")

for label, (path, marker) in tabs_spec.items():
    text = read(ROOT / path)
    require(bool(text), f"「{label}」页找不到：{path}")
    require(marker in text, f"「{label}」页不是大标题（三个标签页骨架要一致）")
    require("dyIMPresentation(scheme)" in text or "dyIMPresentation" in text,
            f"「{label}」页没注入统一的 presentation（颜色会各走各的）")
    require("listBackground" in text or "defaultBackground" in text
            or "NavigationStack" in text,
            f"「{label}」页没有统一底色")

# 开关"关了要真关"：真机上暴露过一次（开关只写偏好、没人读它）



def check_toggle_takes_effect() -> list[str]:
    """「数据源」的开关必须真的能关掉数据。

    真机上暴露的 bug：开关把 enabled 写进偏好，但**没有任何地方读它** ——
    用户关掉 B 站/小红书，发现页还是照样出现。判据钉住两件事：
      1. 偏好有读口 DYSourcePreferenceStore.isEnabled；
      2. DYMediaStore.load() 与外部源取数都用它过滤（单一过滤点，不靠各处自觉）。
    """
    problems: list[str] = []
    store = (ROOT / "neox/DYMediaSource.swift").read_text(encoding="utf-8")
    center = (ROOT / "neox/Models/DYSourcePreferenceStore.swift").read_text(encoding="utf-8")
    remote = (ROOT / "neox/DYRemoteSourceStore.swift").read_text(encoding="utf-8")
    if "static func isEnabled(" not in center:
        problems.append("DYSourcePreferenceStore 没有 isEnabled 读口（开关写了没人读）")
    if "DYSourcePreferenceStore.isEnabled($0.sourceID)" not in store:
        problems.append("DYMediaStore.load() 没有按偏好过滤：关掉的源还会出数据")
    if "DYSourcePreferenceStore.isEnabled($0.sourceID)" not in remote:
        problems.append("外部源取数没有按偏好过滤：关掉的源还会被拉")
    return problems


problems += check_toggle_takes_effect()

if problems:
    print(f"数据源判据：{len(problems)} 个问题")
    for p in problems:
        print("  ✗ " + p)
    raise SystemExit(1)
print("数据源判据：三页骨架一致 · 数据源开关能真关")
