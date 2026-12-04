#!/usr/bin/env python3
"""门：模拟器选择 + WebKit bug 293831 fallback 路径。

为什么值得一道门：CI 上「挑错 runtime」和「fallback 路径拼错」的症状一样——
一条用例都不跑、日志只有一行 Testing started。这道门把两个函数钉死在本地，
不花 CI 的 10 分钟。
"""
import json
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FAILED = []


def check(cond, msg):
    if cond:
        print(f"  ✓ {msg}")
    else:
        print(f"  ✗ {msg}")
        FAILED.append(msg)


def run_choice(runtimes, devices):
    with tempfile.TemporaryDirectory() as tmp:
        rp, dp = os.path.join(tmp, "r.json"), os.path.join(tmp, "d.json")
        json.dump(runtimes, open(rp, "w"))
        json.dump(devices, open(dp, "w"))
        env = dict(os.environ, NEOX_RUNTIMES_JSON=rp, NEOX_DEVICES_JSON=dp)
        return subprocess.run(
            [sys.executable, os.path.join(ROOT, "scripts", "sim_runtime_choice.py")],
            capture_output=True, text=True, env=env)


def rt(ident, name, version):
    return {"identifier": ident, "name": name, "platform": "iOS",
            "isAvailable": True, "version": version,
            "bundlePath": f"/RT/{name}.simruntime"}


def dev(udid, rtid, name="iPhone 16 Pro"):
    return {"udid": udid, "name": name, "isAvailable": True,
            "runtimeIdentifier": rtid, "state": "Shutdown"}


def main():
    print("== 1. 有 < 18.4 的 runtime 时优先它（bug 293831 不存在）==")
    res = run_choice(
        {"runtimes": [rt("IOS-18-5", "iOS 18.5", "18.5"), rt("IOS-18-2", "iOS 18.2", "18.2")]},
        {"devices": {"IOS-18-5": [dev("UDID-185", "IOS-18-5")],
                     "IOS-18-2": [dev("UDID-182", "IOS-18-2")]}})
    check(res.returncode == 0, f"退出码 0（实际 {res.returncode}）")
    check("UDID=UDID-182" in res.stdout, "选中 18.2 的 UDID")
    check("DYLD_FALLBACK_SWIFT=/RT/iOS 18.2.simruntime/Contents/Resources/RuntimeRoot"
          "/System/Cryptexes/OS/usr/lib/swift" in res.stdout, "fallback 路径拼对")

    print("== 2. 只有 ≥18.4 时退回最高版本，仍给出 fallback（不静默失败）==")
    res = run_choice(
        {"runtimes": [rt("IOS-18-5", "iOS 18.5", "18.5"), rt("IOS-18-4", "iOS 18.4", "18.4")]},
        {"devices": {"IOS-18-5": [dev("UDID-185", "IOS-18-5")],
                     "IOS-18-4": [dev("UDID-184", "IOS-18-4")]}})
    check(res.returncode == 0, "退出码 0")
    check("UDID=UDID-185" in res.stdout, "选中最高版本 18.5")

    print("== 3. 没有 iPhone 16* / runtime 不可用 → 非 0（不许假绿）==")
    res = run_choice(
        {"runtimes": [rt("IOS-18-5", "iOS 18.5", "18.5")]},
        {"devices": {"IOS-18-5": [dev("UDID-X", "IOS-18-5", name="iPhone SE (3rd generation)")]}})
    check(res.returncode != 0, "挑不到时非 0 退出")
    check("选模拟器失败" in res.stderr, "错误说清原因")

    print("== 4. xctestrun 注入：两种格式都生效，找不到靶时非 0 ==")
    patch = os.path.join(ROOT, "scripts", "patch_xctestrun_env.py")
    with tempfile.TemporaryDirectory() as tmp:
        for tag, payload in [
            ("legacy", {"neoxCoreTests": {"TestHostPath": "a/neox.app",
                                          "TestBundlePath": "a/t.xctest"}}),
            ("nested", {"TestConfigurations": [{"Name": "c", "TestTargets": [
                {"TestHostPath": "b/neox.app", "TestBundlePath": "b/t.xctest"}]}]}),
        ]:
            p = os.path.join(tmp, f"{tag}.xctestrun")
            import plistlib
            plistlib.dump(payload, open(p, "wb"))
            res = subprocess.run([sys.executable, patch, p,
                                  "DYLD_FALLBACK_LIBRARY_PATH=/fb"],
                                 capture_output=True, text=True)
            check(res.returncode == 0, f"{tag} 格式注入成功")
            data = plistlib.load(open(p, "rb"))
            check("/fb" in json.dumps(data), f"{tag} 环境变量已落盘")

        empty = os.path.join(tmp, "empty.xctestrun")
        import plistlib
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
