#!/usr/bin/env python3
"""「发现」画布排序判据：真编译 NeoxCore 里的 DYDiscoverRank，然后断言排序行为。

这块逻辑是纯函数，最该被测 —— 但它决定用户第一眼看到什么，
一旦退化成「谁在前面谁先出」，界面还是好看的，只是推荐没了。
所以判据盯四件事：
  1. 同样的输入必须同样输出（可解释、可复现）
  2. 混排：同类型不许连续堆到第三张（否则整屏都是图片）
  3. 新鲜度：有日期的近期内容排在很久以前的前面
  4. 完整度：能播的优先于不能播的（点进去空白是最伤的体验）
"""

from __future__ import annotations

import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
def require(condition, message):
    if not condition:
        raise SystemExit(f"发现画布判据：{message}")

from swiftpm_fixture import sources  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
NOW = 1_800_000_000.0

FIXTURE = r"""
import Foundation

let now = %(now)f
func c(_ id: String, _ kind: DYDiscoverCandidate.Kind, ageDays: Double? = nil,
       cover: Bool = true, playable: Bool = false, summary: Bool = false,
       sourceCount: Int = 10) -> DYDiscoverCandidate {
    DYDiscoverCandidate(id: id, kind: kind,
                        publishedAt: ageDays.map { now - $0 * 86400 },
                        hasCover: cover, hasPlayable: playable, hasSummary: summary,
                        sourceItemCount: sourceCount)
}

var problems: [String] = []

// 1) 确定性：同样输入两次，结果必须一模一样
let pool = [
    c("v1", .video, ageDays: 1, playable: true),
    c("i1", .image, ageDays: 2),
    c("t1", .text, ageDays: 0.5),
    c("a1", .audio, ageDays: 3, playable: true),
    c("v2", .video, ageDays: 9, playable: true),
    c("i2", .image, ageDays: 12, playable: true),
]
let first = DYDiscoverRank.rank(pool, limit: 6, now: now).map(\.id)
let second = DYDiscoverRank.rank(pool, limit: 6, now: now).map(\.id)
if first != second { problems.append("排序不确定：\(first) vs \(second)") }
if first.count != 6 { problems.append("排序丢了条目：\(first.count)/6") }

// 2) 混排：任何类型都不许连续出现 3 次以上
let manySame = (0..<9).map { c("img\($0)", .image, ageDays: Double($0) * 0.1) }
let mixed = DYDiscoverRank.rank(manySame, limit: 9, now: now).map { $0.kind }
var run = 1
for i in 1..<mixed.count {
    run = mixed[i] == mixed[i - 1] ? run + 1 : 1
}
// 全是同类型时可以连续（没有别的可选），但惩罚必须真的存在：
// 只有 1 个别的类型时，连续是不可避免的（没有可换的）——
// 所以这条要给出足够多的替代项，才能真正测出"惩罚让位"
let withOthers = manySame + (0..<4).map { c("vid\($0)", .video, ageDays: 20, playable: true) }
let order2 = DYDiscoverRank.rank(withOthers, limit: 10, now: now).map(\.kind)
var maxRun = 1
var current = 1
for i in 1..<order2.count {
    current = order2[i] == order2[i - 1] ? current + 1 : 1
    maxRun = max(maxRun, current)
}
if maxRun > 3 { problems.append("混排失效：同类型连续 \(maxRun) 条（有替代项时不该超过 3）") }

// 3) 新鲜度：1 天前 vs 30 天前，同条件时新的在前
let fresh = DYDiscoverRank.rank([c("old", .video, ageDays: 30, playable: true),
                                 c("new", .video, ageDays: 1, playable: true)],
                                limit: 2, now: now).map(\.id)
if fresh.first != "new" { problems.append("新鲜度没起作用：\(fresh)") }

// 4) 完整度：能播 > 不能播（其余完全相同）
let playableFirst = DYDiscoverRank.rank([c("noplay", .video, ageDays: 2, playable: false),
                                         c("canplay", .video, ageDays: 2, playable: true)],
                                        limit: 2, now: now).map(\.id)
if playableFirst.first != "canplay" { problems.append("能播的没排前面：\(playableFirst)") }

// 5) 缺日期不等于最旧：没有日期的不会被压到有日期的后面（中性 0.5）
if let noDateScore = Optional(DYDiscoverRank.baseScore(c("x", .image), now: now)) {
    let oldScore = DYDiscoverRank.baseScore(c("y", .image, ageDays: 365), now: now)
    if noDateScore < oldScore { problems.append("缺日期被当成最旧（\(noDateScore) < \(oldScore)）") }
}

// 6) 说明文字必须给出真实构成，不能是空的
let label = DYDiscoverRank.explain(DYDiscoverRank.rank(pool, limit: 6, now: now))
if label.isEmpty || label.contains("混排 ") && label.count <= 4 {
    problems.append("画布说明是空壳：\(label)")
}

if !problems.isEmpty {
    print("发现画布判据：\(problems.count) 个问题")
    for p in problems { print("  ✗ " + p) }
    exit(1)
}
print("发现画布判据：0 个问题（确定性 / 混排 / 新鲜度 / 完整度 / 缺日期中性 / 说明非空）")
"""


def main() -> int:
    code = FIXTURE % {"now": NOW}
    with tempfile.TemporaryDirectory() as tmp:
        fixture = Path(tmp) / "main.swift"
        fixture.write_text(code)
        binary = Path(tmp) / "rank"
        cmd = ["swiftc", *sources(), str(fixture), "-o", str(binary)]
        build = subprocess.run(cmd, capture_output=True, text=True)
        require(build.returncode == 0, f"舱内编译失败：{build.stderr.strip()[:400]}")
        run = subprocess.run([str(binary)], capture_output=True, text=True)
        print(run.stdout.strip() or run.stderr.strip())
        return run.returncode


if __name__ == "__main__":
    sys.exit(main())
