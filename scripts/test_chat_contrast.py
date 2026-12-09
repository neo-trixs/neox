#!/usr/bin/env python3
"""判据：聊天界面每一对「文字色 / 底色」的对比度必须 ≥ 4.5（WCAG AA）。

为什么单列一条：用户的原话是「黑白无法参看具体的对话信息」—— 这不是审美问题，
是**文字和底色撞在一起**，内容读不出来。而这类问题在任何编译、任何单测、
任何截图比对里都不会红：包能打、页面能开、颜色也确实"画上了"。

所以这里直接从令牌表（neox/DYTelegramTheme.swift）里把十六进制值读出来算比值。
读令牌而不是读视图：视图里的颜色都来自这张表，改表就是改全站。

判据管两件事：
  1. 比值：气泡文字/气泡底、标题/页底、次要文字/页底、标题/行底，日/夜两套都算；
  2. 意图：我的气泡日间必须是 WeChat 绿（0x95EC69）—— 产品口径变了就显式改这里。

Run: python3 scripts/test_chat_contrast.py
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
THEME = ROOT / "neox/DYTelegramTheme.swift"

MIN_RATIO = 4.5
# (前景, 背景, 为什么这一对必须能读)
PAIRS = [
    ("bubbleTextIn", "bubbleIn", "对方气泡里的正文"),
    ("bubbleTextOut", "bubbleOut", "自己气泡里的正文"),
    ("title", "listBackground", "页标题/行标题在页底上"),
    ("title", "listRow", "行标题在行底上"),
    ("subtitle", "listBackground", "副标题/预览在页底上"),
    ("subtitle", "listRow", "副标题/预览在行底上"),
    ("accent", "listBackground", "强调色文字/图标在页底上"),
]


def parse_tones(source: str) -> dict[str, tuple[int | None, int | None]]:
    """把 `case .bubbleOut: return night ? Color(hex: 0x1F7A44) : Color(hex: 0x95EC69)`
    解析成 {'bubbleOut': (夜, 日)}。`.white` 这类语义色按 sRGB 白算。"""
    tones: dict[str, tuple[int | None, int | None]] = {}
    for line in source.splitlines():
        match = re.match(r"\s*case \.(\w+):\s*return\s*(.*)", line)
        if not match:
            continue
        name, expr = match.group(1), match.group(2)
        if "?" not in expr:
            continue
        # `night ? A : B` —— 不能用 ':' 切，因为 A/B 里本身写着 `Color(hex: 0x…)`。
        # 直接按出现顺序取颜色：第一个是夜间，第二个是日间。
        values = re.findall(r"0x[0-9A-Fa-f]{6}|\.white|\.black", expr)
        if len(values) < 2:
            continue
        tones[name] = (hex_of(values[0]), hex_of(values[1]))
    return tones


def hex_of(token: str) -> int | None:
    if token == ".white":
        return 0xFFFFFF
    if token == ".black":
        return 0x000000
    if token.startswith("0x"):
        return int(token, 16)
    return None


def luminance(value: int) -> float:
    def channel(raw: int) -> float:
        c = raw / 255
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4

    return (0.2126 * channel((value >> 16) & 0xFF)
            + 0.7152 * channel((value >> 8) & 0xFF)
            + 0.0722 * channel(value & 0xFF))


def contrast(a: int, b: int) -> float:
    la, lb = luminance(a), luminance(b)
    hi, lo = max(la, lb), min(la, lb)
    return (hi + 0.05) / (lo + 0.05)


def main() -> int:
    source = THEME.read_text(encoding="utf-8")
    tones = parse_tones(source)
    problems: list[str] = []

    for name, _, _ in PAIRS:
        if name not in tones:
            problems.append(f"令牌表里没有 .{name}（判据认不出这组颜色，等于没在验）")

    for mode_index, mode in ((0, "夜间"), (1, "日间")):
        for fg, bg, why in PAIRS:
            if fg not in tones or bg not in tones:
                continue
            fg_value, bg_value = tones[fg][mode_index], tones[bg][mode_index]
            if fg_value is None or bg_value is None:
                problems.append(f"{mode} .{fg} / .{bg} 不是十六进制（{why}）：判据算不出来")
                continue
            ratio = contrast(fg_value, bg_value)
            if ratio < MIN_RATIO:
                problems.append(
                    f"{mode} {why}：#{fg_value:06X} on #{bg_value:06X} 对比度 {ratio:.2f} < {MIN_RATIO}"
                )

    # 产品口径：日间「我的气泡」= WeChat 绿。改产品口径就显式改这一行，不要偷偷换色。
    out_day = tones.get("bubbleOut", (None, None))[1]
    if out_day != 0x95EC69:
        problems.append(f"日间气泡不是 WeChat 绿 0x95EC69（现在是 {out_day and hex(out_day)}）："
                        "「参考 WeChat 的对话 UI」是这一条的产品口径")

    if problems:
        print(f"聊天对比度判据：{len(problems)} 个问题")
        for problem in problems:
            print("  ✗ " + problem)
        return 1

    print(f"聊天对比度判据：{len(PAIRS)} 组 × 2 套配色全部 ≥ {MIN_RATIO}，"
          f"日间气泡 = WeChat 绿")
    return 0


if __name__ == "__main__":
    sys.exit(main())
