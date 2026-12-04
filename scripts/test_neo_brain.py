#!/usr/bin/env python3
"""NeoBrain：Neo 作为核心大脑的注入纪律。

1. 大脑是协议（视图只认动作，不认引擎）。
2. 默认实现只组合已落地的四个核心件（DYStore / DYRecommendEngine / DYDisplayPlan / DYCancellable），不新增逻辑。
3. 通过 @Environment(\\.neoBrain) 注入，默认给 shared —— 测试可塞假大脑，不用清全局。
4. 大脑层不许自己写盘、不许自己起裸 Task（职责在 DYStore / DYCancellable）。
"""
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
SRC = (ROOT / "neox" / "NeoBrain.swift").read_text(encoding="utf-8")

assert "protocol NeoBrain" in SRC, "大脑必须是协议"
assert "final class NeoDefaultBrain: NeoBrain" in SRC, "要有默认实现"
for part in ["DYInterestProfile", "DYRecommendEngine", "DYDisplayPlan", "DYCancellable"]:
    assert part in SRC, "大脑要组合 %s" % part
assert "EnvironmentKey" in SRC and "var neoBrain: NeoBrain" in SRC, "必须走 @Environment 注入"
assert "static let defaultValue: NeoBrain = NeoDefaultBrain.shared" in SRC, "默认给 shared"
for banned in ["UserDefaults", "Task {", "DispatchQueue"]:
    code = "\n".join(l for l in SRC.split("\n") if not l.strip().startswith("//"))
    assert banned not in code, "大脑层不许 %s（职责在 DYStore / DYCancellable）" % banned

MANGO = (ROOT / "neox" / "DYMangoTab.swift").read_text(encoding="utf-8")
assert "@Environment(\\.neoBrain)" in MANGO, "瓜果页要从环境取大脑，不直接取引擎"
mango_code = "\n".join(l for l in MANGO.split("\n") if not l.strip().startswith("//"))
for banned in ["DYRecommendEngine.shared", "rec.absorb", "rec.rank"]:
    assert banned not in mango_code, "瓜果页不许再直接碰 %s（注释里提不算）" % banned
assert "brain.absorbSearch" in MANGO and "brain.rank(" in MANGO and "brain.tabs(" in MANGO

print("ok neo brain")
