#!/usr/bin/env python3
"""假的 iphone-control MCP 服务端：只为实现 scripts/test_device_drive.py 能在没有真机、
没装 iphone-control 的机器上验证「驱动逻辑」本身（握手 / 等待 / delivery / 报错路径）。

它按 FAKE_MCP_SCENARIO 演不同剧情，并把收到的每个调用追加到 FAKE_MCP_LOG（一行一个 JSON），
测试据此断言「有没有重试」「有没有截图」。

不是产品代码，别拿它去连真设备。
"""

from __future__ import annotations

import json
import os
import sys

SCENARIO = os.environ.get("FAKE_MCP_SCENARIO", "happy")
LOG = os.environ.get("FAKE_MCP_LOG")

TOOLS = [
    {"name": "iphone_status"},
    {"name": "iphone_screenshot"},
    {"name": "iphone_list_elements"},
    {"name": "iphone_wait_for"},
    {"name": "iphone_tap_element"},
    {"name": "iphone_launch_app"},
    {"name": "iphone_install_app"},
]


def log(entry: dict) -> None:
    if LOG:
        with open(LOG, "a") as handle:
            handle.write(json.dumps(entry, ensure_ascii=False) + "\n")


def reply(message_id, result=None, error=None) -> None:
    payload = {"jsonrpc": "2.0", "id": message_id}
    if error is not None:
        payload["error"] = error
    else:
        payload["result"] = result
    sys.stdout.write(json.dumps(payload, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def text_result(text: str, structured: dict, is_error: bool = False) -> dict:
    return {
        "content": [{"type": "text", "text": text}],
        "structuredContent": structured,
        "isError": is_error,
    }


def handle_call(name: str, arguments: dict) -> dict:
    log({"tool": name, "arguments": arguments, "scenario": SCENARIO})

    if name == "iphone_status":
        return text_result("Ready (native control), iPhone 15 Pro, 430×932", {"ready": True})

    if name == "iphone_screenshot":
        return text_result("[screenshot 430x932]", {"width": 430, "height": 932})

    if name == "iphone_wait_for":
        ident = arguments.get("id", "")
        if SCENARIO == "wait_timeout" and ident == "douyin.mine.features":
            return text_result(f"timed out waiting for {ident}", {"found": False})
        return text_result(f"{ident} appeared", {"found": True, "id": ident})

    if name == "iphone_tap_element":
        if SCENARIO == "delivery_unknown":
            return text_result("input may already have taken effect",
                               {"delivery": "unknown"}, is_error=True)
        if SCENARIO == "delivery_not_sent":
            return text_result("input was not sent", {"delivery": "not_sent"}, is_error=True)
        if SCENARIO == "tool_error":
            return text_result("element not found", {}, is_error=True)
        return text_result("tapped", {"delivery": "sent"})

    if name == "iphone_launch_app":
        return text_result("launched", {"delivery": "sent"})

    if name == "iphone_install_app":
        return text_result("installed", {"installed": True})

    return text_result("unknown tool", {}, is_error=True)


def main() -> int:
    for line in sys.stdin:
        line = line.strip()
        if not line:
            continue
        try:
            message = json.loads(line)
        except json.JSONDecodeError:
            continue
        method = message.get("method")
        message_id = message.get("id")
        if method == "initialize":
            reply(message_id, {"protocolVersion": "2024-11-05", "capabilities": {},
                               "serverInfo": {"name": "fake-iphone-control", "version": "0"}})
        elif method == "notifications/initialized":
            continue
        elif method == "tools/list":
            reply(message_id, {"tools": TOOLS})
        elif method == "tools/call":
            params = message.get("params") or {}
            result = handle_call(params.get("name", ""), params.get("arguments") or {})
            reply(message_id, result)
        elif message_id is not None:
            reply(message_id, error={"code": -32601, "message": "unknown method"})
    return 0


if __name__ == "__main__":
    sys.exit(main())
