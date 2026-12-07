#!/usr/bin/env python3
"""判据的判据：一个 gate 只在有人跑的时候才算 gate。

三类东西必须互相对得上，少一环就是「写了判据但没人跑」或「CI 引用了不存在的脚本」：

1. `scripts/test_*.py` 里每个 gate 都必须在 CI 工作流里被调用（没有孤儿 gate）。
2. CI 里调用的每个脚本都必须真实存在（没有幽灵引用）。
3. 模拟器链路的范围判断必须覆盖 `neox/**`：白屏那类 bug 是**编译期**产生的，
   只改视图也会让 App 起来是一片空白 —— 视图改动必须跑测试，不能因为「只改了视图」跳过。

第 3 条是这条判据存在的理由：白屏那次测试全绿、装上才黑，正是范围判断把视图改动放过了。
"""

from __future__ import annotations

import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WORKFLOW = ROOT / ".github/workflows/build-unsigned-ipa.yml"
SELF = Path(__file__).name


def gate_scripts() -> list[Path]:
    return sorted(p for p in (ROOT / "scripts").glob("test_*.py") if p.name != SELF)


def main() -> int:
    workflow = WORKFLOW.read_text()
    problems: list[str] = []

    gates = gate_scripts()
    referenced = set(re.findall(r"scripts/([\w.-]+\.py)", workflow))

    # 1. 孤儿 gate：CI 要么点名调用，要么通过 run_gates.py 全量执行。
    runner_used = "scripts/run_gates.py" in workflow
    for gate in gates:
        text = gate.read_text()
        if "local-only" in text.split("\n\n")[0]:
            continue
        if not runner_used and gate.name not in referenced:
            problems.append(f"gate {gate.name} 没有被 CI 调用（写了但没人跑 = 假防线）")
    if not runner_used:
        problems.append("CI 没调用 scripts/run_gates.py —— 全部判据得靠点名，注定漏")

    # 1b. 隔离台账要能烧：预算只准减、条目必须存在且写清原因与办法
    ledger_path = ROOT / "config/gates-quarantine.json"
    if not ledger_path.exists():
        problems.append("缺少 config/gates-quarantine.json（隔离台账）")
    else:
        ledger = json.loads(ledger_path.read_text())
        items = ledger.get("items", {})
        if len(items) > int(ledger.get("budget", 0)):
            problems.append(f"隔离项 {len(items)} 个超过预算 {ledger.get('budget')}（只准减不准增）")
        for name, meta in items.items():
            if not (ROOT / "scripts" / name).exists():
                problems.append(f"台账里的 {name} 已经不存在，删掉这条")
            if not meta.get("reason") or not meta.get("fix"):
                problems.append(f"台账里的 {name} 没写原因或处理办法")

    # 2. 没有幽灵引用
    for name in sorted(referenced):
        if not (ROOT / "scripts" / name).exists():
            problems.append(f"CI 引用了不存在的脚本 scripts/{name}")

    # 3. 模拟器范围必须覆盖 app 源码（按目录，不按单文件白名单）
    scope = workflow[workflow.index("\n  scope:"):workflow.index("\n  tests:")]
    match = re.search(r"grep -qE '([^']+)'", scope)
    if not match:
        problems.append("scope 作业里找不到范围判断的正则")
    else:
        pattern = match.group(1)
        probe = "neox/Features/DYFeature.swift"
        hit = subprocess.run(["grep", "-qE", pattern], input=probe, text=True)
        if hit.returncode != 0:
            problems.append(f"scope 正则不覆盖 {probe} —— 视图/特性改动会跳过模拟器链路（白屏那类 bug 从这里溜走）")
        # 文档/脚本改动仍然应该能跳过，否则范围判断等于没有
        skip_probe = "docs/device-automation.md"
        if subprocess.run(["grep", "-qE", pattern], input=skip_probe, text=True).returncode == 0:
            problems.append("scope 正则把文档也算成「要跑模拟器」—— 范围判断失去意义")

    print(f"gate {len(gates)} 个，CI 引用 {len(referenced)} 个脚本，问题 {len(problems)} 个")
    for problem in problems:
        print("  ✗ " + problem)
    return 0 if not problems else 1


if __name__ == "__main__":
    sys.exit(main())
