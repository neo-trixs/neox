#!/usr/bin/env python3
"""把源图做成 App 图标：保留符号形状，符号上三色（橙 / 绿 / 红），去掉原来那块橙色底，走玻璃质感。

为什么是一个脚本而不是一次性的修图：图标会被反复改（换色、换符号、换圆角）。
手改一次是没有记录的，下一次没人知道那 1024×1024 是怎么来的。
这里把「怎么来的」写成代码：形状从源图里量出来，颜色是参数表里的三色，背景是一块玻璃。

做法（三步，全部可复核）：
  1. **符号 = 与底色不同的那些像素**。底色取图片四边一圈的中位数颜色，
     所以「橙色底」是哪一种橙不影响结果 —— 认的是"和边框不一样"。
  2. **三色沿对角线铺**，并且乘上原图的明度（保留符号内部的层次，不是一块死色）。
  3. **底 = 玻璃**：深色竖向渐变 + 左上柔光，铺满整幅。不写 alpha 通道 ——
     iOS 会把带 alpha 的图标自己合成，圆角处可能发黑（这是装完之后第一眼的东西）。

用法：
    python3 scripts/make_app_icon.py --source ~/Downloads/neox.png
    python3 scripts/make_app_icon.py --source x.png --preview 256   # 顺带出一张预览
判据：scripts/test_app_icon.py（尺寸 1024、无 alpha、三色齐在）。
"""

from __future__ import annotations

import argparse
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parents[1]
ICONSET = ROOT / "neox/Assets.xcassets/AppIcon.appiconset"
SIZE = 1024

# 三色（左上 → 右下）。取值就是 iOS 系统色里的橙 / 绿 / 红。
# 三个**色标位置**而不是等分：符号缩到 78% 之后它占的对角线区间大约 0.11–0.89，
# 等分会让红色只落在最后一个像素上（实测红色占比 0.0%，等于只有两色）。
STOPS = ((0.10, (0xFF, 0x9F, 0x0A)), (0.44, (0x34, 0xC7, 0x59)), (0.72, (0xFF, 0x3B, 0x30)))
# 玻璃底：上深下略深，左上柔光。不透明（iPhone 图标必须不透明）。
GLASS_TOP = (0x12, 0x13, 0x18)
GLASS_BOTTOM = (0x05, 0x06, 0x09)
GLASS_GLOW = (0x3A, 0x44, 0x5A)


def border_color(image: Image.Image) -> tuple[int, int, int]:
    """底色 = 四条边框上像素的中位数。四角常有阴影，用中位数比取样点稳。"""
    width, height = image.size
    pixels = image.load()
    samples: list[tuple[int, int, int]] = []
    for x in range(0, width, 4):
        samples += [pixels[x, 0], pixels[x, height - 1]]
    for y in range(0, height, 4):
        samples += [pixels[0, y], pixels[width - 1, y]]
    channels = []
    for index in range(3):
        values = sorted(sample[index] for sample in samples)
        channels.append(values[len(values) // 2])
    return tuple(channels)  # type: ignore[return-value]


def mark_mask(image: Image.Image, plate: tuple[int, int, int], threshold: int = 60) -> Image.Image:
    """符号掩膜：和底色差得够远就算符号，边缘做一次模糊当抗锯齿。"""
    width, height = image.size
    pixels = image.load()
    mask = Image.new("L", (width, height), 0)
    target = mask.load()
    for y in range(height):
        for x in range(width):
            r, g, b = pixels[x, y][:3]
            distance = abs(r - plate[0]) + abs(g - plate[1]) + abs(b - plate[2])
            if distance > threshold:
                target[x, y] = 255 if distance > threshold * 2 else int(255 * (distance - threshold) / threshold)
    return mask.filter(ImageFilter.GaussianBlur(1.2))


def glass_background(size: int) -> Image.Image:
    """不透明玻璃：竖向渐变 + 左上柔光（中秋色的光晕，不是纯色块）。"""
    canvas = Image.new("RGB", (size, size), GLASS_TOP)
    draw = ImageDraw.Draw(canvas)
    for y in range(size):
        t = y / max(1, size - 1)
        color = tuple(int(GLASS_TOP[i] + (GLASS_BOTTOM[i] - GLASS_TOP[i]) * t) for i in range(3))
        draw.line([(0, y), (size, y)], fill=color)
    glow = Image.new("RGB", (size, size), (0, 0, 0))
    glow_draw = ImageDraw.Draw(glow)
    glow_draw.ellipse([-size * 0.35, -size * 0.45, size * 0.75, size * 0.55], fill=GLASS_GLOW)
    glow = glow.filter(ImageFilter.GaussianBlur(size * 0.22))
    canvas = Image.blend(canvas, glow, 0.55)
    return canvas


def gradient_at(t: float) -> list[float]:
    """按色标在三个颜色之间线性插值；两端夹住，不做外推。"""
    if t <= STOPS[0][0]:
        return list(STOPS[0][1])
    if t >= STOPS[-1][0]:
        return list(STOPS[-1][1])
    for (left_t, left_c), (right_t, right_c) in zip(STOPS, STOPS[1:]):
        if left_t <= t <= right_t:
            local = (t - left_t) / (right_t - left_t)
            return [left_c[i] + (right_c[i] - left_c[i]) * local for i in range(3)]
    return list(STOPS[-1][1])


def tricolor_symbol(image: Image.Image, mask: Image.Image) -> Image.Image:
    """符号上色：沿对角线铺三色，乘原图明度（保留内部层次）。"""
    width, height = image.size
    source = image.load()
    alpha = mask.load()
    out = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    target = out.load()
    for y in range(height):
        for x in range(width):
            a = alpha[x, y]
            if not a:
                continue
            t = (x + y) / (width + height - 2)          # 0 左上 → 1 右下
            base = gradient_at(t)
            r, g, b = source[x, y][:3]
            lum = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255
            shade = 0.62 + 0.62 * lum                  # 暗处压下去、亮处提起来
            target[x, y] = (*(max(0, min(255, int(c * shade))) for c in base), a)
    return out


def build(source_path: Path) -> Image.Image:
    source = Image.open(source_path).convert("RGB")
    if source.size != (SIZE, SIZE):
        source = source.resize((SIZE, SIZE), Image.LANCZOS)
    plate = border_color(source)
    mask = mark_mask(source, plate)
    symbol = tricolor_symbol(source, mask)
    canvas = glass_background(SIZE).convert("RGBA")
    # 符号缩到 78% 居中：图标四周要留出被系统圆角切掉的余量
    scale = 0.78
    inner = int(SIZE * scale)
    symbol = symbol.resize((inner, inner), Image.LANCZOS)
    offset = (SIZE - inner) // 2
    canvas.alpha_composite(symbol, (offset, offset))
    print(f"底色 #{plate[0]:02X}{plate[1]:02X}{plate[2]:02X} · "
          f"符号像素 {sum(1 for value in mask.getdata() if value) / (SIZE * SIZE):.1%}")
    return canvas.convert("RGB")  # 出口就是无 alpha 的 RGB：iOS 不接受透明图标


def main() -> int:
    parser = argparse.ArgumentParser(description="生成 neox 的 App 图标（三色符号 + 玻璃底）")
    parser.add_argument("--source", default=str(Path.home() / "Downloads/neox.png"))
    parser.add_argument("--out", default=str(ICONSET / "icon-1024.png"))
    parser.add_argument("--preview", type=int, default=0, help="顺带输出该边长的预览图")
    args = parser.parse_args()

    icon = build(Path(args.source))
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    icon.save(out, "PNG")
    print(f"写入 {out}：{icon.size[0]}×{icon.size[1]} · {icon.mode}")

    if args.preview:
        preview = icon.resize((args.preview, args.preview), Image.LANCZOS)
        preview_path = out.with_name(f"preview-{args.preview}.png")
        preview.save(preview_path, "PNG")
        print(f"预览 {preview_path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
