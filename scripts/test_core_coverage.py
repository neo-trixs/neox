#!/usr/bin/env python3
"""NeoxCore 行覆盖率闸：核心包的行覆盖率必须 ≥ 阈值（默认 50%）。

为什么要它
----------
「覆盖率能上」是这个项目唯一可量化的质量指标，但在这之前它**量不出来**：
  - 单测走模拟器（5 分钟一轮），量覆盖率要再乘一遍；
  - 用例是 XCTest，本机只有 Command Line Tools 时连 `swift test` 都编不过。
现在用例是 Swift Testing，包是纯逻辑 SPM 包 —— 同一件事本机 <2 秒。

判据（两态都验过）
------------------
  - 阈值下不达标 ⇒ 退出码 1，并逐文件打印最差的那几个；
  - 达标 ⇒ 退出码 0，打印 TOTAL 与逐文件读数。

用法
----
    python3 scripts/test_core_coverage.py                # 默认 50%
    python3 scripts/test_core_coverage.py --threshold 60 # 临时抬高
    python3 scripts/test_core_coverage.py --verbose      # 逐文件全表

口径
----
只统计 `Packages/NeoxCore/Sources/NeoxCore` 下的**行覆盖**（Lines / Missed Lines），
不统计测试代码、也不统计 SwiftPM 生成的 test_entry_point —— 那些不是产品代码。
行覆盖是保守口径：一条分支没走到的 `#expect` 会被算作覆盖，但空函数体不会。
"""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PACKAGE = ROOT / "Packages" / "NeoxCore"
SOURCES = "Sources/NeoxCore"
ANSI = re.compile(r"\x1b\[[0-9;]*m")

# CLT 下 Swift Testing 的宏插件偶发解析失败（"plugin for module 'TestingMacros' not found"）。
# 它不是代码问题，重试即可；但连试 3 次都失败就必须红 —— 不许把「编不过」当成「覆盖率达标」。
MACRO_FLAKE = "could not be found for macro"
RETRIES = 5


def run(cmd: list[str], cwd: Path | None = None) -> subprocess.CompletedProcess:
    return subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)


def run_tests_with_coverage() -> tuple[bool, str]:
    last = ""
    for attempt in range(1, RETRIES + 1):
        completed = run(
            ["swift", "test", "--enable-code-coverage", "--package-path", str(PACKAGE)]
        )
        output = ANSI.sub("", completed.stdout + completed.stderr)
        if completed.returncode == 0:
            return True, output
        last = output
        if MACRO_FLAKE not in output:
            break
        print(f"  · 第 {attempt} 次遇到 TestingMacros 宏插件解析失败，重试", file=sys.stderr)
        time.sleep(1.5)
    return False, last


def codecov_paths() -> tuple[Path, Path]:
    """`swift test --show-codecov-path` 给出 json 路径；同目录下就是 profdata。"""
    completed = run(["swift", "test", "--show-codecov-path", "--package-path", str(PACKAGE)])
    json_path = Path(ANSI.sub("", completed.stdout).strip())
    profdata = json_path.parent / "default.profdata"
    return json_path, profdata


def test_binary() -> Path:
    found = sorted(PACKAGE.glob(".build/**/NeoxCoreTests.xctest/Contents/MacOS/NeoxCoreTests"))
    if not found:
        raise SystemExit("找不到 NeoxCoreTests 可执行文件 —— 先跑一次 swift test")
    return found[0]


def coverage_rows() -> list[dict]:
    _, profdata = codecov_paths()
    binary = test_binary()
    completed = run(
        ["xcrun", "llvm-cov", "export", str(binary), f"-instr-profile={profdata}", SOURCES,
         "-summary-only", "-format=text"],
        cwd=PACKAGE,
    )
    text = ANSI.sub("", completed.stdout)
    if completed.returncode != 0:
        raise SystemExit(f"llvm-cov 失败：\n{text}\n{completed.stderr}")
    data = json.loads(text)
    rows = []
    for entry in data["data"][0]["files"]:
        summary = entry["summary"]["lines"]
        name = entry["filename"]
        if "Sources/NeoxCore/" not in name:
            continue
        rows.append(
            {
                "file": name.split("Sources/NeoxCore/")[-1],
                "covered": summary["covered"],
                "count": summary["count"],
                "percent": summary["percent"],
            }
        )
    return sorted(rows, key=lambda r: (r["percent"], r["file"]))


def main() -> int:
    parser = argparse.ArgumentParser(description="NeoxCore 行覆盖率闸")
    parser.add_argument("--threshold", type=float, default=50.0, help="行覆盖率下限（百分比，默认 50）")
    parser.add_argument("--verbose", action="store_true", help="逐文件打印（默认只打印最差的 5 个）")
    parser.add_argument("--json", action="store_true", help="只输出机器可读结果")
    args = parser.parse_args()

    ok, output = run_tests_with_coverage()
    if not ok:
        print(output[-4000:], file=sys.stderr)
        print("✗ 单测没跑通 —— 覆盖率无从谈起（不许把编译失败当成达标）", file=sys.stderr)
        return 1

    rows = coverage_rows()
    covered = sum(r["covered"] for r in rows)
    total = sum(r["count"] for r in rows)
    percent = 100.0 * covered / total if total else 0.0

    if args.json:
        print(json.dumps({"percent": round(percent, 2), "covered": covered, "total": total,
                          "threshold": args.threshold, "files": rows}, ensure_ascii=False))
        return 0 if percent >= args.threshold else 1

    test_line = next((l for l in ANSI.sub("", output).splitlines() if "Test run with" in l), "")
    print(test_line.strip() and f"单测：{test_line.strip()}")

    shown = rows if args.verbose else rows[:5]
    print(f"\n{'文件':<34}{'行覆盖':>10}{'已覆盖':>8}{'总行':>8}")
    for r in shown:
        print(f"{r['file']:<34}{r['percent']:>9.2f}%{r['covered']:>8}{r['count']:>8}")
    if not args.verbose and len(rows) > len(shown):
        print(f"  … 另有 {len(rows) - len(shown)} 个文件（--verbose 看全表）")

    verdict = "✓" if percent >= args.threshold else "✗"
    print(f"\n{verdict} NeoxCore 行覆盖 {percent:.2f}%（{covered}/{total}）阈值 {args.threshold:.0f}%")
    if percent < args.threshold:
        need = int(args.threshold / 100.0 * total - covered) + 1
        print(f"  还差 {need} 行。最该补的是上面这几个文件里 0% 的那几个 —— 纯解析/状态机优先。")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
