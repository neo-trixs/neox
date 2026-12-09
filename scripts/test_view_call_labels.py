#!/usr/bin/env python3
"""判据：自定义视图的调用点，实参标签顺序必须和声明一致。

为什么单列一条（本轮 CI 红了两次，都是这一类）：
```
error: incorrect argument labels in call (have '…onLike:onCollect:onDislike:onDoubleTap:…',
       expected '…onLike:onCollect:onDoubleTap:…onDislike:…')
```
SwiftUI 的视图 init 是**按标签顺序**匹配的，`onDislike` 写在 `onToast` 前面就编不过。
这种错 `swiftc -parse` 看不出来（语法是对的），只有真编译才报 —— 而本机没有 iOS SDK，
于是一轮 CI（十分钟）只为了告诉我"标签顺序不对"。这条判据把它提前到本地：

做法（只查「确定有问题」的那一类，不猜）：
  1. 从每个 `struct X: View` 的 `init(` 里取声明顺序的标签列表；
  2. 到处找 `X(` 的调用点，按出现顺序取实参标签；
  3. **只有当**调用点的标签全都在声明里、但相对顺序不同时，才报红。

所以这条判据不会因为"少传了可选参数"或"用了尾随闭包"而误报。

Run: python3 scripts/test_view_call_labels.py
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCES = sorted((ROOT / "neox").rglob("*.swift"))

DECL = re.compile(r"struct\s+([A-Za-z_][A-Za-z0-9_]*)\s*:\s*View\b")
LABEL = re.compile(r"(?:^|[(,])\s*([A-Za-z_][A-Za-z0-9_]*)\s*:(?!:)")


def brace_block(text: str, start: int) -> str:
    """从 start 处的 '{' 开始，返回配对的内容。"""
    depth = 0
    for index in range(start, len(text)):
        if text[index] == "{":
            depth += 1
        elif text[index] == "}":
            depth -= 1
            if depth == 0:
                return text[start:index]
    return text[start:]


def declared_labels(text: str, type_name: str) -> list[str]:
    """该类型所有 init 声明里的标签顺序（取最长的那一个，通常是最完整的）。"""
    best: list[str] = []
    for match in re.finditer(r"\binit\s*\(", text):
        after = text[match.end():]
        # 括号要配对找：参数类型里全是 ()，`find(")")` 会在第一个 `()` 就截断
        depth, close = 1, -1
        for index, char in enumerate(after):
            if char == "(":
                depth += 1
            elif char == ")":
                depth -= 1
                if depth == 0:
                    close = index
                    break
        if close < 0:
            continue
        signature = after[:close]
        labels = [label for label in LABEL.findall(signature)]
        if len(labels) > len(best):
            best = labels
    return best


def call_labels(text: str, type_name: str) -> list[tuple[int, list[str]]]:
    """所有 `TypeName(` 调用的实参标签（跳过声明本身与 `TypeName.init`）。"""
    out: list[tuple[int, list[str]]] = []
    for match in re.finditer(rf"(?<![A-Za-z0-9_.]){type_name}\s*\(", text):
        # 声明处：前面是 struct/class 关键字
        head = text[max(0, match.start() - 30):match.start()]
        if re.search(r"struct\s+$|class\s+$|enum\s+$", head):
            continue
        after = text[match.end():]
        depth, close = 1, -1
        for index, char in enumerate(after):
            if char in "([{":
                depth += 1
            elif char in ")]}":
                depth -= 1
                if depth == 0:
                    close = index
                    break
        if close < 0:
            continue
        args = after[:close]
        # 只认第一层的实参标签：括号/闭包内部的逗号不算分隔。
        labels: list[str] = []
        depth = 0
        piece = ""
        for char in args:
            if char in "([{":
                depth += 1
            elif char in ")]}":
                depth -= 1
            if char == "," and depth == 0:
                found = re.match(r"\s*([A-Za-z_][A-Za-z0-9_]*)\s*:(?!:)", piece)
                if found:
                    labels.append(found.group(1))
                piece = ""
                continue
            if depth == 0:
                piece += char
        found = re.match(r"\s*([A-Za-z_][A-Za-z0-9_]*)\s*:(?!:)", piece)
        if found:
            labels.append(found.group(1))
        out.append((match.start(), labels))
    return out


def main() -> int:
    declarations: dict[str, list[str]] = {}
    texts: dict[Path, str] = {}
    for path in SOURCES:
        text = path.read_text(errors="replace")
        texts[path] = text
        for match in DECL.finditer(text):
            name = match.group(1)
            block = brace_block(text, text.index("{", match.end()))
            labels = declared_labels(block, name)
            if labels:
                declarations[name] = labels

    problems: list[str] = []
    for path, text in texts.items():
        for name, order in declarations.items():
            if name not in text:
                continue
            for offset, labels in call_labels(text, name):
                if len(labels) < 2:
                    continue
                known = [label for label in labels if label in order]
                if len(known) < 2 or len(known) != len(labels):
                    continue          # 有声明外的标签：可能是重载，不猜
                expected = sorted(known, key=order.index)
                if known != expected:
                    line = text.count("\n", 0, offset) + 1
                    first = next(i for i, (a, b) in enumerate(zip(known, expected)) if a != b)
                    window = slice(max(0, first - 1), first + 3)
                    problems.append(
                        f"{path.relative_to(ROOT)}:{line} {name}(…) 第 {first + 1} 个标签起不对："
                        f"写的是 {known[window]}，声明要求 {expected[window]}")

    if problems:
        print(f"调用标签判据：{len(problems)} 个问题（真编译会报 incorrect argument labels）")
        for problem in problems[:20]:
            print("  ✗ " + problem)
        return 1
    print(f"调用标签判据：{len(declarations)} 个自定义视图，调用点标签顺序全部与声明一致")
    return 0


if __name__ == "__main__":
    sys.exit(main())
