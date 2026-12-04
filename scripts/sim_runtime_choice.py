#!/usr/bin/env python3
"""挑一个能跑测试的模拟器，并算出 WebKit bug 293831 需要的 dyld fallback 路径。

输出两行 `KEY=VALUE`，供 workflow 直接写进 $GITHUB_ENV：

    UDID=<device udid>
    DYLD_FALLBACK_SWIFT=<.../System/Cryptexes/OS/usr/lib/swift>

挑法（有理由，不是随便取第一个）：
1. 只要可用（isAvailable）的 iOS runtime，且存在 iPhone 16* 设备；
2. 优先版本 **< 18.4** 的 runtime —— 那条线上 libswiftWebKit.dylib 还在，
   根本不需要 fallback（少一层变量）；没有才退回最高版本；
3. 同分时取版本号最高的。

fallback 路径 = `<runtimeRoot>/System/Cryptexes/OS/usr/lib/swift`
（WebKit bug 293831 的官方 workaround；18.5 runtime 缺这个 dylib）。

本地无 iOS SDK 也能测：用 NEOX_RUNTIMES_JSON / NEOX_DEVICES_JSON 指向样例 JSON。
"""
import json
import os
import subprocess
import sys

BUG_FREE_CEILING = (18, 4)  # < 18.4 没有这个 bug


def _load(env_key, args):
    path = os.environ.get(env_key)
    if path:
        with open(path, encoding="utf-8") as fh:
            return json.load(fh)
    out = subprocess.run(["xcrun", "simctl", "list"] + args + ["-j"],
                         capture_output=True, text=True, check=True).stdout
    return json.loads(out)


def _ver(name):
    """'iOS 18.5' / 'com.apple.CoreSimulator.SimRuntime.iOS-18-5' → (18, 5)"""
    digits = []
    for tok in name.replace("-", ".").split("."):
        num = "".join(ch for ch in tok if ch.isdigit())
        if num:
            digits.append(int(num))
    return tuple(digits[:2]) if digits else (0, 0)


def pick(runtimes, devices):
    """返回 (udid, runtime_root, (major, minor))；挑不到就抛 LookupError。"""
    by_id = {}
    for rt in runtimes.get("runtimes", []):
        if not rt.get("isAvailable") or rt.get("platform") != "iOS":
            continue
        by_id[rt["identifier"]] = rt

    cands = []
    # ⚠ simctl 的 devices 字典**用 runtime identifier 作 key**，设备本身没有
    # runtimeIdentifier 字段（按字段查会一条都匹配不到 —— CI 上踩过）。
    for rt_id, devs in devices.get("devices", {}).items():
        for d in devs:
            if not d.get("isAvailable") or not d.get("name", "").startswith("iPhone 16"):
                continue
            rt = by_id.get(d.get("runtimeIdentifier") or rt_id)
            if not rt:
                continue
            root = rt.get("runtimeRoot")
            if not root:
                root = os.path.join(rt.get("bundlePath", ""),
                                    "Contents", "Resources", "RuntimeRoot")
            cands.append((_ver(rt.get("name", "")), d["udid"], root))

    if not cands:
        raise LookupError("没有可用的 iPhone 16* 模拟器设备（runtime 缺失或未安装）")

    safe = [c for c in cands if c[0] < BUG_FREE_CEILING]
    pool = safe or cands
    pool.sort(key=lambda c: c[0], reverse=True)
    return pool[0]


def main(argv):
    try:
        ver, udid, root = pick(_load("NEOX_RUNTIMES_JSON", ["runtimes"]),
                               _load("NEOX_DEVICES_JSON", ["devices", "available"]))
    except (LookupError, subprocess.CalledProcessError, json.JSONDecodeError) as exc:
        print(f"❌ 选模拟器失败：{exc}", file=sys.stderr)
        return 1
    print(f"UDID={udid}")
    print(f"DYLD_FALLBACK_SWIFT={os.path.join(root, 'System/Cryptexes/OS/usr/lib/swift')}")
    print(f"# 选中 iOS {ver[0]}.{ver[1]}"
          f"{'（安全线，< 18.4）' if ver < BUG_FREE_CEILING else '（≥18.4，靠 fallback 兜）'}",
          file=sys.stderr)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
