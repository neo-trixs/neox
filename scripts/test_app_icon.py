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

    if problems:
        print(f"图标判据：{len(problems)} 个问题")
        for p in problems:
            print("  ✗ " + p)
        return 1
    print("图标判据：0 个问题（1024x1024 / 无 alpha / Contents.json 一致）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
