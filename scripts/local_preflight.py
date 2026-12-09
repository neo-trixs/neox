#!/usr/bin/env python3
"""提交前的本地预检：一条命令答"这次推上去会不会因为机械原因红"。

为什么需要（自省）：
本机没有 iOS SDK，App 目标编不了，于是"能不能编过"只能由 CI 回答 —— 一轮十分钟。
这两轮 CI 一共红了四次，**没有一次是逻辑错**，全是机械原因：
工作流缩进、同名文件、探针残留、少一行 import、符号重名。
这些错本地都能查出来，只是没人把它们串成一条命令。

预检顺序按"最便宜且最常犯"排：
  1. 工作流能不能解析（错了整条 CI 直接死，连 job 都没有）
  2. 符号/文件名唯一 + 探针残留
  3. 用到 NeoxCore 符号必须 import
  4. 判据路径存在性（判据自己指着不存在的文件 = 假判据）
  5. 受影响判据全跑（--changed-only）

另外一条是这轮新增的（真踩过）：**改过的 Swift 文件先过 `swiftc -parse`**。
本机没有 iOS SDK，但语法解析不需要 SDK —— `\(query）` 这种全角括号写进字符串插值，
只有真编译才报 `unterminated string literal`，一轮 CI 就为了三个字符白跑十分钟。

用法：
    scripts/local_preflight.py            # 全量预检
    scripts/local_preflight.py --fast     # 跳过第 5 步（只做静态结构检查，秒级）
"""

from __future__ import annotations

import argparse
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPTS = ROOT / "scripts"

STEPS = [
    ("工作流 YAML", ["test_workflow_yaml.py"], True),
    ("符号/文件名重名", ["test_symbol_collisions.py"], True),
    ("模块 import", ["test_module_imports.py"], True),
    ("判据路径", ["test_gate_paths.py"], True),
    ("判据清单", ["test_gate_manifest.py"], True),
]


def changed_swift_files() -> list[str]:
    """和 origin/main 比改过的 .swift（拿不到 origin 就看工作区状态）。"""
    for args in (["git", "diff", "--name-only", "origin/main", "--", "*.swift"],
                 ["git", "status", "--porcelain", "--", "*.swift"]):
        out = subprocess.run(args, capture_output=True, text=True, cwd=str(ROOT))
        if out.returncode == 0:
            files = [line.split()[-1] for line in out.stdout.splitlines() if line.strip()]
            if files:
                return [f for f in files if (ROOT / f).exists()]
    return []


def swift_parse(files: list[str]) -> tuple[bool, str]:
    """swiftc -parse 只建语法树，不连 iOS SDK —— 语法错（未闭合字符串/括号）本地就能抓。"""
    if not files:
        return True, "没有改过的 Swift 文件"
    started = time.time()
    out = subprocess.run(["swiftc", "-parse", *files], capture_output=True, text=True, cwd=str(ROOT))
    elapsed = time.time() - started
    if out.returncode != 0:
        first = next((line for line in out.stderr.splitlines() if "error:" in line), out.stderr.splitlines()[0])
        return False, f"{len(files)} 个文件里有语法错 → {first.strip()[:120]} · {elapsed:.1f}s"
    return True, f"{len(files)} 个文件语法通过 · {elapsed:.1f}s"


def run(script: str, args: list[str] | None = None) -> tuple[bool, str]:
    path = SCRIPTS / script
    if not path.exists():
        return False, f"缺脚本 {script}"
    started = time.time()
    out = subprocess.run([sys.executable, str(path), *(args or [])],
                         capture_output=True, text=True, cwd=str(ROOT))
    elapsed = time.time() - started
    text = (out.stdout or out.stderr).strip()
    tail = text.splitlines()[-1] if text else "（无输出）"
    return out.returncode == 0, f"{tail} · {elapsed:.1f}s"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="提交前本地预检")
    parser.add_argument("--fast", action="store_true", help="跳过判据全跑")
    parser.add_argument("--jobs", type=int, default=4)
    args = parser.parse_args(argv)

    failures: list[str] = []
    print("== 结构检查 ==")
    for label, scripts, required in STEPS:
        for script in scripts:
            ok, note = run(script)
            print(f"  {'✅' if ok else '❌'} {label}: {note}")
            if not ok and required:
                failures.append(label)

    ok, note = swift_parse(changed_swift_files())
    print(f"  {'✅' if ok else '❌'} Swift 语法: {note}")
    if not ok:
        failures.append("Swift 语法")

    if not args.fast:
        print("== 受影响判据 ==")
        ok, note = run("run_gates.py", ["--changed-only", "--jobs", str(args.jobs)])
        print(f"  {'✅' if ok else '❌'} 判据: {note}")
        if not ok:
            failures.append("判据")

    print()
    if failures:
        print(f"预检不通过：{'、'.join(failures)}")
        print("先把上面这几项修掉再推 —— 这些错在 CI 上表现都像'随机失败'，排查成本远高于修。")
        return 1
    print("预检通过：可以推。CI 仍会跑全量（本地只跑受影响判据）。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
