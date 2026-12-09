#!/usr/bin/env python3
"""scripts/device_drive.py 的判据：用假 MCP 服务端把「驱动逻辑」在没真机的机器上验一遍。

验的是吸收来的三条硬规矩有没有真的落地：
  1. delivery != sent 时不许重试（会点两次），必须先截图看画面；
  2. 等元素用 wait_for，不用 sleep 猜；
  3. 冒烟路径里用的标识符必须在清单真源里（清单还得递归扫到 Features/ 子目录）。
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts/device_drive.py"
FAKE = ROOT / "scripts/fake_mcp_server.py"


def run_driver(scenario: str, *extra: str) -> tuple[int, str, list[dict]]:
    """以假服务端当 binary 跑一遍 device_drive.py --run，返回 (rc, 输出, 调用日志)。"""
    with tempfile.TemporaryDirectory() as tmp:
        log_path = Path(tmp) / "calls.jsonl"
        wrapper = Path(tmp) / "fake-iphone-control"
        # 可执行文件：忽略 "mcp" 参数，转交假服务端
        wrapper.write_text(f'#!/bin/sh\nexec "{sys.executable}" "{FAKE}"\n')
        wrapper.chmod(0o755)
        env = dict(os.environ,
                   FAKE_MCP_SCENARIO=scenario,
                   FAKE_MCP_LOG=str(log_path),
                   IPHONE_CONTROL_BIN=str(wrapper))
        finished = subprocess.run(
            [sys.executable, str(SCRIPT), "--run", "--binary", str(wrapper),
             "--report", str(Path(tmp) / "report"), *extra],
            capture_output=True, text=True, env=env, timeout=120)
        calls = [json.loads(line) for line in log_path.read_text().splitlines() if line] \
            if log_path.exists() else []
        return finished.returncode, finished.stdout + finished.stderr, calls


class DeviceDriveTests(unittest.TestCase):
    def test_happy_path_taps_every_step(self) -> None:
        code, out, calls = run_driver("happy")
        self.assertEqual(code, 0, out)
        taps = [c["arguments"].get("id") for c in calls if c["tool"] == "iphone_tap_element"]
        self.assertEqual(taps, ["douyin.tab.messages", "douyin.tab.mine",
                                "douyin.mine.features", "feature.precache",
                                "douyin.tab.recommend"])
        # 每一步都先等后动：wait_for 次数不少于带期望的步骤数
        waits = [c for c in calls if c["tool"] == "iphone_wait_for"]
        self.assertGreaterEqual(len(waits), 4)
        self.assertIn("冒烟结束", out)

    def test_wait_timeout_stops_and_screenshots(self) -> None:
        code, out, calls = run_driver("wait_timeout")
        self.assertEqual(code, 1, out)
        tools = [c["tool"] for c in calls]
        self.assertIn("iphone_screenshot", tools)
        self.assertIn("等不到", out)
        # 等不到就别再往下点了：点过「信息」「我」两步，进功能中心那步必须没发生
        taps = [c["arguments"].get("id") for c in calls if c["tool"] == "iphone_tap_element"]
        self.assertEqual(taps, ["douyin.tab.messages", "douyin.tab.mine"])

    def test_delivery_unknown_never_retries(self) -> None:
        """delivery=unknown 表示「可能已经生效」——重试就是点两下。只许截图后停。"""
        code, out, calls = run_driver("delivery_unknown")
        self.assertEqual(code, 1, out)
        taps = [c for c in calls if c["tool"] == "iphone_tap_element"]
        self.assertEqual(len(taps), 1, "delivery 不确定时不许重试")
        self.assertIn("delivery=unknown", out)
        self.assertIn("iphone_screenshot", [c["tool"] for c in calls])

    def test_delivery_not_sent_also_stops(self) -> None:
        code, out, calls = run_driver("delivery_not_sent")
        self.assertEqual(code, 1, out)
        self.assertEqual(len([c for c in calls if c["tool"] == "iphone_tap_element"]), 1)

    def test_tool_error_stops(self) -> None:
        code, out, calls = run_driver("tool_error")
        self.assertEqual(code, 1, out)
        self.assertIn("工具报错", out)

    def test_ids_come_from_inventory(self) -> None:
        """清单必须递归扫到 neox/Features/，否则冒烟路径里的 feature.* 全是空中楼阁。"""
        finished = subprocess.run([sys.executable, str(SCRIPT), "--ids"],
                                  capture_output=True, text=True, timeout=180)
        self.assertEqual(finished.returncode, 0, finished.stderr)
        ids = set(finished.stdout.split())
        for ident in ("douyin.tab.recommend", "douyin.tab.messages", "douyin.tab.mine",
                      "douyin.mine.features", "feature.center", "feature.precache"):
            self.assertIn(ident, ids)
        self.assertTrue(any(i.startswith("feature.") and i != "feature.center" for i in ids),
                        "功能中心的行 id 没进来 —— 清单没递归扫子目录")

    def test_unknown_only_step_is_refused(self) -> None:
        code, out, _ = run_driver("happy", "--only", "不存在的步骤")
        self.assertEqual(code, 2, out)


if __name__ == "__main__":
    unittest.main(verbosity=2)
