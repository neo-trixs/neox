#!/usr/bin/env python3
"""把所有 `scripts/test_*.py` 判据一次跑完（并行），并对照隔离台账。

为什么需要它：这个仓库有 80+ 个判据脚本，CI 只点名跑了 10 个 —— 其余 70 多个
**从来没有被执行过**，其中 48 个已经烂在旧文件名上（`DouyinMessages.swift` 之类
早就改名成 `DYMessagesScreen.swift`），没人发现。判据不执行 = 假防线。

三条规矩（脚本会强制）：
  1. 每个 `test_*.py` 都会被自动发现并执行 —— 新增判据不需要再改 CI。
  2. 跑不过的必须进 `config/gates-quarantine.json`，写清原因和负责人，**而且只准减不准增**
     （budget 只能在台账里下调）。
  3. 台账里的判据一旦转绿，必须立刻从台账删掉，否则下一次它又红了你不会知道。

用法：
    python3 scripts/run_gates.py                # 全跑，结果表 + 退出码
    python3 scripts/run_gates.py --strict       # 隔离项也算失败（烧台账时用）
    python3 scripts/run_gates.py --json out.json
    python3 scripts/run_gates.py --only device  # 只跑名字含 device 的
"""

from __future__ import annotations

import argparse
import concurrent.futures
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "scripts"
QUARANTINE = ROOT / "config/gates-quarantine.json"
SELF = Path(__file__).name
TIMEOUT = float(os.environ.get("GATE_TIMEOUT", "180"))


HEAVY_MARK = "gate-heavy"


def is_heavy(gate: Path) -> bool:
    """标了 gate-heavy 的判据（跑 swift test / 编译整个包）默认不在这里跑：
    CI 有专门的步骤跑它，重复跑一次只会把这一步拖长、把失败点搅浑。"""
    head = gate.read_text(errors="replace")[:600]
    return HEAVY_MARK in head


def discover(only: str | None, include_heavy: bool = False) -> list[Path]:
    gates = sorted(p for p in SCRIPTS.glob("test_*.py") if p.name != SELF)
    if not include_heavy:
        gates = [g for g in gates if not is_heavy(g)]
    if only:
        gates = [p for p in gates if only in p.name]
    return gates


# 改了哪些文件 → 该跑哪些判据。
# 判据的文件依赖从它自己的源码里读（写的路径字面量就是它读的东西），
# 不维护第二份映射表 —— 手写的映射一定会跟判据本身脱节。
PATH_LITERAL = re.compile(r'["\']((?:neox|Packages|scripts|config|docs|neoxCoreTests|neoxUITests)/[^"\']+)["\']')
ALWAYS_RUN = (
    # 判据本身的元判据：它们管着「判据还活着吗」，任何改动都要过一遍
    "test_gate_support.py", "test_gate_paths.py", "test_gate_manifest.py",
    "test_symbol_collisions.py", "test_module_imports.py",
)


def changed_files(base: str = "origin/main") -> set[str]:
    out = subprocess.run(["git", "diff", "--name-only", f"{base}...HEAD"],
                         capture_output=True, text=True)
    if out.returncode != 0:
        out = subprocess.run(["git", "diff", "--name-only", "HEAD~1"],
                             capture_output=True, text=True)
    files = {line.strip() for line in out.stdout.splitlines() if line.strip()}
    # 未提交的改动也要算（本地循环里最常见的场景）
    for args in (["git", "diff", "--name-only"], ["git", "diff", "--cached", "--name-only"]):
        extra = subprocess.run(args, capture_output=True, text=True)
        files |= {line.strip() for line in extra.stdout.splitlines() if line.strip()}
    return files


def gates_for(changed: set[str], gates: list[Path]) -> list[Path]:
    """只留「读的文件被改过」的判据。改不到的判据跑了也是白花时间。"""
    if not changed:
        return gates
    picked: list[Path] = []
    for gate in gates:
        if gate.name in ALWAYS_RUN:
            picked.append(gate)
            continue
        try:
            text = gate.read_text(errors="replace")
        except OSError:
            picked.append(gate)
            continue
        literals = {m.group(1) for m in PATH_LITERAL.finditer(text)}
        if not literals:
            picked.append(gate)          # 说不出它读什么 ⇒ 宁可跑
            continue
        for literal in literals:
            head = literal.rstrip("/")
            if any(f == head or f.startswith(head + "/") or head.startswith(f)
                   for f in changed):
                picked.append(gate)
                break
    return picked


def run_one(gate: Path) -> dict:
    started = time.time()
    try:
        finished = subprocess.run([sys.executable, str(gate)], capture_output=True,
                                  text=True, timeout=TIMEOUT, cwd=ROOT)
        ok = finished.returncode == 0
        output = (finished.stdout + finished.stderr).strip()
    except subprocess.TimeoutExpired:
        ok, output = False, f"超时（>{TIMEOUT:.0f}s）"
    lines = [line for line in output.splitlines() if line.strip()]
    # 基础设施类失败（不是判据逻辑错）值得重跑一次：
    # 并行跑满 4 路时见过 `error opening ... .swiftmodule for output`、`Killed`，
    # 这类红会说谎 —— 但必须标记出来，别让它变成"自动重试掩盖真问题"。
    infra_markers = ("error opening '", "Killed", "No space left", "cannot allocate memory",
                     "Resource temporarily unavailable", "Cannot allocate memory")
    retried = False
    if not ok and any(marker in output for marker in infra_markers):
        retried = True
        time.sleep(1.0)
        try:
            again = subprocess.run([sys.executable, str(gate)], capture_output=True,
                                   text=True, timeout=TIMEOUT, cwd=ROOT)
            ok = again.returncode == 0
            output = (again.stdout + again.stderr).strip()
            lines = [line for line in output.splitlines() if line.strip()]
        except subprocess.TimeoutExpired:
            ok, output = False, f"超时（>{TIMEOUT:.0f}s，重跑）"
            lines = [output]
    return {
        "gate": gate.name,
        "ok": ok,
        "seconds": round(time.time() - started, 2),
        "last": lines[-1][:200] if lines else "",
        # 排障用：失败判据的原始输出尾部
        "tail": "\n".join(lines[-8:]),
        "retried": retried,
    }


def load_quarantine() -> dict:
    if not QUARANTINE.exists():
        return {"budget": 0, "items": {}}
    return json.loads(QUARANTINE.read_text())


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="并行跑全部静态判据")
    parser.add_argument("--strict", action="store_true", help="隔离项也算失败")
    parser.add_argument("--json", help="把结果写成 JSON")
    parser.add_argument("--only", help="只跑文件名含该词的判据")
    parser.add_argument("--jobs", type=int, default=min(8, (os.cpu_count() or 4)))
    parser.add_argument("--include-heavy", action="store_true",
                        help="连 gate-heavy（swift test 之类）一起跑")
    parser.add_argument("--changed-only", action="store_true",
                        help="只跑「读的文件被改过」的判据（本地快循环；CI 仍跑全量）")
    parser.add_argument("--base", default="origin/main", help="--changed-only 的比较基线")
    args = parser.parse_args(argv)

    gates = discover(args.only, args.include_heavy)
    if args.changed_only:
        changed = changed_files(args.base)
        before = len(gates)
        gates = gates_for(changed, gates)
        print(f"改动 {len(changed)} 个文件 → 判据 {before} → {len(gates)}")
    if not gates:
        print("没有匹配的判据")
        return 2

    # 夹具要链接 NeoxCore：并行之前串行构建一次，别让各判据去抢 SwiftPM 包锁
    fixture = SCRIPTS / "build_fixture_modules.py"
    if fixture.exists():
        built = subprocess.run([sys.executable, str(fixture)], capture_output=True, text=True, timeout=600)
        # 打出来：CI 上「判据为什么全红」八成先要看这一行
        print((built.stdout or built.stderr).strip() or "夹具模块：构建步骤无输出")

    started = time.time()
    with concurrent.futures.ThreadPoolExecutor(max_workers=args.jobs) as pool:
        results = list(pool.map(run_one, gates))

    ledger_pre = load_quarantine()
    quarantined_pre = set(ledger_pre.get("items", {}))
    # 并行跑到 4 路时，编译型判据会因机器被压满而假红（`error opening .swiftmodule`、`Killed`）。
    # 处理办法不是"提高超时"，而是：凡是台账外的红，串行重跑一次。
    # 串行还红 = 真问题；串行变绿 = 刚才是负载，标出来（不是偷偷放过）。
    flakes = []
    for index, result in enumerate(results):
        if result["ok"] or result["gate"] in quarantined_pre:
            continue
        serial = run_one(Path(SCRIPTS / result["gate"]))
        if serial["ok"]:
            flakes.append(result["gate"])
            serial["retried"] = True
            results[index] = serial
        else:
            results[index] = serial   # 串行的结果更可信（没有并发干扰）
    results.sort(key=lambda r: (r["ok"], r["gate"]))

    ledger = load_quarantine()
    quarantined = set(ledger.get("items", {}))
    budget = int(ledger.get("budget", len(quarantined)))

    green = [r for r in results if r["ok"]]
    red = [r for r in results if not r["ok"]]
    known_red = [r for r in red if r["gate"] in quarantined]
    surprise_red = [r for r in red if r["gate"] not in quarantined]
    healed = [r for r in green if r["gate"] in quarantined]

    print(f"判据 {len(results)} 个：绿 {len(green)}，红 {len(red)}"
          f"（台账内 {len(known_red)}，台账外 {len(surprise_red)}）；"
          f"{time.time() - started:.1f}s，{args.jobs} 并发")

    if flakes:
        print("\n串行重跑才绿的（并行时被机器负载压成假红，不是代码问题）：")
        for name in flakes:
            print(f"  ~ {name}")

    if healed:
        print("\n已转绿但还在台账里（立刻从 config/gates-quarantine.json 删掉）：")
        for item in healed:
            print(f"  ✓ {item['gate']}")
    if surprise_red:
        print("\n台账外的红（新问题，必须修或显式登记）：")
        for item in surprise_red:
            print(f"  ✗ {item['gate']}: {item['last']}")
            # 光一行 "FAILED (errors=1)" 没法排障：把该判据最后几行 stderr 也贴出来
            tail = (item.get("tail") or "").strip().splitlines()[-4:]
            for line in tail:
                print(f"      | {line[:160]}")
    slow = [r for r in results if r["seconds"] >= 10]
    if slow:
        print("\n慢判据（≥10s，CI 上最可能拖时间的就这几个）：")
        for item in sorted(slow, key=lambda r: -r["seconds"])[:6]:
            print(f"  {item['seconds']:6.1f}s {item['gate']}" + ("" if item["ok"] else "（红）"))

    if known_red:
        print("\n台账内（待烧）：")
        for item in known_red:
            print(f"  · {item['gate']}: {item['last']}")

    if len(quarantined) > budget:
        print(f"\n✗ 隔离项 {len(quarantined)} 个超过预算 {budget} —— 只准减不准增")
        surprise_red = surprise_red + [{"gate": "budget", "last": "台账膨胀"}]

    failed = bool(surprise_red) or bool(healed) or (args.strict and red)

    if args.json:
        Path(args.json).write_text(json.dumps({
            "total": len(results), "green": len(green), "red": len(red),
            "quarantined": sorted(quarantined), "results": results,
            "seconds": round(time.time() - started, 2),
        }, ensure_ascii=False, indent=1))
        print(f"\n结果已写入 {args.json}")

    print("\n结论：" + ("通过" if not failed else "不通过"))
    return 0 if not failed else 1


if __name__ == "__main__":
    sys.exit(main())
