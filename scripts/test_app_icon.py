#!/usr/bin/env python3
"""App 图标判据：尺寸、无 alpha、Contents.json 指向的正是这个文件。

为什么要单列一条：带 alpha 的图标在 iOS 上会被自行合成，圆角处可能变黑；
而这是「装完之后第一眼看到的东西」，肉眼不容易判断是图错了还是系统渲染的。
"""

import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ICONSET = ROOT / "neox/Assets.xcassets/AppIcon.appiconset"


def main() -> int:
    problems = []
    contents = json.loads((ICONSET / "Contents.json").read_text())
    images = contents.get("images", [])
    if not images:
        problems.append("Contents.json 里没有图标条目")
    for entry in images:
        name = entry.get("filename")
        if not name:
            problems.append("图标条目缺 filename")
            continue
        path = ICONSET / name
        if not path.exists():
            problems.append(f"缺文件 {name}")
            continue
        info = subprocess.run(["sips", "-g", "pixelWidth", "-g", "pixelHeight", "-g", "hasAlpha", str(path)],
                              capture_output=True, text=True).stdout
        if "1024" not in info:
            problems.append(f"{name} 不是 1024 宽（iOS 单一尺寸要求）")
        if "hasAlpha: yes" in info:
            problems.append(f"{name} 带 alpha 通道（iOS 会自行合成，圆角处可能发黑）")

    problems += check_tricolor(ICONSET / (images[0].get("filename") if images else "icon-1024.png"))

    if problems:
        print(f"图标判据：{len(problems)} 个问题")
        for p in problems:
            print("  ✗ " + p)
        return 1
    print("图标判据：0 个问题（1024x1024 / 无 alpha / Contents.json 一致 / 三色齐在）")
    return 0


# ---- 三色（橙 / 绿 / 红）"产品口径"：符号必须是这三色，且底色不能再是一块浅色板。
# 用 sips 转 BMP 再自己解 —— 判据不装第三方包（CI 的 python 里没有 Pillow）。
HUE_ANCHORS = (("橙", 36), ("绿", 137), ("红", 5))
MIN_SHARE = 0.03          # 每一色至少占全图 3%
MAX_BACKGROUND_LUM = 0.35  # 玻璃底：平均明度必须偏暗（以前的浅色/橙色板会过 0.6）


def read_bmp_pixels(path: Path) -> tuple[int, int, list[tuple[int, int, int]]]:
    import struct
    import subprocess
    import tempfile

    with tempfile.TemporaryDirectory() as tmp:
        bmp = Path(tmp) / "icon.bmp"
        result = subprocess.run(["sips", "-s", "format", "bmp", str(path), "--out", str(bmp)],
                                capture_output=True, text=True)
        if result.returncode != 0 or not bmp.exists():
            raise RuntimeError("sips 转 BMP 失败：" + result.stderr.strip())
        data = bmp.read_bytes()

    offset = struct.unpack_from("<I", data, 10)[0]
    width, height = struct.unpack_from("<ii", data, 18)
    depth = struct.unpack_from("<H", data, 28)[0]
    if depth not in (24, 32):
        raise RuntimeError(f"不支持的 BMP 位深 {depth}")
    stride = ((width * depth + 31) // 32) * 4
    step = depth // 8
    pixels = []
    for row in range(abs(height)):
        base = offset + row * stride
        for column in range(width):
            b, g, r = data[base + column * step: base + column * step + 3]
            pixels.append((r, g, b))
    return width, abs(height), pixels


def check_tricolor(path: Path) -> list[str]:
    import colorsys

    if not path.exists():
        return [f"图标文件不存在：{path.name}"]
    try:
        width, height, pixels = read_bmp_pixels(path)
    except Exception as error:                      # 解不出来就明说，不要静默通过
        return [f"读像素失败（{error}）：三色没法核"]

    total = len(pixels)
    shares = {name: 0 for name, _ in HUE_ANCHORS}
    luminance = 0.0
    for r, g, b in pixels:
        luminance += (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
        hue, saturation, value = colorsys.rgb_to_hsv(r / 255, g / 255, b / 255)
        if saturation < 0.35 or value < 0.15:      # 玻璃底和过渡灰不算某一种颜色
            continue
        degree = hue * 360
        for name, anchor in HUE_ANCHORS:
            delta = min(abs(degree - anchor), 360 - abs(degree - anchor))
            if delta <= 25:
                shares[name] += 1
                break

    problems = []
    for name, _ in HUE_ANCHORS:
        share = shares[name] / total
        if share < MIN_SHARE:
            problems.append(f"图标里{name}色只占 {share:.1%}（要求 ≥ {MIN_SHARE:.0%}）：三色得看得见")
    mean = luminance / total
    if mean > MAX_BACKGROUND_LUM:
        problems.append(f"图标平均明度 {mean:.2f} 太亮（> {MAX_BACKGROUND_LUM}）："
                        "底色应该是一块玻璃，不是浅色/橙色板")
    _ = (width, height)
    return problems


if __name__ == "__main__":
    sys.exit(main())
