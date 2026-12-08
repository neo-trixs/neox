#!/usr/bin/env python3
"""Cache download order: next video first, long videos never block the next one (1.5.2)."""
import subprocess, tempfile, unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CACHE = (ROOT / "neox/DouyinVideoCache.swift").read_text()

import sys
sys.path.insert(0, str(ROOT / "scripts"))
import swiftpm_fixture  # noqa: E402  —— 夹具吃真实构建产物，别拼源文件


def extract(src, start):
    i = src.index(start)
    depth, j, opened = 0, i, False
    while True:
        c = src[j]
        if c == "{": depth += 1; opened = True
        elif c == "}": depth -= 1
        j += 1
        if opened and depth == 0: return src[i:j]


class CacheOrderTests(unittest.TestCase):
    def test_plan(self):
        plan = extract(CACHE, "    nonisolated static func plan(current: DYAweme, ahead: [DYAweme]) -> [String]")
        plan = plan.replace("nonisolated static func", "func")
        harness = r'''
import Foundation
struct DYAweme { let id: String; var duration: Double; var images: [String] = []; var play: String? = "u" }
let maxDuration: Double = 1800
let longThreshold: Double = 600
let blockingDuration: Double = 90
''' + plan + r'''
func v(_ id: String, _ d: Double) -> DYAweme { DYAweme(id: id, duration: d) }
let assumeBitsPerSecond: Double = 2_500_000
let sizeCap: Double = 250 * 1024 * 1024
func localURL(_ id: String) -> URL? { nil }
// 当前正在联网播的长视频(>10分钟)不下载（会和播放抢带宽）；下一条照常缓存
var p = plan(current: v("cur", 900), ahead: [v("next", 30), v("after", 45)])
precondition(p == ["next", "after"], "\(p)")
// 8 分钟不算长视频：照常整条缓存，排在短的后面
p = plan(current: v("cur", 480), ahead: [v("next", 30), v("after", 45)])
precondition(p == ["next", "after", "cur"], "\(p)")
// 短的在播：当前照常下；下一条是长视频，排在短的后面
p = plan(current: v("cur", 20), ahead: [v("next", 300), v("after", 40)])
precondition(p == ["cur", "after", "next"], "\(p)")
// 都短：当前（在播但很短）→ 下一条 → 后面
p = plan(current: v("cur", 20), ahead: [v("next", 30), v("after", 40)])
precondition(p == ["cur", "next", "after"], "\(p)")
// 超过 30 分钟不排；图集不排
p = plan(current: v("cur", 2000), ahead: [DYAweme(id: "img", duration: 0, images: ["x"], play: nil), v("after", 1900)])
precondition(p.isEmpty, "\(p)")
// 旧版漏掉紧挨着的下一条：现在下一条一定在计划里
p = plan(current: v("cur", 60), ahead: [v("next", 60)])
precondition(p.contains("next"), "\(p)")
print("PASS cache order: long current never downloaded (no bandwidth fight); next cached; >30min and oversize skipped")
'''
        with tempfile.TemporaryDirectory() as d:
            f = Path(d) / "Plan.swift"; f.write_text(harness)
            r = subprocess.run(["swift", str(f)], text=True, capture_output=True, timeout=120)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        print(r.stdout.strip())

    def test_net_policy(self):
        """"""
        # DYNetPolicy 已下沉到 NeoxCore：夹具直接吃模块，不再从源码切片
        #（切片会把 DYNetPath/DYStreamLoader 这些 UIKit 依赖一起拖进来，永远拼不齐）
        harness = "import Foundation\nimport NeoxCore\n" + r'''
typealias P = DYNetPolicy.Plan
func plan(_ cell: Bool, _ wifiSaver: Bool, _ cellSaver: Bool, _ n: Int, streaming: Bool = true) -> P {
    DYNetPolicy.plan(cellular: cell, wifiSaver: wifiSaver, cellSaver: cellSaver, streaming: streaming, limit: n)
}
// Plan 的成员逐一比较（Plan 的 init 是 internal，模块外构造不了 —— 这本身是好事）
func expect(_ p: P, low: Bool, preload: Int, whole: Int, _ name: String) {
    precondition(p.lowQuality == low && p.preload == preload && p.whole == whole,
                 "\(name): 实际 \(p.lowQuality)/\(p.preload)/\(p.whole)")
}
// Wi-Fi 省流量关（默认）：按设置条数整条下
expect(plan(false, false, true, 10), low: false, preload: 10, whole: 10, "wi-fi 默认")
expect(plan(false, false, true, 5), low: false, preload: 5, whole: 5, "wi-fi 5 条")
// Wi-Fi 省流量开：按设置条数备开头，不整条下
expect(plan(false, true, true, 10), low: false, preload: 10, whole: 0, "wi-fi 省流量")
// 蜂窝省流量开（默认）：低一档、只备 1 条开头
expect(plan(true, false, true, 10), low: true, preload: 1, whole: 0, "蜂窝省流量")
// 蜂窝省流量关：高清 + 2 条整条
expect(plan(true, false, false, 10), low: false, preload: 2, whole: 2, "蜂窝高清")
expect(plan(true, true, false, 1), low: false, preload: 2, whole: 2, "蜂窝不看预缓存数量")
// 条数夹在 1…10
precondition(plan(false, false, true, 50).preload == 10 && plan(false, false, true, 0).preload == 1)
// 关了边下边播：按条数整条下
expect(plan(true, false, true, 5, streaming: false), low: false, preload: 5, whole: 5, "关边下边播")
print("PASS net policy: wifi/cellular saver x network")
'''
        with tempfile.TemporaryDirectory() as d:
            # 夹具体引用了 DYAweme（模型在 neox/Models，且带 import NeoxCore）
            # DYStreamPlan / DYNetPolicy 都在 NeoxCore 模块里，直接用产物；
            # 只剩 DYAweme（App 侧 Foundation 模型）需要带源码。
            f = Path(d) / "NP.swift"; f.write_text(harness)
            binary = Path(d) / "np"
            build = subprocess.run(["swiftc", *swiftpm_fixture.build_flags(), str(f), "-o", str(binary)],
                                   text=True, capture_output=True, timeout=300)
            if build.returncode != 0:
                self.fail(build.stdout + build.stderr)
            r = subprocess.run([str(binary)], text=True, capture_output=True, timeout=120)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        print(r.stdout.strip())
        cache = CACHE
        self.assertIn("let whole = DYNetPolicy.current.whole", cache)
        self.assertIn("let follow = Array(rest.prefix(whole))", cache)
        # 预缓存条数的消费点已从 feed 页搬到 DYPreloader（判据跟着代码走，不是跟着旧路径红）
        self.assertIn("DYNetPolicy.current.preload", (ROOT / "neox/DYPreloader.swift").read_text())

    def test_telemetry_is_release(self):
        tel = (ROOT / "neox/DYPlaybackTelemetry.swift").read_text()
        self.assertNotIn("#if DEBUG", tel)
        self.assertIn("DYLiveModel.log(\"DDSTALL", tel)
        self.assertIn("DYLiveModel.log(\"DDSTARTUP", tel)
        player = (ROOT / "neox/ShortVideoPlayer.swift").read_text()
        self.assertEqual(player.count("telemetry.begin("), 2)
        self.assertGreaterEqual(player.count("telemetry.end()"), 2)


if __name__ == "__main__":
    unittest.main()
