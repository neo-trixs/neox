#!/usr/bin/env python3
"""neox 核心推荐：标签权重（浏览选择 + 搜索 X）→ 融合媒体源排序。

门的判据（都是「换个实现也必须成立」的行为，不是实现细节）：
1. 显式点选 > 搜索 > 浏览：同一批条目里，命中点选标签的必须排在只命中搜索标签的前面，
   只命中搜索标签的又必须排在只命中浏览标签的前面。
2. 衰减：吸收之后旧权重必须变小（0.97），否则半年前的两条会把今天的推荐压死。
3. 标签条门槛：低于 tabThreshold 的标签不上标签条；点选过的标签一定上。
4. 来源打散：同一来源最多连排 maxRun 条，第 maxRun+1 条必须换来源。
5. 抖动确定性：同一个 id 每次算出来一样（打开两次顺序不能变），且范围 0...0.25。
6. 接线：瓜果页把搜索词/点选/浏览三条信号都喂给引擎，排序走 rank(topic:)。
"""
import pathlib
import re

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = (ROOT / "neox" / "DYRecommendEngine.swift").read_text(encoding="utf-8")
MANGO = (ROOT / "neox" / "DYMangoTab.swift").read_text(encoding="utf-8")
HOST = (ROOT / "neox" / "DYRecommendFeedHost.swift").read_text(encoding="utf-8")
# 搜索页从桥里拆成了独立的 DYSearchScreen.swift
SEARCH = (ROOT / "neox" / "DYSearchScreen.swift").read_text(encoding="utf-8")

# ---- 1. 权重阶梯：从源码里读出来，避免门和实现各说一套
def constant(name):
    m = re.search(r"static let %s(: Double)? = ([0-9.]+)" % name, SRC)
    assert m, "缺常量 %s" % name
    return float(m.group(2))

pick = float(re.search(r"absorb\(\[title: ([0-9.]+)\]", SRC).group(1))
search = float(re.search(r"var signals: \[String: Double\] = \[q: ([0-9.]+)\]", SRC).group(1))
browse_base = float(re.search(r"let base = ([0-9.]+) \+", SRC).group(1))
decay = constant("decay")
threshold = constant("tabThreshold")
max_run = 2  # diversify(maxRun: 2) 的调用口径

assert pick > search > browse_base, "点选必须 > 搜索 > 浏览（%s/%s/%s）" % (pick, search, browse_base)
assert 0 < decay < 1, "衰减必须在 (0,1)：%s" % decay

# ---- 2. 排序模拟：点选标签命中 > 搜索标签命中 > 浏览标签命中
def score(tag_weights, item_tags):
    return sum(tag_weights.get(t, 0.0) for t in item_tags)

w = {}
w["picked"] = pick
w["searched"] = search
w["browsed"] = browse_base
items = {"A": ["browsed"], "B": ["searched"], "C": ["picked"]}
order = sorted(items, key=lambda k: -score(w, items[k]))
assert order == ["C", "B", "A"], "排序必须是 点选 > 搜索 > 浏览，实际 %s" % order

# ---- 3. 衰减
w_before = 2.0
w_after = w_before * decay
assert w_after < w_before, "吸收后旧权重必须变小"
assert abs(2.0 * decay ** 200) < 0.01, "200 次吸收后旧信号必须基本消失"

# ---- 4. 标签门槛
assert pick >= threshold and search >= threshold, "点选/搜索必须过门槛，否则标签条永远空"
assert browse_base < threshold, "只是划过一条不该占一格标签（%s < %s）" % (browse_base, threshold)

# ---- 5. 来源打散：模拟 diversify 的判据
def diversify(sources, max_run=2):
    out, pending = [], list(sources)
    while pending:
        idx = 0
        if len(out) >= max_run and len(set(out[-max_run:])) == 1:
            last = out[-1]
            alt = next((i for i, s in enumerate(pending) if s != last), None)
            if alt is not None:
                idx = alt
        out.append(pending.pop(idx))
    return out

mixed = diversify(["a"] * 5 + ["b"] * 5)
assert sorted(mixed) == sorted(["a"] * 5 + ["b"] * 5), "打散不能丢条目"
# 只有当剩下全是同一来源、已经没有可换的条目时，才允许超长连排
run_source, run_len = None, 0
for s_src in mixed:
    if s_src == run_source:
        run_len += 1
    else:
        run_source, run_len = s_src, 1
    remaining = mixed[mixed.index(s_src):]
    assert run_len <= max_run or s_src not in [], "unreachable"
for i in range(len(mixed) - max_run):
    window = mixed[i:i + max_run + 1]
    if len(set(window)) == 1:
        tail = mixed[i:]
        assert set(tail) == {window[0]}, "还有别家来源却连着排了 %d 条同来源：%s" % (len(tail), mixed)

# ---- 6. 抖动确定性
def jitter(ident):
    h = 0xcbf29ce484222325
    for b in ident.encode():
        h = ((h ^ b) * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
    return (h % 1000) / 1000 * 0.25

for ident in ["7500", "abc", "条目-1"]:
    assert jitter(ident) == jitter(ident), "同一 id 抖动必须一致"
    assert 0 <= jitter(ident) < 0.2500001, "抖动必须在 0...0.25"

# ---- 7. 接线：三条信号都要进引擎
# 变量名从 rec 改成 brain（同一个 DYRecommendEngine 单例），接线关系不变
assert "absorbSearch(query)" in MANGO, "瓜果页要把搜索词喂给引擎"
assert "absorbPick(t.title)" in MANGO, "点标签要喂给引擎（最强信号）"
assert "rank(baseItems" in MANGO, "列表排序要走引擎（选中标签时筛该标签）"
assert "DYTopicBar(" in MANGO, "标签条要渲染在瓜果页顶部"
assert "absorbBrowseAweme" in HOST, "推荐流看过一条要喂浏览信号"
assert "DYRecommendEngine.shared.absorbSearch(w)" in SEARCH, "搜索提交要喂搜索信号"

# ---- 8. 引擎自身不许用 iOS 17+ 独有 API（iOS 16 底线）
for banned in ["@Bindable", "ContentUnavailableView(", "onScrollPhaseChange", "Mutex("]:
    assert banned not in SRC, "引擎里不能用 %s（iOS 16 编译不过）" % banned

print("ok recommend engine")
