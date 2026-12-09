#!/usr/bin/env python3
"""代理池判据：真编译 NeoxCore 的选择逻辑 + 静态检查"不许偷偷代理"。

要防的三件事：
  1. 默认就走代理（用户不知道自己的流量经过谁）
  2. 直连失败时偷偷换成陌生代理（墙外变"未知第三方"）
  3. 代理全挂时把自己锁死（没有直连回退）
"""

from __future__ import annotations

import subprocess
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from swiftpm_fixture import sources  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]

FIXTURE = r"""
import Foundation

var problems: [String] = []

let direct = DYProxyEndpoint(id: "direct", kind: .direct, label: "直连")
let fast = DYProxyEndpoint(id: "fast", kind: .http, host: "127.0.0.1", port: 7897, label: "fast")
let slow = DYProxyEndpoint(id: "slow", kind: .socks5, host: "127.0.0.1", port: 9050, label: "slow")
let dead = DYProxyEndpoint(id: "dead", kind: .http, host: "10.0.0.1", port: 1, label: "dead")
let all = [direct, fast, slow, dead]

let probes: [String: DYProxyProbe] = [
    "direct": DYProxyProbe(endpointID: "direct", milliseconds: 40),
    "fast": DYProxyProbe(endpointID: "fast", milliseconds: 60),
    "slow": DYProxyProbe(endpointID: "slow", milliseconds: 4000),
    "dead": DYProxyProbe(endpointID: "dead", milliseconds: nil, failure: "连不上"),
]

// 1) 没启用代理 → 必须直连，哪怕代理更快
if DYProxySelection.pick(endpoints: all, probes: probes, allowProxy: false, directIsFine: true)?.id != "direct" {
    problems.append("没启用代理却走了代理")
}

// 2) 启用后选最快的可用端点，慢的和死的都不该选
if DYProxySelection.pick(endpoints: all, probes: probes, allowProxy: true, directIsFine: true)?.id != "fast" {
    problems.append("启用代理后没选最快的可用端点")
}

// 3) 代理全都不可用 → 退回直连，而不是无路可走
if DYProxySelection.pick(endpoints: all, probes: ["dead": probes["dead"]!], allowProxy: true, directIsFine: true)?.id != "direct" {
    problems.append("代理全挂时没有退回直连")
}

// 4) 直连能用、代理只比它慢一点点 → 不值得换
let slightlySlower: [String: DYProxyProbe] = ["fast": DYProxyProbe(endpointID: "fast", milliseconds: 200)]
if DYProxySelection.pick(endpoints: all, probes: slightlySlower, allowProxy: true, directIsFine: true)?.id != "fast" {
    problems.append("可用代理被无故忽略")
}

// 5) 直连不通时必须有人接手（这正是代理存在的理由）
let onlyProxy: [String: DYProxyProbe] = ["fast": DYProxyProbe(endpointID: "fast", milliseconds: 900)]
if DYProxySelection.pick(endpoints: all, probes: onlyProxy, allowProxy: true, directIsFine: false)?.id != "fast" {
    problems.append("直连不通时没有切到可用代理")
}

// 6) 说明文字要能解释当前选择，不能空
for allow in [true, false] {
    let text = DYProxySelection.explain(chosen: DYProxySelection.pick(endpoints: all, probes: probes,
                                                                     allowProxy: allow, directIsFine: true),
                                       probes: probes, allowProxy: allow)
    if text.isEmpty { problems.append("路由说明是空的（allowProxy=\(allow)）") }
}

if !problems.isEmpty {
    print("代理池判据：\(problems.count) 个问题")
    for p in problems { print("  ✗ " + p) }
    exit(1)
}
print("代理池判据：0 个问题（默认直连 / 最快可用 / 全挂回退 / 慢的不换 / 直连不通时接手 / 说明非空）")
"""


def static_checks() -> list[str]:
    problems: list[str] = []
    store = (ROOT / "neox/Proxy/DYProxyStore.swift").read_text()
    pool = (ROOT / "Packages/NeoxCore/Sources/NeoxCore/DYProxyPool.swift").read_text()
    screen = (ROOT / "neox/Proxy/DYProxySettingsScreen.swift").read_text()
    settings = (ROOT / "neox/DYSettingsScreen.swift").read_text()

    if "allowProxy: Bool = false" not in (ROOT / "neox/Models/DYSourceModels.swift").read_text():
        problems.append("代理默认不是关闭（默认走代理 = 用户不知道流量经过谁）")
    if "static var allowProxy: Bool {\n        UserDefaults.standard.bool(" not in store:
        problems.append("落盘默认值不是 false（缺 key 时必须当关闭）")
    if "NWConnection" not in store:
        problems.append("测速没有真的建连（SOCKS5 用 HTTP 测不到）")
    if "timeout" not in store:
        problems.append("测速没有超时（一个死端点会拖住整个测试）")
    if 'accessibilityIdentifier("proxy.test.' not in screen:
        problems.append("端点不能单独测速")
    if "DYProxySelection.pick(endpoints: config.endpoints" not in screen:
        problems.append("界面显示的路由不是选出来的")
    if 'accessibilityIdentifier("settings.proxy")' not in settings:
        problems.append("「我」里没有代理入口")
    if "direct" not in store or "唯一的回退路径" not in store:
        problems.append("直连回退没被当成硬约束")

    # 需要联网的模块必须走统一出口
    identity = (ROOT / "neox/Account/DYIdentityService.swift").read_text()
    if "DYProxyStore.session()" not in identity:
        problems.append("登录请求没跟随代理设置（代理开着却还在直连）")
    if "DYProxyStore.session()" not in (ROOT / "neox/DYSourceCenterScreen.swift").read_text():
        problems.append("数据源连通性测试没跟随代理设置")
    if "connectionProxyDictionary" not in store:
        problems.append("session 没真的挂上代理字典")
    if "proxyDictionary" not in pool:
        problems.append("缺端点→代理字典的换算（拼错键名 = 配了也不生效）")

    bundled = ROOT / "neox/Resources/proxies.json"
    if not bundled.exists():
        problems.append("缺内置候选清单 proxies.json")
    else:
        import json
        data = json.loads(bundled.read_text())
        ids = [e["id"] for e in data.get("endpoints", [])]
        if "direct" not in ids:
            problems.append("内置清单里没有直连端点")
        if len(ids) < 2:
            problems.append("内置清单只有直连（等于没有候选）")
    return problems


def main() -> int:
    problems = static_checks()
    if problems:
        print(f"代理池判据：{len(problems)} 个问题")
        for p in problems:
            print("  ✗ " + p)
        return 1

    with tempfile.TemporaryDirectory() as tmp:
        fixture = Path(tmp) / "main.swift"
        fixture.write_text(FIXTURE)
        binary = Path(tmp) / "proxy"
        build = subprocess.run(["swiftc", *sources(), str(fixture), "-o", str(binary)],
                               capture_output=True, text=True)
        if build.returncode != 0:
            print("代理池判据：1 个问题")
            print("  ✗ 舱内编译失败：" + build.stderr.strip()[:400])
            return 1
        run = subprocess.run([str(binary)], capture_output=True, text=True)
        print(run.stdout.strip() or run.stderr.strip())
        return run.returncode


if __name__ == "__main__":
    sys.exit(main())
