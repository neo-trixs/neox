#!/usr/bin/env python3
"""neox 命名与分层口径检查（只报告，不阻断；数字用于逐步收敛）。"""
import pathlib, re
ROOT = pathlib.Path(__file__).resolve().parent.parent
NEOX = ROOT / "neox"

def code_lines(p):
    return "\n".join(l for l in p.read_text(encoding="utf-8").split("\n") if not l.strip().startswith("//"))

report = {}
models = sorted((NEOX / "Models").glob("*.swift"))
report["L0 模型文件"] = len(models)
report["L0 违规 import"] = sum(1 for f in models if re.search(r"import (SwiftUI|UIKit|Combine|WebKit)", code_lines(f)))

views = [f for f in NEOX.glob("*.swift") if f.name not in ("NeoBrain.swift",)]
report["L3 视图直取引擎"] = sum(1 for f in views if "DYRecommendEngine.shared" in code_lines(f))
report["L3 视图自己写盘"] = sum(1 for f in views if "UserDefaults.standard.set" in code_lines(f) or ".write(to:" in code_lines(f))
report["L3 视图裸 Task? 字段"] = sum(1 for f in views if re.search(r"@State private var \w+: Task<", code_lines(f)))
report["用到 DYDisplayPlan 的视图"] = sum(1 for f in views if "DYDisplayPlan" in code_lines(f))
report["核心件 (Core/)"] = len(list((NEOX / "Core").glob("*.swift")))

for k, v in report.items():
    print("  %-22s %s" % (k, v))
# 已达标的两条改成阻断（其余仍是报告）
assert report["L0 违规 import"] == 0, "L0 模型不许 import UI 框架"
_view_src = "\n".join(
    f.read_text(encoding="utf-8")
    for f in NEOX.rglob("*.swift")
    if (NEOX / "Models") not in f.parents
)
assert "struct DYAweme" not in _view_src, "模型不许留在视图文件"
print("ok naming layers (L0 + 模型位置阻断，其余报告)")
