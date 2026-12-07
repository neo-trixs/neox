#!/usr/bin/env python3
"""判据盲区探针：判据在扫哪片代码，和代码现在住在哪，可能不是同一片。

两个真实事故（都发生过，不是假想）：

1. **不递归**：`scripts/uitest_inventory.py` 用 `glob("*.swift")`，`neox/Features/*.swift`
   里的功能中心 id 一个都没进清单（361 个 → 修好后 364 个）。`test_thread_guard.py`
   同样只扫 `neox/*.swift`，子目录里的播放器完全看不见。
2. **代码下沉进包**：`DYResumePolicy` 搬到了 `Packages/NeoxCore/Sources/NeoxCore/`，
   但判据还在读 `neox/ShortVideoPlayer.swift` —— 它测的是「策略还在 App 层」那个
   已经不存在的世界，于是报 RED（还算是好的，更糟的是它继续绿）。

本探针只做两件静态检查，都很快：

A. 判据里出现的 `glob("*.swift")` / `glob('*.py')`（不递归）⇒ 记为盲区
B. 判据断言/查找的 `DY*` / `DD*` 符号，如果只存在于 `Packages/` 下而判据没读 `Packages/`
   ⇒ 记为盲区（它在验一个自己没读的文件里的东西）

退出码：有盲区即 1（预算文件 config/gates-scope-budget.json 的 budget 只准减）。
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUDGET_FILE = ROOT / "config/gates-scope-budget.json"
SYMBOL = re.compile(r"\b(D[YD][A-Za-z0-9_]{3,})\b")
NON_RECURSIVE = re.compile(r'\.glob\(\s*[\'"][^\'"*]+\.(swift|py)[\'"]\s*\)')


def code_only(text: str) -> str:
    """去掉注释行：注释里提到的符号（「现在 DYAccountSnapshot …」）不算在这个文件里定义。"""
    return "\n".join(line for line in text.splitlines()
                      if not line.strip().startswith(("//", "///", "*")))


def package_symbols() -> set[str]:
    symbols: set[str] = set()
    for path in ROOT.glob("Packages/**/*.swift"):
        symbols |= set(SYMBOL.findall(code_only(path.read_text(errors="replace"))))
    return symbols


def app_symbols() -> set[str]:
    symbols: set[str] = set()
    for path in ROOT.glob("neox/**/*.swift"):
        symbols |= set(SYMBOL.findall(code_only(path.read_text(errors="replace"))))
    return symbols


def probe() -> list[dict]:
    in_pkg, in_app = package_symbols(), app_symbols()
    only_in_pkg = in_pkg - in_app
    findings = []
    for gate in sorted((ROOT / "scripts").glob("test_*.py")):
        text = gate.read_text(errors="replace")
        issues = []
        for match in NON_RECURSIVE.finditer(text):
            issues.append(f"不递归扫描 {match.group(0)}")
        if "Packages/" not in text:
            referenced = set(SYMBOL.findall(text))
            # 判据读的每个文件里已经有的符号，不算盲区（它确实读了那个文件）
            read_paths = [ROOT / rel for rel in re.findall(r"[\"']([\w./-]+\.swift)[\"']", text)]
            covered = set()
            for path in read_paths:
                if path.exists():
                    covered |= set(SYMBOL.findall(path.read_text(errors="replace")))
            moved = sorted((referenced & only_in_pkg) - covered)
            if moved:
                issues.append(f"断言了只存在于 Packages/ 的 {moved[0]} 等 {len(moved)} 个符号，但没读 Packages/")
        if issues:
            findings.append({"gate": gate.name, "issues": issues})
    return findings


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="判据盲区探针（扫描范围 vs 代码实际位置）")
    parser.add_argument("--json", help="结果写 JSON")
    parser.add_argument("--list", action="store_true", help="只列盲区，不比对预算")
    args = parser.parse_args(argv)

    findings = probe()
    budget = 0
    if BUDGET_FILE.exists():
        budget = int(json.loads(BUDGET_FILE.read_text()).get("budget", 0))

    print(f"判据盲区 {len(findings)} 个（预算 {budget}）")
    for item in findings:
        print(f"  · {item['gate']}：{'；'.join(item['issues'])}")

    if args.json:
        Path(args.json).write_text(json.dumps({"findings": findings, "budget": budget},
                                              ensure_ascii=False, indent=1) + "\n")
    if args.list:
        return 0
    if len(findings) > budget:
        print(f"✗ 盲区 {len(findings)} > 预算 {budget}：判据给出的绿灯不覆盖它该管的那片代码")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
