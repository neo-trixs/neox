#!/usr/bin/env python3
"""测试/脚本里引用的可访问标识，必须在 App 源码里真的存在。

为什么单独一条（本轮第三次同类事故）：
改了产品主张 —— 底栏从「会话/发现/我」变成「发现/信息/我」，
`douyin.tab.recommend` 就变成了 `douyin.tab.discover`。
但测试还在找旧名字，于是 UI 测试报的错是
「启动 30 秒后底部标签栏还是空的 —— 根视图没渲染（白屏）」——
**看着像白屏回归，实际是找错了名字**。这种误诊比红本身更贵。

判据做法：把 App 源码里所有 accessibilityIdentifier 的字面量前缀收集起来，
再要求 neoxUITests/ 与 scripts/ 里出现的标识都能匹配到其中之一。
带插值的标识（im.row.\\(chat.id)）按前缀匹配，不做字符串精确比较。
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

ID_DECL = re.compile(r'accessibilityIdentifier\(\s*"([^"]+)"')
# 右侧栏的槽位标识不是 accessibilityIdentifier(...) 字面量，而是 DYRailSlot(id:) 的参数，
# 运行时才被赋成 accessibilityIdentifier(slot.id)。判据要认这一种，否则真存在的标识会被报成"不存在"。
SLOT_DECL = re.compile(r'DYRailSlot\(\s*id:\s*"([^"]+)"')
# 测试与设备驱动脚本里引用的标识（只认带点的命名空间式标识，避免把普通字符串当标识）
ID_REF = re.compile(r'"((?:douyin|im|discover|settings|source|proxy|account|feed|live)\.[a-zA-Z0-9_.]*)"')

SCAN_REFS = [ROOT / "neoxUITests", ROOT / "scripts", ROOT / "neoxCoreTests"]


def app_id_prefixes() -> set[str]:
    prefixes: set[str] = set()
    for path in (ROOT / "neox").rglob("*.swift"):
        text = path.read_text(errors="replace")
        for match in list(ID_DECL.finditer(text)) + list(SLOT_DECL.finditer(text)):
            literal = match.group(1)
            # 插值之前的部分就是前缀：im.row.\(chat.id) → "im.row."
            cut = literal.split("\\(")[0]
            prefixes.add(cut)
    return prefixes


RAWVALUE = re.compile(r'accessibilityIdentifier\(\s*"([^"\\]*)\\\(\s*([A-Za-z_][A-Za-z0-9_]*)\.rawValue\s*\)')
VAR_TYPE = re.compile(r'(?:var|let|selected)\s*' + r':?' + r'\s*([A-Za-z_][A-Za-z0-9_]*)\s*:\s*([A-Z][A-Za-z0-9_]*)')


def dynamic_ids() -> set[str]:
    r"""把 `"douyin.tab.\(tab.rawValue)"` 这类运行期拼出来的标识，解析成具体值。

    为什么必须做：底栏从 recommend 改名成 discover 时，**前缀没变**（都是 douyin.tab.），
    纯前缀匹配完全看不出问题 —— 而 UI 测试正是找不到这个标识才报「白屏」。
    解析方式：取同文件里该变量声明的类型，再把该 enum 的 case rawValue 拼回去。
    """
    # 枚举候选**要在全 App 范围内收集**，不能只看当前文件：
    # 之前是"文件内找枚举"，于是在视图文件里新加一个无关的小枚举（比如
    # `enum DYMineStage { case accounts, profile }`）就会把这个文件里所有
    # `"\(k.rawValue)"` 都按它来解析，凭空造出三个「标识不存在」的假红。
    # 变量类型常常是函数参数、声明在别的文件，跨文件解析才是对的做法。
    candidates: dict[str, set[str]] = {}
    files: list[tuple[Path, str]] = []
    for path in (ROOT / "neox").rglob("*.swift"):
        text = path.read_text(errors="replace")
        files.append((path, text))
        for enum_match in re.finditer(r'enum\s+([A-Za-z_][A-Za-z0-9_]*)[^{]*\{([^}]*)', text, re.S):
            # `case discover, messages, mine` 一行多个 case；也允许多行续写，
            # 但只认"整段都是标识符"的片段 —— 用 \s 直通会把后面的 `var id` 一起吃进来。
            cases: set[str] = set()
            for line in enum_match.group(2).splitlines():
                stripped = line.strip()
                if not stripped.startswith("case "):
                    continue
                for part in stripped[5:].split(","):
                    candidate = part.strip()
                    if candidate and re.fullmatch(r"[a-z][A-Za-z0-9_]*", candidate):
                        cases.add(candidate)
            if cases:
                candidates.setdefault(enum_match.group(1), set()).update(cases)

    # Int 枚举（`case comment = 2`）的 rawValue 是数字，上面那轮只收小写标识符，
    # 于是 `"douyin.notice.filter.\(g.rawValue)"` 拼出来的 `…filter.2` 会被误判成"不存在"。
    numeric: set[str] = set()
    for _path, text in files:
        for enum_match in re.finditer(r'enum\s+[A-Za-z_][A-Za-z0-9_]*\s*:\s*Int\b[^{]*\{', text):
            body = text[enum_match.end():]
            depth, end = 1, 0
            for end, char in enumerate(body):
                if char == "{":
                    depth += 1
                elif char == "}":
                    depth -= 1
                    if depth == 0:
                        break
            for value in re.findall(r"case\s+[a-z][A-Za-z0-9_]*\s*=\s*(-?\d+)", body[:end]):
                numeric.add(value)

    resolved: set[str] = set()
    for _path, text in files:
        for prefix, _variable in RAWVALUE.findall(text):
            for cases in candidates.values():
                for case in cases:
                    resolved.add(prefix + case)
            for value in numeric:
                resolved.add(prefix + value)
    return resolved


def matches(identifier: str, prefixes: set[str], resolved: set[str] | None = None) -> bool:
    if identifier in prefixes:
        return True
    if resolved and identifier in resolved:
        return True
    # 允许 "im.row.abc123" 由前缀 "im.row." 生成；但 rawValue 拼出来的标识必须命中具体值，
    # 否则「改名」这种最需要拦的错会被前缀放过去。
    for prefix in prefixes:
        if not (prefix.endswith(".") and identifier.startswith(prefix)):
            continue
        tail = identifier[len(prefix):]
        if resolved and any(r.startswith(prefix) for r in resolved):
            continue          # 这个前缀由 rawValue 生成 ⇒ 只认具体值
        return True
    return False


BASELINE = ROOT / "config/a11y-id-baseline.txt"


def baseline() -> set[tuple[str, str]]:
    """已知不一致（历史债）。棘轮：只能减少 —— 修掉一条就删一行。"""
    if not BASELINE.exists():
        return set()
    rows: set[tuple[str, str]] = set()
    for line in BASELINE.read_text().splitlines():
        if not line.strip() or line.startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) == 2:
            rows.add((parts[0].strip(), parts[1].strip()))
    return rows


def main() -> int:
    prefixes = app_id_prefixes()
    resolved = dynamic_ids()
    if not prefixes:
        print("标识判据：1 个问题")
        print("  ✗ 没从 App 源码里读到任何 accessibilityIdentifier（路径变了？这条判据会空转）")
        return 1

    problems: list[str] = []
    checked = 0
    for base in SCAN_REFS:
        if not base.exists():
            continue
        for path in base.rglob("*"):
            if path.suffix not in {".swift", ".py", ".sh"} or not path.is_file():
                continue
            text = path.read_text(errors="replace")
            for match in ID_REF.finditer(text):
                identifier = match.group(1)
                checked += 1
                if matches(identifier, prefixes, resolved):
                    continue
                known = baseline()
                if (str(path.relative_to(ROOT)), identifier) in known:
                    continue
                problems.append(f"{path.relative_to(ROOT)} 引用了不存在的标识 {identifier}")

    if problems:
        # 同名重复只报一次
        unique = sorted(set(problems))
        print(f"标识判据：{len(unique)} 个问题")
        for problem in unique:
            print("  ✗ " + problem)
        print("\n提示：这通常是「改了标识但没改调用点」。UI 测试找不到标识时会报成白屏/超时，")
        print("      看起来像渲染回归，实际只是名字对不上。")
        print("      历史债在 config/a11y-id-baseline.txt 里（只能减少，不能增加）。")
        return 1
    print(f"标识判据：0 个问题（{len(prefixes)} 个前缀 + {len(resolved)} 个运行期拼出的具体值，"
          f"{checked} 处引用全部对得上）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
