#!/usr/bin/env python3
"""功能中心（一张表 + 一堆开关）的判据。

参考的那几份抖音插件（DY778 / DYins / HJJHelper）共同骨架就是「主模块 + 功能表 + 键名带版本」，
但它们的弱点也一样：开关一堆，**有的根本没接线**，点了没反应也没人知道。
这条门就是防这个：

  1. 每个登记项的 `id` / `key` 唯一；
  2. 有 `key` 的项，那个键必须**在别处真被读过**（catalog 文件之外出现这个字符串字面量），
     否则它就是装饰品 ⇒ 红；
  3. 标了 `planned` 的项不许带 key（不然会误以为能开）。
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CATALOG = ROOT / "neox/Features/DYFeature.swift"

ENTRY = re.compile(
    r'DYFeature\(\s*id:\s*"(?P<id>[^"]+)"(?P<body>.*?)\)\s*,?\s*(?://[^\n]*)?\n',
    re.S,
)
KEY = re.compile(r'key:\s*"([^"]+)"')
PLANNED = re.compile(r'planned:\s*"([^"]+)"')


def entries() -> list[dict]:
    text = CATALOG.read_text()
    out = []
    for match in ENTRY.finditer(text):
        body = match.group("body")
        key = KEY.search(body)
        planned = PLANNED.search(body)
        out.append({
            "id": match.group("id"),
            "key": key.group(1) if key else None,
            "planned": planned.group(1) if planned else None,
        })
    return out


def main() -> int:
    items = entries()
    problems: list[str] = []

    if len(items) < 10:
        problems.append(f"只解析到 {len(items)} 个登记项，解析器可能没对上格式")

    ids = [i["id"] for i in items]
    keys = [i["key"] for i in items if i["key"]]
    if len(ids) != len(set(ids)):
        problems.append("id 有重复")
    if len(keys) != len(set(keys)):
        dup = {k for k in keys if keys.count(k) > 1}
        problems.append(f"key 有重复：{sorted(dup)}")

    sources = [p for p in (ROOT / "neox").rglob("*.swift") if p != CATALOG]
    haystack = "\n".join(p.read_text(errors="replace") for p in sources)
    settings = (ROOT / "neox/DYSettingsScreen.swift").read_text()

    wired, loose, planned = [], [], []
    for item in items:
        if item["planned"]:
            planned.append(item["id"])
            if item["key"]:
                problems.append(f"{item['id']} 标了 planned 却还带 key（{item['key']}）—— 会让人以为能开")
            continue
        if not item["key"]:
            problems.append(f"{item['id']} 既没 key 也没 planned —— 这个开关点了不会有任何事")
            continue
        # 键要在 catalog 之外真被读到（静态出现即可：AppStorage 参数、常量声明、字符串键读取）
        if item["key"] not in haystack:
            problems.append(f"{item['id']} 的键 {item['key']} 在 catalog 之外没有任何读取点 ⇒ 未接线")
        else:
            wired.append(item["id"])

    if "DYFeatureCenterScreen()" not in settings:
        problems.append("设置页没有入口（DYFeatureCenterScreen() 未挂）")

    # 入口闭环：视频页模块菜单、我的页都要能一步进功能中心（不许只能从设置里翻）
    for entry, ident in (("neox/DYUpstreamFeedScreen.swift", "douyin.module.features"),
                         ("neox/DYMineScreen.swift", "douyin.mine.features")):
        text = (ROOT / entry).read_text()
        if ident not in text:
            problems.append(f"{entry} 少了 {ident} 入口 —— 常用开关不该只能从设置页进")
        elif "DYFeatureCenterScreen()" not in text:
            problems.append(f"{entry} 有 {ident} 但没挂 DYFeatureCenterScreen()")

    # 视频设置面板里的「全部开关」也必须真接（别只画个按钮）
    panel = (ROOT / "neox/DYVideoOptionsPanel.swift").read_text()
    if "douyin.options.features" not in panel:
        problems.append("视频设置面板没有「全部开关」入口（douyin.options.features）")
    elif "onOpenFeatures?()" not in panel:
        problems.append("面板有入口但没调 onOpenFeatures —— 点了不会有反应")
    if "onOpenFeatures: { showFeatures = true }" not in (ROOT / "neox/DYVideoPages.swift").read_text():
        problems.append("DYVideoPages 没把 onOpenFeatures 接上（面板里的按钮会是死的）")

    # 常用区至少要 6 个，否则「常用」这个区没意义
    pinned = len(re.findall(r"pinned:\s*true", CATALOG.read_text()))
    if pinned < 6:
        problems.append(f"常用区只有 {pinned} 个（应 ≥6）")

    print(f"登记 {len(items)} 项：已接线 {len(wired)}，未接线 {len(planned)}；"
          f"键 {len(keys)} 个；常用 {pinned} 个")
    if planned:
        print("  未接线：" + "、".join(planned))
    for p in problems:
        print("  ✗ " + p)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
