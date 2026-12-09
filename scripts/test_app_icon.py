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

    problems += check_edge_cover(ICONSET / (images[0].get("filename") if images else "icon-1024.png"))

    if problems:
        print(f"图标判据：{len(problems)} 个问题")
        for p in problems:
            print("  ✗ " + p)
        return 1
    print("图标判据：0 个问题（1024x1024 / 无 alpha / Contents.json 一致 / 边上橙色铺满）")
    return 0


# ---- 图标「铺满」口径（用户原话：不要让边上是白色空白）。
# 在四条边和四角上量像素，两条硬要求：
#   · 边上不能是浅色/白（那是"没铺满"的视觉来源）；
#   · 边上必须是画面自己的颜色（高饱和），不能是一圈中性灰板。
# 不绑定具体色相：母版换成桌面版那张（橙→粉的渐变）后，暖色窗口会把粉色也算成"没铺满"。
# 用 sips 转 BMP 再自己解 —— 判据不装第三方包（CI 的 python 里没有 Pillow）。
MIN_SATURATED_EDGE = 0.95   # 边上高饱和像素占比下限（= 边上是画面自己的颜色）
MAX_LIGHT_EDGE = 0.02       # 边上浅色（白/灰）像素占比上限（= 不许留白边）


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


def check_edge_cover(path: Path) -> list[str]:
    """四条边上不许有浅色/白色底，必须是这块橙色铺满。"""
    import colorsys

    if not path.exists():
        return [f"图标文件不存在：{path.name}"]
    try:
        width, height, pixels = read_bmp_pixels(path)
    except Exception as error:                      # 解不出来就明说，不要静默通过
        return [f"读像素失败（{error}）：边有没有铺满没法核"]

    def at(x: int, y: int) -> tuple[int, int, int]:
        return pixels[y * width + x]

    edge: list[tuple[int, int, int]] = []
    for x in range(width):
        edge.append(at(x, 0))
        edge.append(at(x, height - 1))
    for y in range(height):
        edge.append(at(0, y))
        edge.append(at(width - 1, y))

    saturated = light = 0
    for r, g, b in edge:
        _, saturation, value = colorsys.rgb_to_hsv(r / 255, g / 255, b / 255)
        if saturation >= 0.25:
            saturated += 1
        if saturation < 0.12 and value > 0.85:
            light += 1

    total = len(edge)
    problems = []
    if saturated / total < MIN_SATURATED_EDGE:
        problems.append(f"图标边上只有 {saturated / total:.1%} 是画面自己的颜色（要求 ≥ {MIN_SATURATED_EDGE:.0%}）："
                        "底没有铺满")
    if light / total > MAX_LIGHT_EDGE:
        problems.append(f"图标边上有 {light / total:.1%} 是浅色/白色（上限 {MAX_LIGHT_EDGE:.0%}）："
                        "还留着空白的边 —— 用户要的是橙色完整覆盖")
    return problems



if __name__ == "__main__":
    sys.exit(main())
