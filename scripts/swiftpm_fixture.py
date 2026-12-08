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
    # 按「库真身」或「模块真身」找；CI 上通常落在 .build/<triple>/debug 且没有 .build/debug 软链
    for pattern in (f"**/lib{PRODUCT}.a", f"**/{PRODUCT}.swiftmodule"):
        for candidate in sorted((PACKAGE / ".build").glob(pattern)):
            return candidate.parent
    return default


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


def sources() -> list[str]:
    """把 NeoxCore 的源码直接编进夹具（最稳的一种：不依赖产物目录布局，也不依赖链接器）。

    为什么最终选这个而不是 `-lNeoxCore`：
    CI 上产物落在 .build/<triple>/debug，`swift build --product` 未必产出 libNeoxCore.a，
    链接一步就变成「找不到库」——红的理由和判据要验的东西毫无关系。
    直接编源码没有这些前提：编译器看到的就是仓库里的那份代码。
    """
    source_dir = PACKAGE / "Sources" / PRODUCT
    if not source_dir.exists():
        raise RuntimeError(f"找不到 {source_dir}")
    return sorted(str(p) for p in source_dir.rglob("*.swift"))


def build_flags() -> list[str]:
    """给 swiftc 的连接参数：能找到 NeoxCore 的 .swiftmodule 与静态库。

    注意：这里**不**触发构建。多判据并行时各自 `swift build` 会抢包锁，
    在 CI 上直接把判据拖到超时（红的原因变成了"抢锁"，不是代码）。
    构建由 run_gates.py 在并行之前串行做一次。
    """
    directory = build_dir()
    if not is_built():
        # 并行判据各自构建会抢 SwiftPM 包锁 —— 用文件锁串起来，让第一个建、其余等
        import fcntl

        lock_path = PACKAGE / ".build" / ".fixture.lock"
        lock_path.parent.mkdir(parents=True, exist_ok=True)
        with open(lock_path, "w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            if not is_built():
                try:
                    ensure_built(force=True)
                except RuntimeError as error:
                    raise RuntimeError(str(error)) from error
            fcntl.flock(lock, fcntl.LOCK_UN)
        directory = build_dir()
    return ["-I", str(directory), "-L", str(directory), f"-l{PRODUCT}"]


if __name__ == "__main__":
    print(ensure_built())
