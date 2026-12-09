#!/usr/bin/env python3
"""全 App 目标里不许有重名类型。

为什么要有这条：`swiftc -parse` 查不出重名（它按文件解析，不做全局符号表），
本地全绿、CI 一编译就 `invalid redeclaration of 'X'` —— 这一整轮就是被这个绊住的。
判据只看顶层声明（行首无缩进），嵌套类型不在其列。
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DECL = re.compile(r"^(?:@\w+\s+)*(?:public |internal |private |fileprivate |final |open )*"
                  r"(?:class|struct|enum|actor|protocol|typealias)\s+([A-Za-z_][A-Za-z0-9_]*)")


def main() -> int:
    seen: dict[str, list[str]] = {}
    for path in sorted((ROOT / "neox").rglob("*.swift")):
        depth = 0          # 条件编译深度
        for number, line in enumerate(path.read_text().splitlines(), 1):
            stripped = line.strip()
            if stripped.startswith("#if"):
                depth += 1
                continue
            if stripped.startswith("#endif"):
                depth = max(0, depth - 1)
                continue
            # 只在「无条件」位置声明才算重名：VLC 的 iOS/桌面两套实现、
            # NEOX_DUO_APIS 的灰度分支本来就是同名共存，那是设计不是撞车。
            if depth > 0 or line[:1].isspace():
                continue
            match = DECL.match(line)
            if match:
                seen.setdefault(match.group(1), []).append(f"{path.relative_to(ROOT)}:{number}")

    dupes = {name: places for name, places in seen.items() if len(places) > 1}
    if dupes:
        print(f"重名判据：{len(dupes)} 组重名")
        for name, places in sorted(dupes.items()):
            print(f"  ✗ {name}: " + ", ".join(places))
        return 1
    print(f"重名判据：0 组（{len(seen)} 个顶层类型）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
