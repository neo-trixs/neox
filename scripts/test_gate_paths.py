#!/usr/bin/env python3
"""元判据：判据里写死的源码路径必须真的存在。

为什么需要它：这批判据里绝大多数是「读某个 .swift 文件，断言里面某段文本」。
代码一搬家，路径就指向空气 —— 而 Python 的 `read_text()` 会直接抛错，
可是有些写法（`if path.exists(): ...`、`try: read except: pass`）会把这种错吞掉，
判据从此永远通过。这一条在「读完就信」之前先把路径核对一遍。

两类问题都会被点名：
  1. 字面路径不存在（文件被删/改名/搬家）
  2. 判据读源码却没走 gate_support，且路径不在仓库里

新增判据时不需要登记任何东西 —— 它自动扫 scripts/test_*.py。
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "scripts"

PATH_PATTERN = re.compile(
    r'["\']((?:neox|neoxCoreTests|neoxTests|neoxUITests|Packages|scripts|config|docs)/'
    r'[^"\'\n]*?\.(?:swift|json|yml|yaml|plist|xcscheme|py|md))["\']'
)

problems: list[str] = []

gates = sorted(p for p in SCRIPTS.glob("test_*.py") if p.name != Path(__file__).name)
for gate in gates:
    text = gate.read_text(encoding="utf-8", errors="ignore")
    for literal in sorted(set(PATH_PATTERN.findall(text))):
        if "*" in literal or "%" in literal:
            continue          # 通配/格式化路径没法静态核对
        if not (ROOT / literal).exists():
            problems.append(f"{gate.name}: 路径不存在 → {literal}")

if problems:
    print(f"判据路径检查：{len(problems)} 个问题")
    for problem in problems:
        print("  ✗ " + problem)
    print("\n处理办法：把路径改成 gate_support.find_symbol/require_symbol（按符号找），")
    print("或在代码真的搬家后改成新地址。别让判据指向空气。")
    sys.exit(1)

print(f"判据路径检查：{len(gates)} 个判据里写死的源码路径全部存在")
