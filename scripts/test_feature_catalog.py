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

ENTRY = re.compile(r'DYFeature\(\s*id:\s*"(?P<id>[^"]+)"')


DECLARED_ORDER = ['id', 'group', 'adjustable', 'pinned', 'title', 'subtitle', 'key', 'planned', 'choices', 'defaultChoice', 'choiceIsInt', 'onChange']
FIELDS_FOUND = []


def top_level_labels(body: str):
    """参数体里顶层（括号/闭包深度 0）的 label，按出现顺序。"""
    labels, depth, word, i = [], 0, "", 0
    while i < len(body):
        c = body[i]
        if c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif depth == 0 and (c.isalnum() or c == "_"):
            word += c
        else:
            if word and depth == 0 and i < len(body) and body[i] == ":":
                labels.append(word)
            word = ""
        i += 1
    return labels


def entries_source(text: str):
    """按括号配平切出每个 DYFeature(...)，返回 (id, 参数文本)。
    正则做不到：参数里有闭包（map { ... }），非贪婪会在闭包里的第一个 ')' 就断。"""
    for match in ENTRY.finditer(text):
        start = match.end()
        depth = 1
        index = start
        while index < len(text) and depth:
            char = text[index]
            if char == "(":
                depth += 1
            elif char == ")":
                depth -= 1
            index += 1
        yield match.group("id"), text[start:index]
KEY = re.compile(r'key:\s*"([^"]+)"')
KEY_EXPR = re.compile(r'key:\s*([A-Za-z_][A-Za-z0-9_.]*)\s*[,)]')
CONST = re.compile(r'static let (\w+)\s*=\s*"([^"]+)"')
PLANNED = re.compile(r'planned:\s*"([^"]+)"')


def entries() -> list[dict]:
    text = CATALOG.read_text()
    out = []
    for entry_id, body in entries_source(text):
        key = KEY.search(body)
        expr = KEY_EXPR.search(body)
        planned = PLANNED.search(body)
        out.append({
            "id": entry_id,
            "key": key.group(1) if key else None,
            "keyexpr": expr.group(1).split(".")[-1] if expr else None,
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

    wired, planned = [], []
    consts = dict((m.group(1), m.group(2)) for m in CONST.finditer(haystack))
    for item in items:
        if item["planned"]:
            planned.append(item["id"])
            if item["key"]:
                problems.append(f"{item['id']} 标了 planned 却还带 key（{item['key']}）—— 会让人以为能开")
            continue
        # key 可以是字面量，也可以写成常量（key: DYVideoQuality.wifiKey）
        literal = item["key"]
        if literal is None and item["keyexpr"]:
            literal = consts.get(item["keyexpr"])
        if literal is None:
            problems.append(f"{item['id']} 既没 key 也没 planned —— 这个开关点了不会有任何事")
            continue
        if literal not in haystack:
            problems.append(f"{item['id']} 的键 {literal} 在 catalog 之外没有任何读取点 ⇒ 未接线")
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

    # 引擎参数已搬进功能中心：设置页不许再留同一批键的控制（两个真源）
    for legacy in ("settings.quality.wifi", "settings.quality.cellular", "douyin.danmaku.density"):
        if legacy in settings:
            problems.append(f"设置页还留着 {legacy} —— 它已搬进功能中心，两处会打架")
    if "settings.feature.center" not in settings:
        problems.append("设置页没有再指向功能中心的入口（settings.feature.center）")

    # 选择器行必须带 choices 与 defaultChoice（不然 Picker 没选项/没默认值）
    text = CATALOG.read_text()
    for entry_id, body in entries_source(text):
        if "choices:" in body and "defaultChoice:" not in body:
            problems.append(f"{entry_id} 有 choices 但没有 defaultChoice")

    text = CATALOG.read_text()
    # 参数顺序：memberwise init 按声明顺序，写反了只有 CI 编到才报 —— 这里按声明顺序校验每个调用
    order = [f for f in FIELDS_FOUND if f in DECLARED_ORDER]
    for entry_id, body in entries_source(text):
        labels = top_level_labels(body)
        known = [DECLARED_ORDER.index(l) for l in labels if l in DECLARED_ORDER]
        if known != sorted(known):
            problems.append(f"{entry_id} 参数顺序与 struct 声明不一致（memberwise init 会报错）：{labels}")
    adjustable = len(re.findall(r"adjustable:\s*true", text))
    if not 3 <= adjustable <= 8:
        problems.append(f"可自由选择的开关有 {adjustable} 个（只该留几个：3~8）")
    pinned = len(re.findall(r"pinned:\s*true", text))
    if pinned > adjustable:
        problems.append("pinned 数量多于可调项 —— 常用区里会出现不能动的行")
    # 「非可调项按默认厂商行为」必须有代码把它压回默认，否则就是暗地里生效
    if "applyVendorDefaults" not in (ROOT / "neox/NeoxApp.swift").read_text():
        problems.append("NeoxApp 启动时没调 DYFeatureCatalog.applyVendorDefaults() —— 旧值会继续生效")
    if "static func applyVendorDefaults" not in text:
        problems.append("catalog 里没有 applyVendorDefaults 实现")

    print(f"登记 {len(items)} 项：已接线 {len(wired)}，未接线 {len(planned)}；"
          f"键 {len(keys)} 个；常用 {pinned} 个")
    if planned:
        print("  未接线：" + "、".join(planned))
    for p in problems:
        print("  ✗ " + p)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
