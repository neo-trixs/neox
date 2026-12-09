#!/usr/bin/env python3
"""实测数据源：**真的发请求**，取不到就把证据写成失败，不猜。

为什么要这个文件而不是"我觉得它能用"：`DYSourcePolicy.live` 里的每个源都会直接进
用户的「发现」页。一个加载不出来的源比没有这个源更糟 —— 用户点进去等到超时才明白。
所以准入规则是：先有实测证据（config/source-probes.json），才允许上架。

三种探针：
  · json-list —— 先取 id/条目列表，再取其中一条详情，要求详情里含必需字段
  · http      —— 只要 200 且响应体非空（适合没有结构化接口的公开页面）
  · native    —— App 内部链路（系统 WebView 的登录态），Mac 上代测不了，只能靠真机日志；
                 这类必须在 evidence 里写清依据，不允许留空

用法：
    python3 scripts/probe_sources.py --online            # 真跑，写回证据
    python3 scripts/probe_sources.py --check             # 只看证据（不联网，判据用这个）

退出码：0 全部探针通过（或 --check 时所有已上架源都有新鲜证据）；1 有失败。
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import re
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PROBES = ROOT / "config/source-probes.json"
POLICY = ROOT / "neox/DYMediaSource.swift"
USER_AGENT = "neox-probe/1.0 (+https://github.com/neo-trixs/neox)"
FRESH_DAYS = 30


def live_ids() -> list[str]:
    """从 Swift 里读 DYSourcePolicy.live —— 不维护第二份名单。"""
    text = POLICY.read_text(encoding="utf-8")
    match = re.search(r"static let live: Set<String> = \[([^\]]*)\]", text)
    if not match:
        raise SystemExit("DYMediaSource.swift 里找不到 DYSourcePolicy.live")
    return [item.strip().strip('"') for item in match.group(1).split(",") if item.strip()]


def load() -> dict:
    return json.loads(PROBES.read_text(encoding="utf-8"))


def save(document: dict) -> None:
    PROBES.write_text(json.dumps(document, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")


def fetch(url: str, timeout: int = 25) -> bytes:
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=timeout) as response:
        if response.status != 200:
            raise RuntimeError(f"HTTP {response.status}")
        return response.read()


def probe_json_list(spec: dict) -> tuple[bool, str, str | None]:
    raw = fetch(spec["endpoint"])
    payload = json.loads(raw.decode("utf-8", "replace"))
    if not isinstance(payload, list) or len(payload) < int(spec.get("minItems", 1)):
        return False, f"列表不对：{type(payload).__name__} 长度 {len(payload) if hasattr(payload, '__len__') else '?'}", None
    first = payload[0]
    detail_url = spec["itemEndpoint"].format(id=first)
    detail = json.loads(fetch(detail_url).decode("utf-8", "replace"))
    missing = [field for field in spec.get("requireFields", []) if not detail.get(field)]
    if missing:
        return False, f"详情缺字段：{missing}", None
    title = str(detail.get("title", ""))[:70]
    return True, f"{len(payload)} 个 id，首条「{title}」", detail_url


def probe_http(spec: dict) -> tuple[bool, str, str | None]:
    raw = fetch(spec["endpoint"])
    if not raw:
        return False, "响应体为空", None
    # 只看 200 太松：HTML 错误页也是 200。要求响应体里出现约定的字段名
    # （例如 JSON 源必须出现 "title"），至少证明它给的是结构化内容。
    text = raw.decode("utf-8", "replace")
    missing = [needle for needle in spec.get("contains", []) if needle not in text]
    if missing:
        return False, f"响应体里缺少 {missing}（拿到的不是约定的结构化内容）", None
    return True, f"{len(raw)} 字节" + (f"，含 {spec.get('contains')}" if spec.get("contains") else ""), \
        spec["endpoint"]


def probe_native(spec: dict) -> tuple[bool, str, str | None]:
    evidence = (spec.get("evidence") or "").strip()
    if len(evidence) < 20:
        return False, "native 源必须写清证据（真机上怎么验的），现在几乎为空", None
    return True, evidence, None


def run_online() -> int:
    document = load()
    sources = document.get("sources", {})
    failures = 0
    for name, spec in sources.items():
        kind = spec.get("kind")
        started = time.time()
        try:
            if kind == "json-list":
                ok, note, sample = probe_json_list(spec)
            elif kind == "http":
                ok, note, sample = probe_http(spec)
            elif kind == "native":
                ok, note, sample = probe_native(spec)
            else:
                ok, note, sample = False, f"未知探针类型 {kind}", None
        except (urllib.error.URLError, RuntimeError, ValueError, KeyError) as error:
            ok, note, sample = False, f"{type(error).__name__}: {error}", None
        spec["ok"] = ok
        spec["verifiedAt"] = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ") if ok else None
        spec["failure"] = None if ok else note
        if sample:
            spec["sample"] = sample
        print(f"{'✅' if ok else '❌'} {name:14s} {note}  ({time.time() - started:.1f}s)")
        failures += 0 if ok else 1
    document["probedAt"] = dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    save(document)

    # 顺带指出「不是 live 但探针通过」的源：收不收录是产品决定，但证据在这儿
    for name, spec in sources.items():
        if spec.get("ok") and name not in live_ids():
            print(f"ℹ️  {name} 实测通过，但不在 DYSourcePolicy.live 里（要不要收录是产品决定）")
    return 1 if failures else 0


def run_check() -> int:
    document = load()
    sources = document.get("sources", {})
    problems: list[str] = []
    now = dt.datetime.now(dt.timezone.utc)

    for name in live_ids():
        spec = sources.get(name)
        if not spec:
            problems.append(f"{name} 上架了但没有探针证据（config/source-probes.json 里没有它）")
            continue
        if not spec.get("ok"):
            problems.append(f"{name} 上架了但最近一次实测是失败的：{spec.get('failure')}")
            continue
        stamp = spec.get("verifiedAt")
        if not stamp:
            problems.append(f"{name} 上架了但没有 verifiedAt")
            continue
        age = (now - dt.datetime.strptime(stamp, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=dt.timezone.utc)).days
        if age > FRESH_DAYS:
            problems.append(f"{name} 的证据已经 {age} 天（> {FRESH_DAYS}）：源会变，重跑 --online")

    for name, spec in sources.items():
        if spec.get("ok") and name not in live_ids():
            problems.append(f"{name} 实测通过却没上架：清单和证据脱节了")

    if problems:
        print(f"源实测证据：{len(problems)} 个问题")
        for problem in problems:
            print("  ✗ " + problem)
        return 1
    print(f"源实测证据：{len(sources)} 个源，上架的 {len(live_ids())} 个都有 30 天内的通过记录")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description="数据源实测探针")
    parser.add_argument("--online", action="store_true", help="真的发请求并写回证据")
    parser.add_argument("--check", action="store_true", help="只核对证据新鲜度（不联网）")
    args = parser.parse_args()
    if args.online:
        return run_online()
    return run_check()


if __name__ == "__main__":
    sys.exit(main())
