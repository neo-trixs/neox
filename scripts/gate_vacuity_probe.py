#!/usr/bin/env python3
"""判据空洞探针：一个绿的判据，可能什么都没在验。

上上轮发现 47 个判据早已烂掉（引用改名前的老文件）——那些至少会**红**。
更阴的是相反的一类：判据里断言「源码必须包含 X」，而 X 早就不存在了，
于是它因为别的原因绿着，或者它断言的是「不包含 Y」而 Y 从来没被写过 —— 永远绿，永远无事。

做法（纯静态，不跑判据）：
  1. 从判据里抽出它要求源码**出现**的字面量（`"X" in body` / `.index("X")` / `assertIn("X"`）
  2. 每个长度 ≥ 8 的字面量，去 neox/ 下所有 Swift 文件里找
  3. 一个判据如果 ≥3 个这样的字面量**全部**找不到 ⇒ 记为「疑似空洞」
  4. 疑似空洞数量超过 config/gates-vacuity-budget.json 的 budget ⇒ 判红

预算只准减：新写的判据如果一上来就空洞，这里会立刻拦住。
"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUDGET_FILE = ROOT / "config/gates-vacuity-budget.json"

# 判据里「要求在源码中出现」的四种常见写法
PRESENCE_PATTERNS = (
    re.compile(r'"((?:[^"\\]|\\.){8,})"\s+in\s+'),
    re.compile(r'\.index\(\s*"((?:[^"\\]|\\.){8,})"'),
    re.compile(r'assertIn\(\s*"((?:[^"\\]|\\.){8,})"'),
    re.compile(r'assertTrue\(\s*"((?:[^"\\]|\\.){8,})"\s+in\s+'),
)


def source_corpus() -> str:
    parts = []
    for path in ROOT.glob("neox/**/*.swift"):
        parts.append(path.read_text(errors="replace"))
    return "\n".join(parts)


def probe(corpus: str) -> list[dict]:
    suspects = []
    for gate in sorted((ROOT / "scripts").glob("test_*.py")):
        text = gate.read_text(errors="replace")
        # 只看真在读 neox Swift 源码的判据；断言脚本/流水线/环境变量的判据不适用本探针
        if ".swift" not in text:
            continue
        literals: list[str] = []
        for pattern in PRESENCE_PATTERNS:
            literals += [m.group(1) for m in pattern.finditer(text)]
        # 只留「像 Swift 源码片段」的断言：环境变量、URL、十六进制这类测试夹具不算
        # （否则 test_sim_runtime.py 里的 'UDID=UDID-182' 会被误判成空洞）
        def looks_like_code(item: str) -> bool:
            if len(item) < 8 or "\\" in item:
                return False
            if re.fullmatch(r"[A-Za-z_0-9=.\-/]+", item) and "(" not in item:
                return False
            # 必须真像代码：有括号/闭包/keyword/赋值，而不是路径或纯标识符
            return any(token in item for token in ("(", "{", "func ", "let ", "var ",
                                                   "case ", "->", " = "))
        literals = [item for item in dict.fromkeys(literals) if looks_like_code(item)]
        if len(literals) < 3:
            continue
        missing = [item for item in literals if item not in corpus]
        if len(missing) == len(literals):
            suspects.append({"gate": gate.name, "checked": len(literals),
                             "missing": missing[:3]})
    return suspects


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="判据空洞探针")
    parser.add_argument("--json", help="结果写 JSON")
    parser.add_argument("--list", action="store_true", help="只列疑似空洞，不比对预算")
    args = parser.parse_args(argv)

    suspects = probe(source_corpus())
    budget = 0
    if BUDGET_FILE.exists():
        budget = int(json.loads(BUDGET_FILE.read_text()).get("budget", 0))

    print(f"疑似空洞判据 {len(suspects)} 个（预算 {budget}）")
    for item in suspects:
        print(f"  · {item['gate']}：{item['checked']} 个「要求出现」的字面量一个都找不到，"
              f"例如 {item['missing'][0][:40]!r}")

    if args.json:
        Path(args.json).write_text(json.dumps({"suspects": suspects, "budget": budget},
                                              ensure_ascii=False, indent=1) + "\n")
    if args.list:
        return 0
    if len(suspects) > budget:
        print(f"✗ 空洞 {len(suspects)} > 预算 {budget}：新判据在验不存在的东西，或者预算该下调了")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
