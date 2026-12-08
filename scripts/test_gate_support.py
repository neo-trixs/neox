#!/usr/bin/env python3
"""gate_support 的自测：它自己坏了，全仓库 90 多条判据会一起「假绿」。

这不是在测「代码」，是在测「判据的基础设施」——因为一套会静默返回空串的
helper，比没有 helper 更危险：所有依赖它的判据都会变成永远通过。

验的六件事：
  1. find_symbol 能找到真实存在的符号
  2. find_symbol 对不存在的符号返回 None（不是抛异常、也不是随便返回个文件）
  3. require_symbol 在符号不存在时**明确报错**，错误文案里带符号名（而不是静默通过）
  4. balanced_block 按花括号配平，能把嵌套结构完整取出来
  5. block 在结束锚点不存在时报错（不会悄悄截到文件末尾）
  6. marker_block 通过 MARK 找到搬家后的文件
"""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))

import gate_support  # noqa: E402

problems: list[str] = []


def check(condition: bool, message: str) -> None:
    if not condition:
        problems.append(message)


# 1. 真实符号找得到，且真的指向声明它的文件
path = gate_support.find_symbol(r"enum DYTelegram\b|struct DYTelegram\b")
check(path is not None, "find_symbol 找不到 DYTelegram（基础设施坏了）")
if path is not None:
    check("DYTelegram" in path.read_text(encoding="utf-8"), "find_symbol 返回的文件里没有这个符号")

# 2. 不存在的符号必须返回 None
check(gate_support.find_symbol(r"definitely_not_a_real_symbol_zzz") is None,
      "find_symbol 对不存在的符号返回了东西 —— 会让判据假绿")

# 3. require_symbol 必须响亮地失败
try:
    gate_support.require_symbol(r"definitely_not_a_real_symbol_zzz")
    problems.append("require_symbol 对不存在的符号没有报错 —— 这会让判据静默通过")
except AssertionError as error:
    check("definitely_not_a_real_symbol_zzz" in str(error), "报错文案里没带符号名，排障会变慢")

# 4. 花括号配平：嵌套结构要完整取出
sample = "struct Outer {\n    struct Inner {\n        let x = 1\n    }\n    let y = 2\n}\nstruct Next {}"
block = gate_support.balanced_block(sample, "struct Outer {")
check(block.strip().endswith("}"), "balanced_block 没取到结尾的 }")
check("struct Inner" in block and "let y = 2" in block, "balanced_block 切丢了嵌套内容")
check("struct Next" not in block, "balanced_block 多吃了后面的声明")

# 5. block 在结束锚点缺失时必须报错
try:
    gate_support.block(sample, "struct Outer {", "// 不存在的结束锚点")
    problems.append("block 在结束锚点缺失时没有报错 —— 会静默截到文件末尾")
except AssertionError:
    pass

# 6. marker_block：按 MARK 找搬家后的文件
marker = "// MARK: - classic-channel-navigation\n"
try:
    file_path, text = gate_support.file_with_marker(marker)
    check(marker in text, "file_with_marker 找到的文件里没有这个标记")
    check(file_path.name != "DYUpstreamFeedScreen.swift",
          "这个标记应该已经搬离 DYUpstreamFeedScreen（若搬回来了，说明这条用例过期了）")
except AssertionError as error:
    problems.append(f"file_with_marker 找不到 MARK：{error}")

if problems:
    print(f"gate_support 自测：{len(problems)} 个问题")
    for problem in problems:
        print("  ✗ " + problem)
    sys.exit(1)

print("gate_support 自测：6 项全过（找符号 / 找不到就报错 / 配平 / 标记定位）")
