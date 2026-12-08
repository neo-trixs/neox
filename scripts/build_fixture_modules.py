#!/usr/bin/env python3
"""判据夹具的依赖模块：串行构建一次，供并行判据共用。

为什么单独一步：判据是并行跑的，若每个都 `swift build` 会抢 SwiftPM 包锁，
CI 上表现为「判据超时」——红的理由和代码无关，最容易被误判成产品坏了。
"""

from __future__ import annotations

import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import swiftpm_fixture


def main() -> int:
    started = time.time()
    try:
        directory = swiftpm_fixture.ensure_built()
    except RuntimeError as error:
        print(f"夹具模块构建失败：{error}")
        return 1
    print(f"夹具模块就绪：{directory}（{time.time() - started:.1f}s）")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
