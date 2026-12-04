#!/usr/bin/env python3
"""给 .xctestrun 里的每个测试靶注入环境变量。

为什么需要：WebKit bug 293831（2025-05-30，已修在 WebKit main）——
部署目标 ≤ iOS 18.3 且用了 `NS_REFINED_FOR_SWIFT` 的 WebKit API（本仓大量
WKWebView 桥接）的 App，在 iOS 18.5 模拟器上 dyld 必炸：

    Library not loaded: /usr/lib/swift/libswiftWebKit.dylib
    Referenced from: neox.app/neox.debug.dylib

官方给的唯一「不抬部署目标」的解法是在启动环境里指一条 fallback 路径
（`<runtime>/Contents/Resources/RuntimeRoot/System/Cryptexes/OS/usr/lib/swift`）。
xcodebuild test-without-building 没有命令行开关能传环境变量，只能改 .xctestrun。

用法：
    patch_xctestrun_env.py <file.xctestrun> DYLD_FALLBACK_LIBRARY_PATH=<dir> [KEY=VAL ...]

做的是「递归找到所有带 TestHostPath/TestBundlePath 的字典，写入 EnvironmentVariables」，
因此 Xcode 16 的 TestConfigurations/TestTargets 嵌套格式和旧的平铺格式都吃得下。
找不到任何测试靶时 **非 0 退出**：静默成功会让 CI 又回到「一条用例都没跑却绿」。
"""
import plistlib
import sys


def walk(node, key, val, hits):
    if isinstance(node, dict):
        if "TestHostPath" in node or "TestBundlePath" in node:
            env = node.setdefault("EnvironmentVariables", {})
            if not isinstance(env, dict):
                env = {}
                node["EnvironmentVariables"] = env
            env[key] = val
            hits.append(node.get("TestBundlePath") or node.get("TestHostPath"))
        for child in node.values():
            walk(child, key, val, hits)
    elif isinstance(node, list):
        for child in node:
            walk(child, key, val, hits)


def main(argv):
    if len(argv) < 3:
        print(__doc__.strip().splitlines()[-1], file=sys.stderr)
        return 2
    path, *pairs = argv[1:]
    with open(path, "rb") as fh:
        data = plistlib.load(fh)

    total = 0
    for pair in pairs:
        key, _, val = pair.partition("=")
        if not key or not val:
            print(f"❌ 参数不是 KEY=VALUE：{pair}", file=sys.stderr)
            return 2
        hits: list = []
        walk(data, key, val, hits)
        total = len(hits)
        print(f"   {key} 写入 {total} 个测试靶")
        for h in hits:
            print(f"     - {h}")

    if total == 0:
        print("❌ 没有找到任何测试靶（TestHostPath/TestBundlePath）；"
              "xctestrun 格式变了或测试靶没编出来，拒绝静默成功", file=sys.stderr)
        return 1

    with open(path, "wb") as fh:
        plistlib.dump(data, fh)
    print(f"✓ 已写回 {path}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
