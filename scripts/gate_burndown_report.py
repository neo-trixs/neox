#!/usr/bin/env python3
"""烧台账工作表：把 41 条红的判据逐条体检，生成能直接分给多个 agent 并行干的清单。

每条给四样东西（都是机械算出来的，不含猜测）：
  1. 它读哪些文件 —— 文件还在不在
  2. 它 `index('…')` / `in …` 的锚点，有多少在当前源码里找不到
  3. 被判据引用、但只在别的文件里定义的 Swift 类型 —— 说明「代码搬家了，判据没跟」
  4. 失败类型：缺文件 / 锚点漂移 / 断言冲突 / 编译探针 / 需要构建环境

输出 markdown 到 docs/gate-burndown.md，按失败类型分组：
同一组内的条目可以并行（互不共享文件），不同组之间也可以并行（修法不同）。
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LEDGER = ROOT / "config/gates-quarantine.json"
OUT = ROOT / "docs/gate-burndown.md"

ANCHOR = re.compile(r'\.(?:index|rindex|split)\(\s*[\'"]([^\'"]{6,})[\'"]')
FILE_REF = re.compile(r'[\'"]([A-Za-z0-9_/]+\.swift)[\'"]')
TYPE_DECL = re.compile(r'^(?:public |private |internal |fileprivate )?(?:final )?(?:struct|enum|class|protocol|extension) (\w+)', re.M)
TYPE_USE = re.compile(r'\b(D[YD][A-Za-z0-9_]{3,})\b')


def swift_index() -> dict[str, Path]:
    """类型名 → 定义所在文件（只收第一处）。"""
    index: dict[str, Path] = {}
    for path in ROOT.glob("neox/**/*.swift"):
        for match in TYPE_DECL.finditer(path.read_text(errors="replace")):
            index.setdefault(match.group(1), path)
    for path in ROOT.glob("Packages/**/*.swift"):
        for match in TYPE_DECL.finditer(path.read_text(errors="replace")):
            index.setdefault(match.group(1), path)
    return index


def corpus() -> str:
    return "\n".join(path.read_text(errors="replace") for path in ROOT.glob("neox/**/*.swift"))


def classify(output: str) -> str:
    if "No such file or directory" in output:
        return "缺文件"
    if "ValueError" in output or "substring not found" in output or "IndexError" in output:
        return "锚点漂移"
    if "CalledProcessError" in output and "swiftc" in output:
        return "编译探针"
    if "AssertionError" in output or "FAILED (failures" in output:
        return "断言冲突"
    return "其它"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="生成烧台账工作表")
    parser.add_argument("--out", default=str(OUT))
    args = parser.parse_args(argv)

    ledger = json.loads(LEDGER.read_text())
    index, source = swift_index(), corpus()
    rows = []
    for name in sorted(ledger["items"]):
        gate = ROOT / "scripts" / name
        text = gate.read_text(errors="replace")
        finished = subprocess.run([sys.executable, str(gate)], capture_output=True,
                                  text=True, timeout=300)
        output = finished.stdout + finished.stderr
        files = sorted(set(FILE_REF.findall(text)))
        missing_files = [f for f in files if not any((ROOT / base / f).exists()
                                                     for base in ("neox", "neox/Models", "neox/Features", "."))]
        anchors = sorted(set(ANCHOR.findall(text)))
        missing_anchors = [a for a in anchors if a not in source]
        moved = {}
        for symbol in sorted(set(TYPE_USE.findall(text))):
            home = index.get(symbol)
            if home and symbol not in "\n".join(
                    (ROOT / "neox" / f).read_text(errors="replace") for f in files
                    if (ROOT / "neox" / f).exists()):
                moved.setdefault(str(home.relative_to(ROOT)), []).append(symbol)
        rows.append({
            "gate": name,
            "kind": classify(output),
            "ok": finished.returncode == 0,
            "last": ledger["items"][name].get("last", "")[:90],
            "files": files,
            "missing_files": missing_files,
            "anchors_missing": missing_anchors[:4],
            "anchors_total": len(anchors),
            "moved": moved,
        })

    order = ["缺文件", "锚点漂移", "断言冲突", "编译探针", "其它"]
    lines = ["# 判据烧台账工作表（自动生成，勿手改）", "",
             f"共 **{len(rows)}** 条在 `config/gates-quarantine.json` 里。"
             f"重跑生成：`python3 scripts/gate_burndown_report.py`", "",
             "分组可以并行：同组内按文件分工，不同组之间修法不同也互不影响。", ""]
    for kind in order:
        group = [r for r in rows if r["kind"] == kind]
        if not group:
            continue
        lines += [f"## {kind}（{len(group)} 条）", ""]
        for item in group:
            detail = []
            if item["missing_files"]:
                detail.append("缺文件：" + "、".join(item["missing_files"]))
            if item["anchors_missing"]:
                detail.append(f"锚点找不到 {len(item['anchors_missing'])}/{item['anchors_total']}："
                              + "、".join(f"`{a[:34]}`" for a in item["anchors_missing"]))
            for home, symbols in item["moved"].items():
                detail.append(f"类型搬家到 `{home}`：" + "、".join(symbols[:3]) + "（判据没读它）")
            lines.append(f"- [ ] **{item['gate']}** — {item['last']}")
            for line in detail:
                lines.append(f"  - {line}")
        lines.append("")

    Path(args.out).write_text("\n".join(lines) + "\n")
    counts: dict[str, int] = {}
    for item in rows:
        counts[item["kind"]] = counts.get(item["kind"], 0) + 1
    print(f"工作表 → {args.out}；{len(rows)} 条：" + "，".join(f"{k} {v}" for k, v in counts.items()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
