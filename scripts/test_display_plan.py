#!/usr/bin/env python3
"""DYDisplayPlan：列表更新不许「整表重来」（Telegram Display 的判据）。

1. 追加一条 → 只有 1 个 insert，0 delete。
2. 删一条 → 只有 1 个 delete。
3. 交换两条 → 0 delete / 0 insert，只有 move。
4. 同一 id 内容变 → update，不是 delete+insert。
5. 完全换一批（无公共 id）→ 才允许 delete+insert。
6. 确定性：同一输入两次算出的计划完全一致。
7. 应用计划后结果必须等于新列表（计划不能丢条目、不能乱序）。
"""
import pathlib, re

ROOT = pathlib.Path(__file__).resolve().parent.parent

def locate(name):
    """核心件在 SPM 包和 App 目标之间搬过家 —— 按文件名找，找不到就明说。"""
    for base in ("Packages/NeoxCore/Sources/NeoxCore", "neox/Core", "neox"):
        p = ROOT / base / name
        if p.exists():
            return p
    raise SystemExit("找不到 %s：核心件搬家了，改 scripts/*.py 里的 locate()" % name)
SRC = locate("DYDisplayPlan.swift").read_text(encoding="utf-8")

# 逻辑镜像（与 Swift 同算法）
def plan(old, new):
    old_ids = [i for i, _ in old]
    new_ids = [i for i, _ in new]
    old_set, new_set = set(old_ids), set(new_ids)
    old_by_id = dict(old)
    ops = []
    for oid in old_ids:
        if oid not in new_set:
            ops.append(("delete", oid))
    for idx, nid in enumerate(new_ids):
        if nid not in old_set:
            ops.append(("insert", nid, idx))
    for nid, content in new:
        if nid in old_by_id and old_by_id[nid] != content:
            ops.append(("update", nid))
    working = [i for i in old_ids if i in new_set]
    for idx, nid in enumerate(new_ids):
        if nid not in old_set:
            working.insert(min(idx, len(working)), nid)
    for target, nid in enumerate(new_ids):
        cur = working.index(nid)
        if cur != target:
            working.pop(cur)
            working.insert(min(target, len(working)), nid)
            ops.append(("move", nid, target))
    return ops

def apply(old, new, ops):
    items = dict(old)
    items.update(dict(new))
    order = [i for i, _ in old]
    for op in ops:
        if op[0] == "delete":
            order.remove(op[1]); items.pop(op[1], None)
        elif op[0] == "insert":
            order.insert(min(op[2], len(order)), op[1])
        elif op[0] == "move":
            order.remove(op[1]); order.insert(min(op[2], len(order)), op[1])
    return [(i, items[i]) for i in order]

base = [("a", 1), ("b", 1), ("c", 1)]

# 1. 追加
ops = plan(base, base + [("d", 1)])
assert [o[0] for o in ops] == ["insert"], ops
# 2. 删除
ops = plan(base, base[:2])
assert [o[0] for o in ops] == ["delete"], ops
# 3. 交换 → 只有 move
ops = plan(base, [base[1], base[0], base[2]])
assert ops and all(o[0] == "move" for o in ops), ops
assert apply(base, [base[1], base[0], base[2]], ops) == [base[1], base[0], base[2]]
# 4. 内容变 → update
mutated = [("a", 1), ("b", 2), ("c", 1)]
ops = plan(base, mutated)
assert [o[0] for o in ops] == ["update"], ops
# 5. 全换
ops = plan(base, [("x", 1), ("y", 1)])
kinds = {o[0] for o in ops}
assert kinds == {"delete", "insert"}, ops
# 6/7. 确定性与可应用性（脏数据：交错插入 + 删除 + 换序 + 改内容）
dirty_old = [("a", 1), ("b", 1), ("c", 1), ("d", 1)]
dirty_new = [("c", 1), ("x", 9), ("a", 2), ("d", 1)]
p1, p2 = plan(dirty_old, dirty_new), plan(dirty_old, dirty_new)
assert p1 == p2, "同一输入必须同一计划"
assert apply(dirty_old, dirty_new, p1) == dirty_new, "应用计划后必须等于新列表：%s" % apply(dirty_old, dirty_new, p1)
# 顺序变化不许退化成全删全插
common = {"a", "c", "d"}
assert not any(o[0] == "delete" and o[1] in common for o in p1), "公共 id 被删了：%s" % p1

# 源码判据
assert "enum Operation" in SRC and "case move(" in SRC, "计划里必须有 move（顺序变化不发明 insert+delete）"
assert "only Foundation" not in SRC
for banned in ["import SwiftUI", "import UIKit", "import Combine"]:
    code = "\n".join(l for l in SRC.split("\n") if not l.strip().startswith("//"))
    assert banned not in code, "计划引擎不许依赖 %s" % banned
assert "static func make" in SRC, "计划必须是纯函数 make(old:new:id:isEqual:)"

print("ok display plan")
