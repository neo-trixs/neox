#!/usr/bin/env python3
"""在真机上跑 neox 的冒烟路径（吸收自 Derrors/iphone-control 的架构，见
docs/device-automation.md）。

为什么不走 XCUITest：
  - 本机没有 Xcode/iOS SDK，模拟器上的 XCUITest 又点不到顶栏频道页签；
  - iphone-control 用「守护进程独占设备 + MCP 薄客户端」，无需 Xcode、无需越狱，
    iOS 27+ 走系统无障碍 + HID，iOS 17–26 走 WebDriverAgent。

用法（都已可空转，--plan 不需要真机）：
    python3 scripts/device_drive.py --plan            # 打印将要发的每一步
    python3 scripts/device_drive.py --ids             # 打印展开后的运行时标识符
    python3 scripts/device_drive.py --run             # 真的驱动一台连着的手機
    python3 scripts/device_drive.py --run --install ~/Downloads/neox-unsigned.ipa
    python3 scripts/device_drive.py --run --only mine # 只跑到「我」页

设计上吸收的三条，都是那个项目的硬经验：
  1. **先看再动**：动作前先 wait_for 目标出现，不用 sleep 猜时间。
  2. **相信 delivery**：工具回报 delivery != sent 说明输入可能没送到，此时不许重试，
     先截图看清楚，否则会「点两次」。
  3. **不盲信读树**：iphone_list_elements 报 incomplete 时，缺的元素不等于不存在。

标识符（a11y id）只有一份真源：scripts/uitest_inventory.py 扫出来的清单 + 两处插值
（底部页签、功能中心行）。清单里没有的 id，这里直接拒绝，避免脚本悄悄跑在一个不存在的
元素上。
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BUNDLE_ID = "me.rrmm.neox"
APP_NAME = "neox"

# 冒烟路径：每一步 = (说明, 工具, 参数, 期望出现的标识符或 None)
STEPS = [
    ("看设备就绪", "iphone_status", {}, None),
    ("拉起 App", "iphone_launch_app", {"app": BUNDLE_ID}, "douyin.tab.recommend"),
    ("切到「信息」", "iphone_tap_element", {"id": "douyin.tab.messages"}, "douyin.tab.messages"),
    ("切到「我」", "iphone_tap_element", {"id": "douyin.tab.mine"}, "douyin.mine.features"),
    ("进功能中心", "iphone_tap_element", {"id": "douyin.mine.features"}, "feature.center"),
    ("拨一个可自由选择的开关", "iphone_tap_element", {"id": "feature.autoplay"}, None),
    ("回「推荐」页", "iphone_tap_element", {"id": "douyin.tab.recommend"}, "douyin.tab.recommend"),
]

SMOKE_IDS = ["douyin.tab.recommend", "douyin.tab.messages", "douyin.tab.mine",
             "douyin.mine.features", "feature.center", "feature.autoplay"]


# ---------------------------------------------------------------- 标识符真源
def inventory_ids() -> set[str]:
    """跑一遍清单脚本，拿字面量标识符（那个脚本只往文件写 JSON）。"""
    with tempfile.TemporaryDirectory() as tmp:
        path = Path(tmp) / "ids.json"
        out = subprocess.run([sys.executable, str(ROOT / "scripts/uitest_inventory.py"),
                              "--json", str(path)], capture_output=True, text=True)
        if out.returncode != 0 or not path.exists():
            raise RuntimeError("uitest_inventory.py 跑不动：" + (out.stderr or out.stdout).strip()[:300])
        items = json.loads(path.read_text())
    return {item["id"] for item in items}


def expand_interpolated() -> set[str]:
    """两处插值 id 展开成运行时字符串（页签 / 功能中心行）。"""
    out: set[str] = set()
    tabs = (ROOT / "neox/DYBottomTab.swift").read_text()
    enum = tabs[tabs.index("enum DYRootTab"):]
    # 只取一行：case recommend, messages, mine（后面的 switch 里也有 case，别被吃掉）
    declaration = re.search(r"^\s*case ([\w\s,]+)$", enum, re.M)
    cases = declaration.group(1)
    for case in [c.strip() for c in cases.split(",") if c.strip()]:
        out.add(f"douyin.tab.{case}")
    catalog = (ROOT / "neox/Features/DYFeature.swift").read_text()
    for feature_id in re.findall(r'DYFeature\(id: "([^"]+)"', catalog):
        out.add(f"feature.{feature_id}")
    return out


def runtime_ids() -> set[str]:
    return inventory_ids() | expand_interpolated()


# ---------------------------------------------------------------- MCP 客户端
class MCPError(RuntimeError):
    pass


class MCPClient:
    """iphone-control 的 stdio MCP 客户端（JSON-RPC 2.0，一行一条）。"""

    def __init__(self, binary: str, extra_env: dict | None = None):
        env = dict(os.environ)
        env.setdefault("IPHONE_CONTROL_DEV_TOOLS", "1")  # 需要 iphone_install_app / app_logs
        if extra_env:
            env.update(extra_env)
        self.proc = subprocess.Popen(
            [binary, "mcp"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, text=True, bufsize=1, env=env,
        )
        self.next_id = 0
        self.tools: list[str] = []

    # -- 传输
    def _send(self, payload: dict) -> None:
        self.proc.stdin.write(json.dumps(payload) + "\n")
        self.proc.stdin.flush()

    def _read(self, want_id: int, timeout: float = 90.0) -> dict:
        deadline = time.time() + timeout
        while time.time() < deadline:
            line = self.proc.stdout.readline()
            if not line:
                err = self.proc.stderr.read()[-400:] if self.proc.stderr else ""
                raise MCPError("MCP 服务端退出：" + err.strip())
            line = line.strip()
            if not line:
                continue
            try:
                message = json.loads(line)
            except json.JSONDecodeError:
                continue
            if message.get("id") == want_id:
                if "error" in message:
                    raise MCPError(str(message["error"]))
                return message.get("result", {})
            # 通知（进度/日志）忽略
        raise MCPError(f"等 id={want_id} 的响应超时")

    def request(self, method: str, params: dict | None = None) -> dict:
        self.next_id += 1
        self._send({"jsonrpc": "2.0", "id": self.next_id, "method": method,
                    "params": params or {}})
        return self._read(self.next_id)

    def notify(self, method: str, params: dict | None = None) -> None:
        self._send({"jsonrpc": "2.0", "method": method, "params": params or {}})

    # -- 协议
    def handshake(self) -> list[str]:
        self.request("initialize", {"protocolVersion": "2024-11-05", "capabilities": {},
                                    "clientInfo": {"name": "neox-device-drive", "version": "1"}})
        self.notify("notifications/initialized")
        listed = self.request("tools/list")
        self.tools = [tool["name"] for tool in listed.get("tools", [])]
        return self.tools

    def call(self, name: str, arguments: dict) -> dict:
        """返回 {text, structured, is_error, delivery}。"""
        result = self.request("tools/call", {"name": name, "arguments": arguments})
        text = ""
        for block in result.get("content", []):
            if block.get("type") == "text":
                text += block.get("text", "")
        structured = result.get("structuredContent") or {}
        return {
            "text": text,
            "structured": structured,
            "is_error": bool(result.get("isError")),
            "delivery": structured.get("delivery"),
            "incomplete": bool(structured.get("incomplete")),
        }

    def close(self) -> None:
        try:
            self.proc.stdin.close()
            self.proc.wait(timeout=10)
        except Exception:
            self.proc.kill()


# ---------------------------------------------------------------- 运行
def run_steps(client: MCPClient, only: str | None, report_dir: Path) -> int:
    steps = STEPS
    if only:
        index = next((i for i, s in enumerate(STEPS) if only in s[0]), None)
        if index is None:
            print(f"没有名字里带「{only}」的步骤")
            return 2
        steps = STEPS[: index + 1]

    failures = 0
    for number, (label, tool, args, expect) in enumerate(steps, 1):
        print(f"[{number}/{len(steps)}] {label}  ({tool})")
        try:
            result = client.call(tool, args)
        except MCPError as error:
            print(f"    ✗ 调用失败：{error}")
            return 1

        # 吸收来的规矩 1：先看 delivery，再看 is_error。
        # 工具可以既报错又带 delivery —— unknown 意味着「可能已经生效」，重试就是点两下。
        delivery = result["delivery"]
        if delivery in ("not_sent", "unknown"):
            meaning = "可能已经生效" if delivery == "unknown" else "没送到"
            print(f"    ✗ delivery={delivery}：{meaning}，先看画面再决定要不要重试（这里不重试）")
            print(f"    已截图：{capture(client, report_dir, f'delivery{number}')}")
            return 1

        if result["is_error"]:
            print(f"    ✗ 工具报错：{result['text'][:300]}")
            failures += 1
            print(f"    已截图：{capture(client, report_dir, f'fail{number}')}")
            return 1

        # 吸收来的规矩 2：不 sleep 猜时间，让 wait_for 说出现了没有
        if expect:
            waited = client.call("iphone_wait_for", {"id": expect, "timeout": 8})
            if waited["is_error"] or not appears(waited):
                print(f"    ✗ 等不到 {expect}（{waited['text'][:200]}）")
                print(f"    已截图：{capture(client, report_dir, f'missing{number}')}")
                return 1
            print(f"    ✓ {expect} 出现")

        # 吸收来的规矩 3：读树报 incomplete 时，缺的元素不等于不存在
        if result["incomplete"]:
            print("    ! 读树不完整（incomplete）：别把「没看到」当「不存在」")

    print(f"冒烟结束：{len(steps)} 步，失败 {failures}")
    return 0 if failures == 0 else 1


def appears(result: dict) -> bool:
    """wait_for 的结果：structured 里有 matched/found 字段就算到。"""
    structured = result["structured"]
    for key in ("found", "matched", "appeared", "ok"):
        if key in structured:
            return bool(structured[key])
    text = result["text"].lower()
    return not any(word in text for word in ("not found", "没找到", "timed out", "超时"))


def capture(client: MCPClient, report_dir: Path, name: str) -> str:
    report_dir.mkdir(parents=True, exist_ok=True)
    result = client.call("iphone_screenshot", {})
    path = report_dir / f"{name}.txt"
    path.write_text(json.dumps(result["structured"], ensure_ascii=False)[:4000] + "\n" + result["text"][:4000])
    return str(path)


def plan(ids: set[str]) -> int:
    print(f"标识符真源：{len(ids)} 个运行时 id（清单 + 两处插值展开）")
    for ident in SMOKE_IDS:
        mark = "✓" if ident in ids else "✗"
        print(f"  {mark} {ident}")
    print(f"\n二进制：{shutil.which('iphone-control') or '（未安装，--plan 仍可看计划）'}")
    print("\n将执行的步骤：")
    for number, (label, tool, args, expect) in enumerate(STEPS, 1):
        print(f"  {number}. {label}: {tool}({json.dumps(args, ensure_ascii=False)})"
              + (f" → 等 {expect}" if expect else ""))
    return 0


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="在真机上驱动 neox（吸收自 iphone-control）")
    parser.add_argument("--plan", action="store_true", help="只打印计划（默认）")
    parser.add_argument("--ids", action="store_true", help="打印展开后的运行时标识符")
    parser.add_argument("--run", action="store_true", help="真的驱动设备")
    parser.add_argument("--install", metavar="IPA", help="先用 iphone_install_app 装这个包")
    parser.add_argument("--only", metavar="TEXT", help="只跑到步骤名里含 TEXT 的那一步")
    parser.add_argument("--binary", default=os.environ.get("IPHONE_CONTROL_BIN", "iphone-control"))
    parser.add_argument("--report", default=None, help="报告目录，默认 reports/device-<时间戳>")
    parser.add_argument("--ids-json", default=str(ROOT / "config/device-runtime-ids.json"))
    args = parser.parse_args(argv)

    ids = runtime_ids()
    Path(args.ids_json).write_text(json.dumps(sorted(ids), ensure_ascii=False, indent=2) + "\n")

    if args.ids:
        for ident in sorted(ids):
            print(ident)
        return 0

    missing = [ident for ident in SMOKE_IDS if ident not in ids]
    if missing:
        print("冒烟路径用了清单里不存在的标识符：" + ", ".join(missing))
        return 2

    if not args.run:
        return plan(ids)

    binary = shutil.which(args.binary) or (args.binary if Path(args.binary).exists() else None)
    if not binary:
        print("没找到 iphone-control（先按 docs/device-automation.md 装一个，或设 IPHONE_CONTROL_BIN）")
        return 2

    report_dir = Path(args.report or f"reports/device-{time.strftime('%Y%m%d-%H%M%S')}")
    client = MCPClient(binary)
    try:
        tools = client.handshake()
        print(f"工具 {len(tools)} 个：{', '.join(tools[:6])}…")
        if args.install:
            print(f"装包：{args.install}")
            installed = client.call("iphone_install_app", {"path": str(Path(args.install).expanduser())})
            if installed["is_error"]:
                print("  ✗ 装包失败：" + installed["text"][:300])
                return 1
            print("  ✓ 已装")
        return run_steps(client, args.only, report_dir)
    finally:
        client.close()


if __name__ == "__main__":
    sys.exit(main())
