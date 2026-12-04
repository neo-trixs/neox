#!/usr/bin/env python3
"""门：模拟器选择 + WebKit bug 293831 fallback 路径。

为什么值得一道门：CI 上「挑错 runtime」和「fallback 路径拼错」的症状一样——
一条用例都不跑、日志只有一行 Testing started。这道门把两个函数钉死在本地，
不花 CI 的 10 分钟。

样例 JSON 按 `xcrun simctl list -j` 的**真实形状**造：devices 用 runtime identifier
作 key，设备对象里没有 runtimeIdentifier 字段（按字段查会一条都匹配不到，CI 上踩过）。
"""
import json
import os
import plistlib
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SIM = "com.apple.CoreSimulator.SimRuntime."
FAILED = []


def check(cond, msg):
    if cond:
        print(f"  ✓ {msg}")
    else:
        print(f"  ✗ {msg}")
        FAILED.append(msg)


def rt(tag, version):
    """tag: 'iOS-18-5' → identifier 用 simctl 的真实拼法"""
    return {"identifier": SIM + tag.replace("-", "."), "name": f"iOS {version}",
            "platform": "iOS", "isAvailable": True,
            "bundlePath": f"/RT/iOS {version}.simruntime"}


def dev(udid, name="iPhone 16 Pro"):
    """真实设备对象：没有 runtimeIdentifier（runtime 由字典 key 给）。"""
    return {"udid": udid, "name": name, "isAvailable": True, "state": "Shutdown"}


def run_choice(runtimes, devices):
    with tempfile.TemporaryDirectory() as tmp:
        rp, dp = os.path.join(tmp, "r.json"), os.path.join(tmp, "d.json")
        json.dump({"runtimes": runtimes}, open(rp, "w"))
        json.dump({"devices": devices}, open(dp, "w"))
        env = dict(os.environ, NEOX_RUNTIMES_JSON=rp, NEOX_DEVICES_JSON=dp)
        return subprocess.run(
            [sys.executable, os.path.join(ROOT, "scripts", "sim_runtime_choice.py")],
            capture_output=True, text=True, env=env)


def main():
    r185, r182, r180 = rt("iOS-18-5", "18.5"), rt("iOS-18-2", "18.2"), rt("iOS-18-0", "18.0")

    print("== 1. 有 < 18.4 的 runtime 时优先它（bug 293831 那条线不存在）==")
    res = run_choice(
        [r185, r182],
        {r185["identifier"]: [dev("UDID-185")], r182["identifier"]: [dev("UDID-182")]})
    check(res.returncode == 0, f"退出码 0（实际 {res.returncode}）")
    check("UDID=UDID-182" in res.stdout, "选中 18.2 的 UDID")
    check("/RT/iOS 18.2.simruntime/Contents/Resources/RuntimeRoot"
          "/System/Cryptexes/OS/usr/lib/swift" in res.stdout, "fallback 路径拼对")

    print("== 2. 两个都在安全线内 → 取版本更高的 ==")
    res = run_choice(
        [r180, r182],
        {r180["identifier"]: [dev("UDID-180")], r182["identifier"]: [dev("UDID-182")]})
    check("UDID=UDID-182" in res.stdout, "18.0 与 18.2 之间选 18.2")

    print("== 3. 只有 ≥18.4 → 退回最高版本，仍给 fallback（不静默失败）==")
    r184 = rt("iOS-18-4", "18.4")
    res = run_choice(
        [r185, r184],
        {r185["identifier"]: [dev("UDID-185")], r184["identifier"]: [dev("UDID-184")]})
    check(res.returncode == 0, "退出码 0")
    check("UDID=UDID-185" in res.stdout, "选中最高版本 18.5")

    print("== 4. 没有 iPhone 16* / runtime 不可用 → 非 0（不许假绿）==")
    res = run_choice(
        [r185],
        {r185["identifier"]: [dev("UDID-X", name="iPhone SE (3rd generation)")]})
    check(res.returncode != 0, "挑不到时非 0 退出")
    check("选模拟器失败" in res.stderr, "错误说清原因")

    print("== 5. xctestrun 注入：两种格式都生效，找不到靶时非 0 ==")
    patch = os.path.join(ROOT, "scripts", "patch_xctestrun_env.py")
    with tempfile.TemporaryDirectory() as tmp:
        for tag, payload in [
            ("legacy", {"neoxCoreTests": {"TestHostPath": "a/neox.app",
                                          "TestBundlePath": "a/t.xctest"}}),
            ("nested", {"TestConfigurations": [{"Name": "c", "TestTargets": [
                {"TestHostPath": "b/neox.app", "TestBundlePath": "b/t.xctest"}]}]}),
        ]:
            p = os.path.join(tmp, f"{tag}.xctestrun")
            plistlib.dump(payload, open(p, "wb"))
            res = subprocess.run([sys.executable, patch, p,
                                  "DYLD_FALLBACK_LIBRARY_PATH=/fb"],
                                 capture_output=True, text=True)
            check(res.returncode == 0, f"{tag} 格式注入成功")
            check("/fb" in json.dumps(plistlib.load(open(p, "rb"))),
                  f"{tag} 环境变量已落盘")

        empty = os.path.join(tmp, "empty.xctestrun")
        plistlib.dump({"Foo": {"Bar": 1}}, open(empty, "wb"))
        res = subprocess.run([sys.executable, patch, empty, "K=V"],
                             capture_output=True, text=True)
        check(res.returncode != 0, "没有测试靶时非 0 退出（不静默成功）")

    print()
    if FAILED:
        print(f"✗ {len(FAILED)} 项失败")
        return 1
    print("✓ sim_runtime 门全绿")
    return 0


if __name__ == "__main__":
    sys.exit(main())
