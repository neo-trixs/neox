#!/usr/bin/env python3
"""判据的 SwiftPM 夹具：用真实构建产物编译，而不是拼源文件。

为什么要有这个：
`test_cache_order` / `test_stream_plan` / `test_follow_live_logic` 都是「把一小段产品源码
抄进夹具再编译」。源码一旦长出跨文件依赖（DYAweme → DYNetPolicy → DYStreamLoader，或者
直接 `import NeoxCore`），夹具就再也拼不出来 —— 于是判据变红，红的却不是代码。

治法：先 `swift build` 出 NeoxCore 模块，夹具改成 `-I <build> -L <build> -lNeoxCore` 吃真模块。
这样源码怎么搬家、怎么加依赖都不用改判据。

用法：
    from swiftpm_fixture import build_flags, ensure_built
    flags = build_flags()            # ["-I", "...", "-L", "...", "-lNeoxCore"]
    subprocess.run(["swiftc", *flags, str(fixture), "-o", str(binary)])
"""

from __future__ import annotations

import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = ROOT / "Packages" / "NeoxCore"
PRODUCT = "NeoxCore"


def build_dir() -> Path:
    """swiftpm 的产物目录。

    不能只认 `.build/debug`：不同 SwiftPM/机器上产物可能落在
    `.build/arm64-apple-macosx/debug/`，`.build/debug` 只是有时存在的软链。
    所以先找静态库真身，找到谁就是谁。
    """
    default = PACKAGE / ".build" / "debug"
    if (default / f"lib{PRODUCT}.a").exists():
        return default
    for candidate in sorted((PACKAGE / ".build").glob("**/lib" + PRODUCT + ".a")):
        return candidate.parent
    return default  # 还没构建：交给 ensure_built 去建


def is_built() -> bool:
    directory = build_dir()
    return (directory / f"lib{PRODUCT}.a").exists() or (directory / f"{PRODUCT}.swiftmodule").exists()


def ensure_built(force: bool = False) -> Path:
    """构建 NeoxCore 并返回产物目录。已有产物就跳过（CI 里第一次会慢几秒）。"""
    directory = build_dir()
    if is_built() and not force:
        return directory
    completed = subprocess.run(["swift", "build", "--product", PRODUCT],
                               cwd=PACKAGE, capture_output=True, text=True)
    if completed.returncode != 0:
        raise RuntimeError("NeoxCore 构建失败：\n" + (completed.stdout + completed.stderr)[-1500:])
    return directory


def build_flags() -> list[str]:
    """给 swiftc 的连接参数：能找到 NeoxCore 的 .swiftmodule 与静态库。

    注意：这里**不**触发构建。多判据并行时各自 `swift build` 会抢包锁，
    在 CI 上直接把判据拖到超时（红的原因变成了"抢锁"，不是代码）。
    构建由 run_gates.py 在并行之前串行做一次。
    """
    directory = build_dir()
    if not is_built():
        # 报错要能直接看出「看到的是什么」，否则在 CI 上只能靠猜
        build_root = PACKAGE / ".build"
        seen = sorted(str(p.relative_to(PACKAGE)) for p in build_root.glob("*")) if build_root.exists() else []
        raise RuntimeError(
            "NeoxCore 还没构建，夹具无法链接。先跑：\n"
            "    python3 scripts/build_fixture_modules.py\n"
            f"（找的位置：{directory}；.build 下只有：{seen[:8]}）"
        )
    return ["-I", str(directory), "-L", str(directory), f"-l{PRODUCT}"]


if __name__ == "__main__":
    print(ensure_built())
