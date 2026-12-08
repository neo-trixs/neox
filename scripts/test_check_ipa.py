#!/usr/bin/env python3
"""check_ipa.py 的自测：出厂检查自己坏了，等于把「装不上的包」放行。

做法：造几个最小的假 IPA（zip + Payload/x.app/Info.plist + 假可执行文件），
逐个断言检查器**必须**报出来：
  1. 正常的假包 → 通过（除了体积/架构这类，用最小替身绕过）
  2. 少了 media_feed.json → 必须红
  3. 带了 _CodeSignature → 必须红
  4. 最低系统版本不是 16.0 → 必须红
  5. UIBackgroundModes 缺 audio → 必须红
  6. 归档损坏（截断） → 必须红

注意：可执行文件用真的 `/usr/bin/true` 复制一份当替身（arm64 Mach-O），
这样 lipo 检查是真实的；体积检查用 <5MB 的阈值不会被触发（假包本来就小）。
"""

from __future__ import annotations

import json
import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CHECKER = ROOT / "scripts/check_ipa.py"
problems: list[str] = []

GOOD_INFO = {
    "CFBundleIdentifier": "test.fake.app",
    "CFBundleExecutable": "app",
    "CFBundleShortVersionString": "1.0",
    "CFBundleVersion": "1",
    "MinimumOSVersion": "16.0",
    "DTPlatformName": "iphoneos",
    "UIBackgroundModes": ["audio"],
    "UIFileSharingEnabled": True,
    "LSSupportsOpeningDocumentsInPlace": True,
    "UIRequiredDeviceCapabilities": ["arm64"],
}


def make_ipa(directory: Path, name: str, info: dict, extra: list[str] = (),
             resources: list[str] = ("media_feed.json",), truncate: bool = False) -> Path:
    """拼一个最小 IPA：Payload/app.app/{Info.plist,app,资源…}。"""
    root = directory / name
    app = root / "Payload" / "app.app"
    app.mkdir(parents=True)
    (app / "Info.plist").write_bytes(plistlib.dumps(info))
    # 真的单切片 Mach-O：macOS 系统二进制都是 arm64e（不是 arm64），检查器两个都认
    # 直接拷会导致「混进非真机切片」（fat 里还有 x86_64）—— 这里先 thin
    fat = directory / "true_fat"
    if not fat.exists():
        shutil.copy("/usr/bin/true", fat)
    subprocess.run(["lipo", str(fat), "-thin", "arm64e", "-output", str(app / "app")], check=True)
    # 用随机字节填充：全 0 会被 zip 压到几十 KB，体积检查照样会报「不像完整 App」
    (app / "padding.bin").write_bytes(os.urandom(6_000_000))
    for resource in resources:
        (app / resource).write_text("{}")
    for entry in extra:
        path = app / entry
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text("x")
    archive = directory / f"{name}.ipa"
    with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as zf:
        for path in sorted(app.rglob("*")):
            zf.write(path, path.relative_to(root))
    if truncate:
        data = archive.read_bytes()
        archive.write_bytes(data[: len(data) // 2])
    return archive


def run_checker(ipa: Path) -> tuple[int, str]:
    done = subprocess.run([sys.executable, str(CHECKER), str(ipa)],
                          capture_output=True, text=True)
    return done.returncode, (done.stdout + done.stderr)


def expect_pass(name: str, code: int, output: str) -> None:
    if code != 0:
        problems.append(f"{name} 应该通过但报错了：{output.strip().splitlines()[-1][:120]}")


def expect_fail(name: str, code: int, output: str, keyword: str) -> None:
    if code == 0:
        problems.append(f"{name} 应该被判红，但检查器放过了")
    elif keyword not in output:
        problems.append(f"{name} 报错文案里没提到 {keyword}：{output.strip()[:120]}")


def main() -> int:
    if not CHECKER.exists():
        print("缺 scripts/check_ipa.py")
        return 2
    with tempfile.TemporaryDirectory() as tmp:
        directory = Path(tmp)

        good = make_ipa(directory, "good", GOOD_INFO)
        expect_pass("正常包", *run_checker(good))

        no_media = make_ipa(directory, "no_media", GOOD_INFO, resources=())
        expect_fail("缺 media_feed.json", *run_checker(no_media), "media_feed.json")

        signed = make_ipa(directory, "signed", GOOD_INFO, extra=["_CodeSignature/CodeResources"])
        expect_fail("带 _CodeSignature", *run_checker(signed), "_CodeSignature")

        profile = make_ipa(directory, "profile", GOOD_INFO, extra=["embedded.mobileprovision"])
        expect_fail("带 embedded.mobileprovision", *run_checker(profile), "embedded.mobileprovision")

        old_os = make_ipa(directory, "old_os", {**GOOD_INFO, "MinimumOSVersion": "15.0"})
        expect_fail("最低系统 15.0", *run_checker(old_os), "16.0")

        no_audio = make_ipa(directory, "no_audio", {**GOOD_INFO, "UIBackgroundModes": []})
        expect_fail("缺后台音频", *run_checker(no_audio), "audio")

        simulator = make_ipa(directory, "sim", {**GOOD_INFO, "DTPlatformName": "iphonesimulator"})
        expect_fail("模拟器包", *run_checker(simulator), "真机包")

        no_share = make_ipa(directory, "no_share",
                            {k: v for k, v in GOOD_INFO.items() if k != "UIFileSharingEnabled"})
        expect_fail("缺文件共享", *run_checker(no_share), "UIFileSharingEnabled")

        broken = make_ipa(directory, "broken", GOOD_INFO, truncate=True)
        expect_fail("截断的归档", *run_checker(broken), "损坏")

    if problems:
        print(f"check_ipa 自测：{len(problems)} 个问题")
        for problem in problems:
            print("  ✗ " + problem)
        return 1

    print("check_ipa 自测：9 项全过（正常包通过，8 种坏包都被点名）")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
