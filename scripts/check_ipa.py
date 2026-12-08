#!/usr/bin/env python3
"""IPA 出厂检查：一个装不上的包，比一个没有包更糟。

为什么要有这一条：IPA 是本地编译不出来的（本机没有 iOS SDK），只能靠 CI。
所以「包对不对」这件事必须在 CI 里被机器检查，而不是靠某次人眼看了一眼
`du -sh`。历史上真踩过的坑都在这里：

  - 打成了模拟器包（DTPlatformName != iphoneos）⇒ 装上就闪退
  - 混进 x86_64 切片 ⇒ 真机加载失败
  - 带 _CodeSignature / embedded.mobileprovision ⇒ 未签名包反而装不上
  - 少了 media_feed.json ⇒ 打开「发现」是空的
  - 少了 UIBackgroundModes: audio ⇒ 后台播放静音

用法：
    python3 scripts/check_ipa.py <ipa 路径>
判据退出码：0 通过，1 有问题（CI 里直接让 ipa job 红）。
"""

from __future__ import annotations

import hashlib
import plistlib
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

REQUIRED_PLIST = {
    "CFBundleIdentifier": str,
    "CFBundleExecutable": str,
    "CFBundleShortVersionString": str,
    "CFBundleVersion": str,
    "MinimumOSVersion": str,
}
REQUIRED_RESOURCES = ["media_feed.json"]
FORBIDDEN_ENTRIES = ("_CodeSignature/", "embedded.mobileprovision", ".dSYM/", ".xcresult/")


def main(argv: list[str]) -> int:
    if len(argv) < 2:
        print("用法：check_ipa.py <ipa 路径>")
        return 2
    ipa = Path(argv[1])
    problems: list[str] = []

    if not ipa.exists():
        print(f"找不到 {ipa}")
        return 2
    size_mb = ipa.stat().st_size / 1_000_000
    if size_mb < 5:
        problems.append(f"体积只有 {size_mb:.1f}MB —— 不像一个完整 App")

    try:
        archive = zipfile.ZipFile(ipa)
    except zipfile.BadZipFile as error:
        print(f"IPA 检查：1 个问题（{ipa.name}）\n  ✗ 压缩包损坏或被截断：{error}")
        return 1
    with archive:
        names = archive.namelist()
        bad = archive.testzip()
        if bad is not None:
            problems.append(f"压缩包损坏：{bad}")

        for entry in FORBIDDEN_ENTRIES:
            hits = [n for n in names if entry in n]
            if hits:
                problems.append(f"不该出现：{hits[0]}（未签名包要干净，TrollStore/侧载才装得上）")

        # 只认 "Payload/xxx.app"；"Payload/" 目录本身对应空串，别把它算成一个 App
        apps = {n.split("/")[1] for n in names
                if n.startswith("Payload/") and len(n.split("/")) > 1 and n.split("/")[1]}
        if len(apps) != 1:
            problems.append(f"Payload 下应恰好一个 .app，实际：{sorted(apps)}")
            print("\n".join(f"  ✗ {p}" for p in problems))
            return 1
        app_name = apps.pop()

        info_path = f"Payload/{app_name}/Info.plist"
        if info_path not in names:
            problems.append("缺 Info.plist")
            info = {}
        else:
            info = plistlib.loads(archive.read(info_path))

        for key, kind in REQUIRED_PLIST.items():
            value = info.get(key)
            if not isinstance(value, kind) or not value:
                problems.append(f"Info.plist 缺 {key} 或类型不对")

        if info.get("DTPlatformName") not in (None, "iphoneos"):
            problems.append(f"不是真机包（DTPlatformName={info.get('DTPlatformName')}）")
        if info.get("MinimumOSVersion") and info["MinimumOSVersion"] != "16.0":
            problems.append(f"最低系统版本是 {info['MinimumOSVersion']}，工程约定 16.0")
        modes = info.get("UIBackgroundModes") or []
        if "audio" not in modes:
            problems.append("UIBackgroundModes 缺 audio —— 后台播放会静音")
        # 媒体源放在 Documents：这两个键缺一个，用户在「文件」里就找不到这个 App
        if not info.get("UIFileSharingEnabled"):
            problems.append("Info.plist 缺 UIFileSharingEnabled —— 用户无法把 media_feed.json 放进 Documents")
        if not info.get("LSSupportsOpeningDocumentsInPlace"):
            problems.append("Info.plist 缺 LSSupportsOpeningDocumentsInPlace")
        caps = info.get("UIRequiredDeviceCapabilities") or []
        if "arm64" not in caps:
            problems.append("UIRequiredDeviceCapabilities 缺 arm64")

        for resource in REQUIRED_RESOURCES:
            if f"Payload/{app_name}/{resource}" not in names:
                problems.append(f"缺资源 {resource}（「发现」会是空的）")

        executable = info.get("CFBundleExecutable")
        exe_path = f"Payload/{app_name}/{executable}"
        if executable and exe_path not in names:
            problems.append(f"缺可执行文件 {executable}")
        else:
            with tempfile.TemporaryDirectory() as tmp:
                archive.extract(exe_path, tmp)
                info_out = subprocess.run(["lipo", "-archs", str(Path(tmp) / exe_path)],
                                          capture_output=True, text=True).stdout.split()
                # 真机架构：arm64（A12 起）/ arm64e（A12X 及之后的指针认证）。
                # 打包脚本会把它们统一 thin 成 arm64，但这里两个都认，
                # 免得把「合法的真机切片」误判成模拟器包。
                device_archs = {"arm64", "arm64e"}
                if not device_archs & set(info_out):
                    problems.append(f"可执行文件没有真机切片（arm64/arm64e）：{info_out}")
                extra = [a for a in info_out if a not in device_archs]
                if extra:
                    problems.append(f"可执行文件混进了非真机切片 {extra}：{info_out}")

    digest = hashlib.sha256(ipa.read_bytes()).hexdigest()
    if problems:
        print(f"IPA 检查：{len(problems)} 个问题（{ipa.name}，{size_mb:.1f}MB）")
        for problem in problems:
            print("  ✗ " + problem)
        return 1

    print(f"IPA 检查通过：{ipa.name} · {size_mb:.1f}MB · "
          f"{info.get('CFBundleIdentifier')} {info.get('CFBundleShortVersionString')}"
          f"({info.get('CFBundleVersion')}) · 最低 iOS {info.get('MinimumOSVersion')} · "
          f"sha256 {digest[:12]}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv))
