#!/usr/bin/env python3
"""UI 交互清单：把 App 里的 `accessibilityIdentifier(...)` 全量抽出来，按文件归类。

用途有两个（都不需要 Xcode、不需要模拟器）：
  1. 出清单：`python3 scripts/uitest_inventory.py` 看全量标识符；`--md <path>` 落成表格；
     `--write <path>` 落成扫描测试要读的 TSV（id 模式 / 是否字面量 / 文件）。
  2. 算覆盖：`--coverage <log>` 读 `neoxUITests/DYInteractionSweepTests` 打出来的
     `SWEEP_TAP id=... ok=1/0` 行，算出「清单里的标识符被真点过多少」，并把没点过的列出来。

为什么要有这个东西：这个 App 有 400+ 个交互标识符，人手点一遍不现实；而「点不到」
（白屏、被视频层盖住、点完就崩）恰恰是只能在真机/模拟器上才暴露的一类缺陷。
清单 + 扫描测试 + 覆盖率三件套，才谈得上「每个交互都测过」。
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IDENTIFIER = re.compile(r'accessibilityIdentifier\(\s*"((?:[^"\\]|\\.)*)"')
INTERPOLATION = re.compile(r'\\\(([^)]*)\)')

# 危险/副作用：扫的时候默认跳过（会发请求、发帖、删东西、退出登录、提交反馈）
DANGEROUS = (
    "send", "publish", "upload", "delete", "remove", "logout", "logout",
    "submit", "feedback", "report", "pay", "verify", "unfollow",
    "clear", "reset", "wipe", "cancel.order",
)


def literals(text: str) -> str:
    """把插值部分换成通配符，得到匹配用的正则片段（先占位再转义，避免转义串被二次解释）。"""
    placeholder = "INTERP"
    escaped = re.escape(INTERPOLATION.sub(placeholder, text))
    return escaped.replace(placeholder, "[^\\s]+")


def collect():
    rows = []
    # 递归：neox/Features/*.swift 这类子目录也曾被漏掉（功能中心的 20 个行 id 全在里面）
    for path in sorted((ROOT / "neox").rglob("*.swift")):
        for lineno, line in enumerate(path.read_text(errors="replace").split("\n"), 1):
            for match in IDENTIFIER.finditer(line):
                raw = match.group(1)
                # 处理源文件里写成 \"...\" 的情况（少见，稳妥起见）
                raw = raw.replace('\\"', '"')
                rows.append({
                    "id": raw,
                    "pattern": "^" + literals(raw) + "$",
                    "dynamic": bool(INTERPOLATION.search(raw)),
                    "file": str(path.relative_to(ROOT)),
                    "line": lineno,
                    "dangerous": any(tok in raw.lower() for tok in DANGEROUS),
                })
    # 同一个 id 在多个文件里出现时只留一行（按 id 去重），但保留全部出处
    by_id = {}
    for row in rows:
        seen = by_id.setdefault(row["id"], row)
        seen.setdefault("also", []).append(f"{row['file']}:{row['line']}")
    return list(by_id.values())


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--write", help="写扫描测试用的 TSV")
    ap.add_argument("--json", help="写 JSON（含出处/是否动态/是否危险）")
    ap.add_argument("--md", help="写 markdown 表格")
    ap.add_argument("--coverage", help="读扫描测试日志，算覆盖率")
    args = ap.parse_args()

    rows = collect()
    literal = [r for r in rows if not r["dynamic"]]
    dynamic = [r for r in rows if r["dynamic"]]
    risky = [r for r in rows if r["dangerous"]]

    if args.write:
        Path(args.write).write_text("".join(
            f"{r['pattern']}\t{1 if r['dangerous'] else 0}\t{r['file']}:{r['line']}\n" for r in rows))
    if args.json:
        Path(args.json).write_text(json.dumps(rows, ensure_ascii=False, indent=1))
    if args.md:
        lines = ["# UI 交互清单（自动生成，勿手改）", "",
                 f"共 **{len(rows)}** 个标识符：字面量 {len(literal)} / 带插值 {len(dynamic)}；"
                 f"其中 {len(risky)} 个带副作用（扫描时默认跳过）。", "",
                 "| 标识符 | 动态 | 跳过 | 出处 |", "| --- | --- | --- | --- |"]
        for r in sorted(rows, key=lambda x: x["id"]):
            lines.append(f"| `{r['id']}` | {'是' if r['dynamic'] else ''} | "
                         f"{'⛔' if r['dangerous'] else ''} | `{r['file']}:{r['line']}` |")
        Path(args.md).write_text("\n".join(lines) + "\n")

    print(f"标识符 {len(rows)} 个：字面量 {len(literal)}，带插值 {len(dynamic)}，"
          f"带副作用 {len(risky)}（扫描默认跳过）")
    by_file = {}
    for r in rows:
        by_file[r["file"]] = by_file.get(r["file"], 0) + 1
    for file, count in sorted(by_file.items(), key=lambda kv: -kv[1])[:12]:
        print(f"  {count:4d}  {file}")
    if len(by_file) > 12:
        print(f"  …另有 {len(by_file) - 12} 个文件")

    if args.coverage:
        log = Path(args.coverage).read_text(errors="replace")
        tapped, failed = set(), set()
        for m in re.finditer(r"SWEEP_TAP id=(\S+) ok=([01])", log):
            (tapped if m.group(2) == "1" else failed).add(m.group(1))

        def hit(row) -> bool:
            pat = re.compile(row["pattern"])
            return any(pat.match(t) for t in tapped)

        covered = [r for r in rows if hit(r)]
        missing = [r for r in rows if not hit(r) and not r["dangerous"]]
        blocked = [r for r in rows if any(re.compile(r["pattern"]).match(t) for t in failed)]
        print(f"\n扫描命中：{len(covered)}/{len(rows)}"
              f"（{len(covered) * 100 / max(1, len(rows)):.0f}%），"
              f"点击失败 {len(blocked)}，未触达（不含显式跳过）{len(missing)}")
        for r in missing[:40]:
            print(f"  未触达  {r['id']}   {r['file']}:{r['line']}")
        for r in blocked[:20]:
            print(f"  点不动  {r['id']}   {r['file']}:{r['line']}")
        if missing or blocked:
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
