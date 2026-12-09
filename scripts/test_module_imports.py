#!/usr/bin/env python3
"""用了 NeoxCore 的符号却没 import —— 这类错 `swiftc -parse` 查不出，CI 一编就红。

深度判据（治一类，不是一处）：
本地只有 Command Line Tools，没有 iOS SDK，App 目标编不了；
于是"少写一行 import"这种错误只有 CI 才会发现，一来一回就是十分钟。
这条判据把这类错误的反馈时间从「一次 CI」压到「一次提交前」。
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CORE = ROOT / "Packages/NeoxCore/Sources/NeoxCore"
APP = ROOT / "neox"

DECL = re.compile(r"^(?:@\w+\s+)*(?:public |internal |private |fileprivate |final |open )*"
                  r"(?:class|struct|enum|actor|protocol|typealias)\s+([A-Za-z_][A-Za-z0-9_]*)")



def core_symbols() -> set[str]:
    symbols: set[str] = set()
    for path in CORE.rglob("*.swift"):
        for line in path.read_text().splitlines():
            if line[:1].isspace():
                continue
            match = DECL.match(line)
            if match:
                symbols.add(match.group(1))
    # 只认类型名（首字母大写、长度够）。小写名字（now / id / matches）是值和方法，
    # 拿来判 import 全是误报 —— 那种判据比没有更糟。
    return {s for s in symbols if s[:1].isupper() and len(s) > 6}


def main() -> int:
    symbols = core_symbols()
    if not symbols:
        print("import 判据：1 个问题")
        print("  ✗ 没读到 NeoxCore 的符号（路径变了？那这条判据就是空的）")
        return 1

    problems: list[str] = []
    for path in sorted(APP.rglob("*.swift")):
        text = path.read_text()
        if "import NeoxCore" in text:
            continue
        used = sorted({s for s in symbols if re.search(rf"\b{re.escape(s)}\b", text)})
        if used:
            problems.append(f"{path.relative_to(ROOT)} 用了 {', '.join(used[:3])}"
                            f"{' 等' if len(used) > 3 else ''} 却没 import NeoxCore")

    if problems:
        print(f"import 判据：{len(problems)} 个问题")
        for problem in problems:
            print("  ✗ " + problem)
        return 1
    print(f"import 判据：0 个问题（{len(symbols)} 个 NeoxCore 符号，用到即 import）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
