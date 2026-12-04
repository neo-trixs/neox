#!/usr/bin/env python3
"""iOS 26 → iOS 16 降级 codemod（DouDuo）。

判据：只做「可机械判定」的调用点改名，一律宁可少改不可改错：
  1. `.onChange(of: X) { a, b in … }`（双参闭包，iOS 17 才有的重载）→ `.ddOnChange(…)`
     单参 `.onChange(of:) { v in … }` 是 iOS 14 API，**不碰**。
  2. `.onGeometryChange(for:…)`      → `.ddOnGeometryChange(for:…)`（iOS 18）
  3. `.glassEffect(…)`               → `.ddGlassEffect(…)`（iOS 26；DDGlass 与 Glass 同形）
  4. `.buttonStyle(.glassProminent)` → `.ddGlassProminentButton()`
  5. `.scrollPosition(id:`           → `.ddScrollPosition(id:`（iOS 17）
  6. `.contentMargins(`              → `.ddContentMargins(`
  7. `.defaultScrollAnchor(`         → `.ddDefaultScrollAnchor(`
  8. `.safeAreaPadding(`             → `.ddSafeAreaPadding(`
  9. `.containerRelativeFrame(`      → `.ddContainerRelativeFrame(`
 10. `.sensoryFeedback(`             → `.ddSensoryFeedback(`

用法：
  python3 scripts/port_ios16.py --dry-run     # 只打印将改的行
  python3 scripts/port_ios16.py --apply       # 真改
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SRC = ROOT / "DouDuo"

#: 纯名字映射（前导点保证只匹配修饰符调用，不误伤声明）
RENAMES = [
    (".onGeometryChange(", ".ddOnGeometryChange("),
    (".glassEffect(", ".ddGlassEffect("),
    (".buttonStyle(.glassProminent)", ".ddGlassProminentButton()"),
    (".contentMargins(", ".ddContentMargins("),
    (".defaultScrollAnchor(", ".ddDefaultScrollAnchor("),
    (".safeAreaPadding(", ".ddSafeAreaPadding("),
    (".containerRelativeFrame(", ".ddContainerRelativeFrame("),
    (".sensoryFeedback(", ".ddSensoryFeedback("),
    (".scrollTargetLayout(", ".ddScrollTargetLayout("),
    (".scrollClipDisabled(", ".ddScrollClipDisabled("),
    (".onScrollGeometryChange(", ".ddOnScrollGeometryChange("),
    (".onScrollPhaseChange(", ".ddOnScrollPhaseChange("),
    (".scrollEdgeEffectHidden(", ".ddScrollEdgeEffectHidden("),
    (".contentTransition(.numericText())", ".ddNumericTextTransition()"),
    (".scrollBounceBehavior(", ".ddScrollBounceBehavior("),
    (".contentShape(.capsule)", ".contentShape(Capsule())"),
    (".contentShape(.circle)", ".contentShape(Circle())"),
    (".contentShape(.rect(", ".contentShape(RoundedRectangle("),
    (".contentShape(.rect)", ".contentShape(Rectangle())"),
    (".clipShape(.rect)", ".clipShape(Rectangle())"),
    (".containerShape(.rect(", ".containerShape(RoundedRectangle("),
    # iOS 17 的静态 Shape 简写（`.capsule` / `.circle` / `.rect`）在 16 上不存在
    (".clipShape(.circle)", ".clipShape(Circle())"),
    (".clipShape(.capsule)", ".clipShape(Capsule())"),
    (".clipShape(.rect(", ".clipShape(RoundedRectangle("),
    ("in: .circle", "in: Circle()"),
    ("in: .capsule", "in: Capsule()"),
    ("in: .rect(", "in: RoundedRectangle("),

]
SCROLL_POSITION = ".scrollPosition(id:"

ON_CHANGE = ".onChange(of:"


def closure_is_two_param(src: str, open_brace: int) -> bool:
    """`open_brace` 指向 `{`；判断紧随其后的参数表是否为 `a, b in`。"""
    depth = 0
    i = open_brace
    limit = min(len(src), open_brace + 400)
    while i < limit:
        ch = src[i]
        if ch in "([{":
            depth += 1
        elif ch in ")]}":
            depth -= 1
            if depth == 0:
                return False
        elif ch == "\n" and depth == 1:
            return False
        elif depth == 1 and ch == "i" and src.startswith("in", i):
            header = src[open_brace + 1:i]
            return "," in header
        i += 1
    return False


def matching_paren(src: str, open_paren: int) -> int:
    depth = 0
    for i in range(open_paren, len(src)):
        ch = src[i]
        if ch == "(":
            depth += 1
        elif ch == ")":
            depth -= 1
            if depth == 0:
                return i
    return -1


def convert_on_change(src: str) -> tuple[str, int]:
    out, hits, cursor = [], 0, 0
    while True:
        idx = src.find(ON_CHANGE, cursor)
        if idx < 0:
            out.append(src[cursor:])
            break
        paren = src.find("(", idx)
        end = matching_paren(src, paren)
        if end < 0:
            out.append(src[cursor:])
            break
        brace = src.find("{", end)
        if brace < 0 or src[end + 1:brace].strip():
            out.append(src[cursor:end + 1])
            cursor = end + 1
            continue
        if closure_is_two_param(src, brace):
            out.append(src[cursor:idx])
            out.append(".ddOnChange(of:")
            cursor = idx + len(ON_CHANGE)
            hits += 1
        else:
            out.append(src[cursor:end + 1])
            cursor = end + 1
    return "".join(out), hits


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--apply", action="store_true")
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()
    apply = args.apply and not args.dry_run

    files = sorted(SRC.rglob("*.swift"))
    totals: dict[str, int] = {}
    changed_files = 0
    for path in files:
        if path.name == "DDCompat.swift":
            continue
        src = original = path.read_text(encoding="utf-8")
        per: dict[str, int] = {}

        src, n = convert_on_change(src)
        if n:
            per[".onChange(双参)"] = n

        for old, new in RENAMES:
            c = src.count(old)
            if c:
                src = src.replace(old, new)
                per[old] = c

        c = src.count(SCROLL_POSITION)
        if c:
            src = src.replace(SCROLL_POSITION, ".ddScrollPosition(id:")
            per[SCROLL_POSITION] = c

        if src == original:
            continue
        changed_files += 1
        for k, v in per.items():
            totals[k] = totals.get(k, 0) + v
        rel = path.relative_to(ROOT)
        print(f"{'APPLY' if apply else 'DRY  '} {rel}: " + ", ".join(f"{k}×{v}" for k, v in per.items()))
        if apply:
            path.write_text(src, encoding="utf-8")

    print("\n== 汇总 ==")
    for k, v in sorted(totals.items(), key=lambda kv: -kv[1]):
        print(f"  {v:4d}  {k}")
    print(f"  改写文件 {changed_files}/{len(files)}")
    if not apply:
        print("\n（dry-run：未写盘；加 --apply 生效）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
