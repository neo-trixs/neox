#!/usr/bin/env python3
"""模拟器截图 ↔ 基线 的像素回归比对。

为什么需要：CI 的 gate-shots 只「出图」时，UI 改坏了也能绿 —— 绿的含义只是
「跑完了」。加上基线比对之后，视觉改动和单测一样可证伪。

判据（两道，任一超标即红）：
  ① 变化像素占比  > --max-diff-ratio（默认 0.2%）
       —— 抓「某块区域整体变了」（颜色/间距/缺元素）
  ② 单通道差 ≥ --pixel-threshold（默认 24）才算「变化像素」
       —— 忽略抗锯齿/压缩噪声，不忽略真正的色差

输出：
  <out>/diff-<name>.png   变化像素标红 + 原图淡化
  <out>/report.txt        每张图的量化结果
  stdout 摘要，exit 1 表示回归

用法：
  python3 app/ios/mobile/scripts/shots_compare.py --shots shots --baselines baselines --out shots-diff
  python3 app/ios/mobile/scripts/shots_compare.py --update     # 用 shots 覆盖 baselines（人工确认后用）
"""
from __future__ import annotations

import argparse
import shutil
import sys
from pathlib import Path

try:
    from PIL import Image, ImageChops
except ImportError:  # pragma: no cover - CI 里由 workflow 装
    print("需要 Pillow：pip install pillow", file=sys.stderr)
    raise SystemExit(2)

DEFAULT_THRESHOLD = 24
DEFAULT_MAX_RATIO = 0.002


def compare(shot: Path, baseline: Path, out: Path, threshold: int) -> tuple[float, int, int]:
    """返回 (变化像素占比, 变化像素数, 总像素数)。"""
    a = Image.open(shot).convert("RGB")
    b = Image.open(baseline).convert("RGB")
    if a.size != b.size:
        # 尺寸不同 = 设备/方向变了，直接算全red
        return 1.0, a.size[0] * a.size[1], a.size[0] * a.size[1]

    diff = ImageChops.difference(a, b)
    # 逐像素取通道最大差
    r, g, bch = diff.split()
    maxdiff = ImageChops.lighter(ImageChops.lighter(r, g), bch)
    mask = maxdiff.point(lambda v: 255 if v >= threshold else 0)
    changed = mask.histogram()[255]
    total = a.size[0] * a.size[1]

    # 可视化：原图淡化 + 变化像素标红
    faded = Image.blend(a, Image.new("RGB", a.size, (255, 255, 255)), 0.55)
    red = Image.new("RGB", a.size, (220, 30, 30))
    faded.paste(red, mask=mask)
    out.parent.mkdir(parents=True, exist_ok=True)
    faded.save(out)
    return changed / total, changed, total


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--shots", default="shots")
    ap.add_argument("--baselines", default="baselines")
    ap.add_argument("--out", default="shots-diff")
    ap.add_argument("--pixel-threshold", type=int, default=DEFAULT_THRESHOLD)
    ap.add_argument("--max-diff-ratio", type=float, default=DEFAULT_MAX_RATIO)
    ap.add_argument("--update", action="store_true", help="用 shots 覆盖 baselines")
    args = ap.parse_args()

    shots_dir = Path(args.shots)
    base_dir = Path(args.baselines)
    out_dir = Path(args.out)

    shots = sorted(shots_dir.glob("*.png"))
    if not shots:
        print(f"没有截图：{shots_dir}", file=sys.stderr)
        return 2

    if args.update:
        base_dir.mkdir(parents=True, exist_ok=True)
        for shot in shots:
            shutil.copy2(shot, base_dir / shot.name)
            print(f"baseline updated: {shot.name}")
        return 0

    report: list[str] = []
    failed = False
    missing = []
    for shot in shots:
        baseline = base_dir / shot.name
        if not baseline.exists():
            missing.append(shot.name)
            report.append(f"MISSING  {shot.name}（无基线）")
            failed = True
            continue
        ratio, changed, total = compare(
            shot, baseline, out_dir / f"diff-{shot.name}", args.pixel_threshold
        )
        verdict = "OK  " if ratio <= args.max_diff_ratio else "FAIL"
        if ratio > args.max_diff_ratio:
            failed = True
        report.append(
            f"{verdict} {shot.name}: {changed}/{total} px = {ratio * 100:.3f}% "
            f"(阈值 {args.max_diff_ratio * 100:.3f}%, 像素差≥{args.pixel_threshold})"
        )

    # 基线里有、截图里没有的（少截一张也是回归）
    shot_names = {s.name for s in shots}
    for baseline in sorted(base_dir.glob("*.png")):
        if baseline.name not in shot_names:
            report.append(f"MISSING  {baseline.name}（截图缺失，基线存在）")
            failed = True

    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "report.txt").write_text("\n".join(report) + "\n", encoding="utf-8")
    print("\n".join(report))
    if missing:
        print(f"\n提示：缺基线时可用 --update 建立（人工确认后提交 baselines/）")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main())
