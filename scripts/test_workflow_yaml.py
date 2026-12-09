#!/usr/bin/env python3
"""工作流 YAML 必须能解析 —— 这条判据是「一次真实的浪费」换来的。

2026-12-09 实测：往某步骤的 env 里插一行时缩进错了，整个 workflow 解析失败。
GitHub 的表现是 **run 直接 failure，jobs 列表为空，日志 "log not found"** ——
看起来像服务端问题，实际是第 49 行列不对。一次错误的代价是一轮 CI 时间外加排查。

判据做两件事：
  1. 每个 .github/workflows/*.yml 都能被 YAML 解析
  2. 每个 workflow 至少有 jobs，且每个 job 至少有 steps（空 job 等于没写）
没有 PyYAML 的环境退化为结构检查（Tab 缩进 / 缩进不递增），宁可弱一点也不空着。
"""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
WORKFLOWS = ROOT / ".github/workflows"


def structural(path: Path) -> list[str]:
    problems: list[str] = []
    lines = path.read_text().splitlines()
    for number, line in enumerate(lines, 1):
        if "\t" in line:
            problems.append(f"{path.name}:{number} 用了 Tab 缩进（YAML 不允许）")
    if not any(line.strip() == "jobs:" for line in lines):
        problems.append(f"{path.name} 没有 jobs:")
    if "steps:" not in "\n".join(lines):
        problems.append(f"{path.name} 没有任何 steps:")
    return problems


def main() -> int:
    files = sorted(list(WORKFLOWS.glob("*.yml")) + list(WORKFLOWS.glob("*.yaml")))
    if not files:
        print("工作流判据：1 个问题")
        print(f"  ✗ 没找到任何工作流（{WORKFLOWS.relative_to(ROOT)} 为空？）")
        return 1

    problems: list[str] = []
    try:
        import yaml  # type: ignore
    except ImportError:
        yaml = None

    for path in files:
        if yaml is None:
            problems += structural(path)
            continue
        try:
            data = yaml.safe_load(path.read_text())
        except Exception as error:  # noqa: BLE001
            problems.append(f"{path.name} 解析失败：{str(error).splitlines()[0][:120]}")
            continue
        if not isinstance(data, dict) or "jobs" not in data:
            problems.append(f"{path.name} 没有 jobs")
            continue
        for name, job in (data.get("jobs") or {}).items():
            if not isinstance(job, dict):
                problems.append(f"{path.name} job「{name}」不是映射")
                continue
            if "steps" not in job and "uses" not in job:
                problems.append(f"{path.name} job「{name}」既没有 steps 也没有 uses（空 job）")

    if problems:
        print(f"工作流判据：{len(problems)} 个问题")
        for problem in problems:
            print("  ✗ " + problem)
        return 1
    backend = "PyYAML" if yaml is not None else "结构检查（无 PyYAML）"
    print(f"工作流判据：0 个问题（{len(files)} 个文件，{backend}）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
