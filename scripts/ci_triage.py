#!/usr/bin/env python3
"""CI 失败自动分诊：把「去哪里看日志、那一行到底说什么」变成一条命令。

为什么要做这个（自省）：
这一轮里我为了看一次失败，反复手敲 `gh run view ... --log-failed`，
其中两次拿到空文件、一次是 "log not found"（其实是 workflow 解析失败，jobs 为空）。
成本不在"修"，在**判断这次红的性质**。判断慢，修复就一定慢。

分诊做三件事：
  1. 拉取最近一次失败的 run（或指定的 run），把失败 job 的日志取下来
  2. 按已知失败类型归类：工作流解析失败 / 同名文件 / 符号重名 / 缺 import /
     编译错误 / 测试失败 / 打包检查 / 网络与超时
  3. 给出「下一步该改哪里」，并指出本地能提前发现它的判据是哪一个

用法：
    ci_triage.py                  # 最近一次失败的 run
    ci_triage.py --run 12345      # 指定 run
    ci_triage.py --watch          # 等最新 run 结束并直接分诊
    ci_triage.py --json
"""

from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
import time
from pathlib import Path

REPO_DEFAULT = "neo-trixs/neox"

# 失败类型 → (识别正则, 说明, 本地判据)
PATTERNS: list[tuple[str, str, str, str]] = [
    (r'filename "([^"]+)" used twice',
     "同名文件让整条构建失败（xcodebuild 的 used twice）",
     "scripts/test_symbol_collisions.py"),
    (r"invalid redeclaration of '([^']+)'",
     "顶层符号重名",
     "scripts/test_symbol_collisions.py"),
    (r"no such module '([^']+)'",
     "用了某模块的符号却没 import",
     "scripts/test_module_imports.py"),
    (r"while parsing a block collection|could not parse as YAML|does not have a mapping type",
     "工作流 YAML 解析失败（run 会直接红且 jobs 为空、日志 log not found）",
     "scripts/test_workflow_yaml.py"),
    (r"cannot find '([^']+)' in scope",
     "符号不存在（改名/删了但调用点还在）",
     "swiftc -parse + scripts/test_symbol_collisions.py"),
    (r"missing return in instance method",
     "少写 return（只有真编译才报，swiftc -parse 查不出）",
     "本地无 iOS SDK 无法提前发现 → 靠 CI，但同类错误可先用 test_module_imports 兜住边界"),
    (r"IPA 检查|check_ipa",
     "打包产物不合规（图标/签名/资源/最低版本）",
     "scripts/check_ipa.py"),
    (r"✗ ([^\n]{0,60})",
     "判据红了",
     "scripts/run_gates.py --changed-only"),
    (r"error: ([^\n]{0,120})",
     "编译错误",
     "—"),
]


def sh(args: list[str], timeout: int = 180) -> str:
    env = dict(os.environ)
    for key in ("HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "https_proxy", "http_proxy"):
        env.pop(key, None)          # 代理在本机时通时不通，gh 直连更稳
    # token 从环境或本机私有文件取（文件权限 600，不进仓库）；两者都没有就让 gh 自己报错
    if not env.get("GH_TOKEN"):
        token_file = Path(os.environ.get("GH_TOKEN_FILE", "/tmp/.ghtok_x"))
        if token_file.exists():
            env["GH_TOKEN"] = token_file.read_text().strip()
    try:
        out = subprocess.run(args, capture_output=True, text=True, timeout=timeout, env=env)
        return out.stdout or out.stderr
    except subprocess.TimeoutExpired:
        return ""


def latest_failed_run(repo: str) -> dict | None:
    raw = sh(["gh", "run", "list", "--repo", repo, "--limit", "10",
              "--json", "databaseId,headSha,status,conclusion,displayTitle"])
    try:
        runs = json.loads(raw or "[]")
    except json.JSONDecodeError:
        return None
    for run in runs:
        if run.get("conclusion") == "failure":
            return run
    return None


def wait_for_head(repo: str, timeout: int = 1800) -> dict | None:
    deadline = time.time() + timeout
    while time.time() < deadline:
        raw = sh(["gh", "run", "list", "--repo", repo, "--limit", "1",
                  "--json", "databaseId,headSha,status,conclusion"])
        try:
            runs = json.loads(raw or "[]")
        except json.JSONDecodeError:
            runs = []
        if runs and runs[0].get("status") == "completed":
            return runs[0]
        time.sleep(45)
    return None


def jobs_of(repo: str, run_id: int) -> tuple[list[dict], bool]:
    """返回 (jobs, 是否取到)。取不到和"没有 job"是两件事 —— 混为一谈会误诊成 workflow 坏了。"""
    for attempt in ("api", "view"):
        if attempt == "api":
            raw = sh(["gh", "api", f"repos/{repo}/actions/runs/{run_id}/jobs?per_page=20"])
            try:
                jobs = json.loads(raw or "{}").get("jobs", [])
            except json.JSONDecodeError:
                continue
        else:
            raw = sh(["gh", "run", "view", str(run_id), "--repo", repo, "--json", "jobs"])
            try:
                jobs = json.loads(raw or "{}").get("jobs", [])
            except json.JSONDecodeError:
                continue
        if jobs:
            return jobs, True
    return [], False


def failed_log(repo: str, run_id: int) -> str:
    # "log not found" 意味着 workflow 本身没起来 —— 这本身就是要分诊的结论
    return sh(["gh", "run", "view", str(run_id), "--repo", repo, "--log-failed"], timeout=300)


def classify(log: str) -> list[dict]:
    findings: list[dict] = []
    seen: set[str] = set()
    for pattern, why, gate in PATTERNS:
        for match in re.finditer(pattern, log):
            detail = match.group(0).strip()[:200]
            key = (why, detail)
            if key in seen:
                continue
            seen.add(key)          # 同一句错在日志里会出现几十遍
            findings.append({"why": why, "detail": detail, "localGate": gate})
            break                  # 每类只报第一条，够定位就行
    return findings


def triage(repo: str, run_id: int | None) -> dict:
    run = None
    if run_id is None:
        run = wait_for_head(repo, timeout=60) or latest_failed_run(repo)
    if run is None and run_id is None:
        return {"status": "no-run", "message": "找不到任何 run（token 或网络？）"}

    rid = run_id or int(run["databaseId"])
    jobs, jobs_loaded = jobs_of(repo, rid)
    if run_id is not None:
        raw = sh(["gh", "api", f"repos/{repo}/actions/runs/{rid}"])
        try:
            run = json.loads(raw or "{}")
        except json.JSONDecodeError:
            run = {}
    head = (run or {}).get("headSha", "")

    if not jobs and not jobs_loaded:
        return {
            "status": "unknown",
            "run": rid,
            "head": head[:7],
            "message": "取不到这个 run 的 job 列表（网络/额度？）—— 不能据此断定 workflow 坏了",
        }
    if not jobs and jobs_loaded:
        return {
            "status": "workflow-broken",
            "run": rid,
            "head": head[:7],
            "why": "这个 run 没有任何 job —— workflow 本身没通过解析（日志会是 log not found）",
            "next": "先跑 scripts/test_workflow_yaml.py",
            "localGate": "scripts/test_workflow_yaml.py",
        }

    failed_jobs = [j["name"] for j in jobs if j.get("conclusion") == "failure"]
    if not failed_jobs:
        return {"status": "green", "run": rid, "head": head[:7],
                "jobs": {j["name"]: j.get("conclusion") for j in jobs}}

    log = failed_log(repo, rid)
    findings = classify(log)
    if not findings:
        findings = [{"why": "未能归类，需要看原始日志", "detail": log.strip().splitlines()[-1][:160] if log.strip() else "（空日志）",
                     "localGate": "—"}]
    return {
        "status": "failure",
        "run": rid,
        "head": head[:7],
        "failedJobs": failed_jobs,
        "findings": findings,
        "verdict": next((j.get("conclusion") for j in jobs if j["name"] == "ipa"), None),
    }


def render(result: dict) -> None:
    status = result.get("status")
    if status == "green":
        print(f"run {result['run']} ({result['head']}) 全绿")
        for name, conclusion in (result.get("jobs") or {}).items():
            print(f"  {name}: {conclusion}")
        return
    if status == "workflow-broken":
        print(f"run {result['run']} ({result['head']}) 没有任何 job")
        print("  原因：" + result["why"])
        print("  下一步：" + result["next"])
        print("  本地判据：" + result["localGate"])
        return
    if status != "failure":
        print(result.get("message", "无结果"))
        return

    print(f"run {result['run']} ({result['head']}) 失败：{', '.join(result['failedJobs'])}")
    for finding in result["findings"]:
        print(f"\n  ▸ {finding['why']}")
        print(f"    {finding['detail']}")
        if finding.get("localGate") and finding["localGate"] != "—":
            print(f"    本地能提前抓到：{finding['localGate']}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="CI 失败自动分诊")
    parser.add_argument("--repo", default=REPO_DEFAULT)
    parser.add_argument("--run", type=int)
    parser.add_argument("--watch", action="store_true", help="等最新 run 跑完再分诊")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args(argv)

    if args.watch and args.run is None:
        run = wait_for_head(args.repo)
        if run:
            args.run = int(run["databaseId"])

    result = triage(args.repo, args.run)
    if args.json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        render(result)
    return 0 if result.get("status") == "green" else 1


if __name__ == "__main__":
    sys.exit(main())
