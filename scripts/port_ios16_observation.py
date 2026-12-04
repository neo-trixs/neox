#!/usr/bin/env python3
"""iOS 17 `@Observable` → iOS 16 `ObservableObject` 转换（DouDuo）。

判据（宁少改不多改）：
  - 只转换 `@Observable` 标注的 class；
  - 类体顶层（4 空格缩进）的**存储** `var` 加 `@Published`；`let` / `static` 不动；
  - 计算属性（行内没有 `=`）不动；
  - 去掉 `@ObservationIgnored`（Observation 框架专属，ObservableObject 不认）。

使用点：
  - `@State private var x: T` / `= T(...)` / `= T.shared`（T ∈ 上述类）→ `@StateObject`
  - `@Bindable var x: T` → `@ObservedObject`
  - 初始化里的 `State(initialValue:)` → `StateObject(wrappedValue:)`（仅这些类型）

用法：
  python3 scripts/port_ios16_observation.py --dry-run
  python3 scripts/port_ios16_observation.py --apply
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "DouDuo"

OBSERVABLE_TOKEN = "@Observable"
CLASS_DECL = re.compile(r"class\s+(\w+)\s*([^{]*)\{")
STORED_VAR = re.compile(r"^(\s{4})((?:private\(set\)|private|fileprivate|public|internal)\s+)*var\s+(\w+)")


def body_close(src: str, open_brace: int) -> int:
    depth = 0
    for i in range(open_brace, len(src)):
        ch = src[i]
        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth == 0:
                return i
    return -1


def convert_one(src: str, start: int):
    """返回 (新源, 类名) 或 None。"""
    m = CLASS_DECL.search(src, start)
    if not m:
        return None
    name, inherits = m.group(1), m.group(2).strip()
    brace = src.index("{", m.end() - 1)
    close = body_close(src, brace)
    if close < 0:
        return None

    prefix = src[start:m.start()].replace(OBSERVABLE_TOKEN, "")
    decl = src[m.start():brace].replace(OBSERVABLE_TOKEN, "")
    if inherits.startswith(":"):
        protocols = inherits[1:].strip()
        decl = decl.replace(inherits, f": {protocols}, ObservableObject")
    else:
        decl = re.sub(rf"class\s+{name}", f"class {name}: ObservableObject", decl, count=1)

    body_lines = []
    for line in src[brace:close].split("\n"):
        line = line.replace("@ObservationIgnored ", "").replace("@ObservationIgnored", "")
        sm = STORED_VAR.match(line)
        stripped = line.strip()
        if sm and "{" not in line and not stripped.startswith(("static", "let ", "@Published")):
            indent = sm.group(1)
            rest = line[len(indent):]
            line = f"{indent}@Published {rest}".rstrip()
        body_lines.append(line)

    new = src[:start] + prefix + decl + "\n".join(body_lines) + src[close:]
    return new, name


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--apply", action="store_true")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()
    apply = args.apply and not args.dry_run

    classes: dict[str, str] = {}
    transformed: dict[Path, str] = {}

    for path in sorted(SRC.rglob("*.swift")):
        src = path.read_text(encoding="utf-8")
        if OBSERVABLE_TOKEN not in src:
            continue
        count = 0
        while True:
            idx = src.find(OBSERVABLE_TOKEN)
            if idx < 0:
                break
            res = convert_one(src, idx)
            if res is None:
                src = src[:idx] + src[idx + len(OBSERVABLE_TOKEN):]
                continue
            src, name = res
            classes[name] = str(path.relative_to(ROOT))
            count += 1
        transformed[path] = src
        print(f"{'APPLY' if apply else 'DRY  '} {path.relative_to(ROOT)}: @Observable→ObservableObject×{count}")

    # 使用点改写
    if classes:
        alt = "|".join(map(re.escape, classes))
        converted_props: set[str] = set()
        patterns = [
            (rf"@State private var (\w+): ({alt})\b", r"@StateObject private var \1: \2"),
            (rf"@State private var (\w+) = ({alt})\(", r"@StateObject private var \1 = \2("),
            (rf"@State private var (\w+) = ({alt})\.shared", r"@StateObject private var \1 = \2.shared"),
            (rf"@Bindable var (\w+): ({alt})\b", r"@ObservedObject var \1: \2"),
        ]
        for path in sorted(SRC.rglob("*.swift")):
            src = transformed.get(path) or path.read_text(encoding="utf-8")
            before = src
            for m in re.finditer(rf"@State(?:Object)? private var (\w+)(?::|\s*=\s*)((?:{alt}))\b", src):
                converted_props.add(m.group(1))
            for pat, repl in patterns:
                src = re.sub(pat, repl, src)
            # 初始化里的 State(initialValue:) 只对「持有被转换类型的属性名」改写，
            # 否则会误伤普通的 @State 值类型（那是 iOS 16 原生 API）。
            for prop in converted_props:
                src = re.sub(rf"_({prop}) = State\(initialValue:",
                             rf"_\1 = StateObject(wrappedValue:", src)
            if src != before:
                transformed[path] = src
                print(f"{'APPLY' if apply else 'DRY  '} {path.relative_to(ROOT)}: 使用点改写")

    if apply:
        for path, src in transformed.items():
            path.write_text(src, encoding="utf-8")

    print("\n== 转换的类 ==")
    for k, v in sorted(classes.items()):
        print(f"  {k:24s} {v}")
    print(f"  共 {len(classes)} 个；写盘 {'是' if apply else '否（dry-run）'}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
