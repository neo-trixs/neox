#!/usr/bin/env python3
"""编译关注直播的纯逻辑，覆盖去重、15 秒缓存、账号代际和取消。

Run: python3 scripts/test_follow_live_logic.py -v
不联网，也不启动模拟器。
"""
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "neox/FollowLiveLogicMain.swift"

import sys
sys.path.insert(0, str(ROOT / "scripts"))
import gate_support  # noqa: E402  —— 按符号找文件，别按老路径找
import swiftpm_fixture  # noqa: E402  —— 夹具改用真实构建产物（FollowLiveLogicMain 已 import NeoxCore）


class FollowLiveLogicTests(unittest.TestCase):
    def test_logic_suite(self):
        with tempfile.TemporaryDirectory(prefix="doudou-follow-logic-") as tmp:
            binary = Path(tmp) / "follow-logic"
            # 源码直接编进来：把 `import NeoxCore` 剥掉（同一个编译单元里不需要也不可用）
            stripped = Path(tmp) / "FollowLiveLogicMain.swift"
            stripped.write_text(SOURCE.read_text().replace("import NeoxCore\n", ""))
            completed = subprocess.run(
                ["swiftc", "-parse-as-library", "-D", "FOLLOW_LIVE_LOGIC_MAIN",
                 *swiftpm_fixture.sources(), str(stripped), "-o", str(binary)],
                check=False,
                capture_output=True,
                text=True,
            )
            if completed.returncode != 0:
                self.fail(completed.stdout + completed.stderr)
            ran = subprocess.run([str(binary)], check=False, capture_output=True, text=True)
        if ran.returncode != 0:
            self.fail(ran.stdout + ran.stderr)
        self.assertIn("DYFollowLiveLogicTests passed", ran.stdout)

    def test_cache_holds_metadata_only(self):
        # DYFollowMetadata / DYFollowMetadataCache 已搬进 Packages/NeoxCore；
        # 判据跟着符号走，而不是跟着旧路径红。
        source, text = gate_support.require_symbol(r"struct DYFollowMetadata\b")
        meta = gate_support.block(text, "struct DYFollowMetadata", "struct DYFollowMetadataCache")
        self.assertNotIn("hls", meta)
        self.assertNotIn("flv", meta)
        self.assertNotIn("cookie", meta.lower())


if __name__ == "__main__":
    unittest.main()
