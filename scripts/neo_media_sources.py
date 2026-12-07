#!/usr/bin/env python3
"""把 Neo 仓的社媒/媒体源清单并进 neox 的 `media_feed.json`。

上游：`Neo/config/manifests/media-sources.json`（NeoTrix「只登记公开文档与合规目录，
不提供、不存储、不分发内容」的那份注册表）。neox 仓读不到另一个仓，所以仓里放的是
`config/neo-media-sources.json` 快照，本脚本以它为输入。

做三件事：
  1. **源登记**：把 media[] 的 id / name / kinds / license / doc / priority 写进
     media_feed.json 的 sources（已有同 id 的字段就地更新，不重复加）；
  2. **条目抓取**（可选 `--fetch archive`）：只抓**真的能播**的公开条目 ——
     Internet Archive 的 advancedsearch + metadata（public domain / 逐条许可），
     落成 video 条目（mediaURL 指向 mp4 / hls）。抓不到的条目直接丢，不写占位。
  3. **对账**：`--check` 只校验产物能被 App 契约解出（关键字段齐全），不写文件。

App 侧契约见 neox/DYMediaSource.swift：`sources[].capabilities` 与 `items[].tags`
是**非可选**字段（合成 Codable 不吃默认值），所以本脚本一定会补上空数组。

用法：
    python3 scripts/neo_media_sources.py                     # 只登记源，保留原条目
    python3 scripts/neo_media_sources.py --fetch archive --limit 12
    python3 scripts/neo_media_sources.py --check
    HTTPS_PROXY=http://127.0.0.1:7897 python3 scripts/neo_media_sources.py --fetch archive
"""
from __future__ import annotations

import argparse
import json
import sys
import time
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REGISTRY = ROOT / "config/neo-media-sources.json"
FEED = ROOT / "neox/Resources/media_feed.json"
UA = "neox-media-source/1.0 (+https://github.com/neo-trixs/neox)"


def http_json(url: str, timeout: int = 25):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8", "replace"))


def registry_sources(registry: dict) -> list[dict]:
    out = []
    for row in sorted(registry.get("media", []), key=lambda r: -r.get("priority", 0)):
        out.append({
            "id": row["id"],
            "name": row["name"],
            # App 契约：capabilities 非可选 ⇒ 永远给数组
            "capabilities": list(row.get("kinds", [])),
            "adult": False,
            "baseURL": ("https://" + row["domains"][0]) if row.get("domains") else None,
            # 新增的可选字段（App 侧是可选的，缺了也能解）
            "license": row.get("license"),
            "doc": row.get("doc"),
            "category": "neo-registry",
            "requiresKey": bool(row.get("requires_key")),
            "priority": row.get("priority"),
        })
    return out


# --------------------------- Internet Archive ---------------------------

ARCHIVE_SEARCH = ("https://archive.org/advancedsearch.php?q={q}"
                  "&fl%5B%5D=identifier&fl%5B%5D=title&fl%5B%5D=description&fl%5B%5D=year"
                  "&fl%5B%5D=mediatype&sort%5B%5D=downloads+desc&rows={rows}&page=1&output=json")
# Prelinger = 公共领域影片；etree = 现场录音；默认查 mediatype:movies 的公有领域集合
DEFAULT_QUERY = "collection:(prelinger) AND mediatype:(movies)"


def archive_items(limit: int, query: str = DEFAULT_QUERY) -> list[dict]:
    url = ARCHIVE_SEARCH.format(q=urllib.parse.quote(query), rows=limit)
    data = http_json(url)
    docs = (data.get("response") or {}).get("docs") or []
    items = []
    for doc in docs[:limit]:
        ident = doc.get("identifier")
        if not ident:
            continue
        try:
            meta = http_json(f"https://archive.org/metadata/{ident}")
        except Exception as exc:            # 网络/限流：这条跳过，不写占位
            print(f"  跳过 {ident}: {exc}")
            continue
        files = meta.get("files") or []
        # 优先 hls，其次 mp4（原片太大时用 _512kb.mp4 这类派生档）
        mp4 = [f for f in files if str(f.get("name", "")).lower().endswith(".mp4")
               and not str(f.get("name", "")).endswith(".ia.mp4")]
        mp4.sort(key=lambda f: (0 if "_512kb" in f["name"] else 1, int(f.get("size") or 1 << 62)))
        play = None
        if mp4:
            name = urllib.parse.quote(mp4[0]["name"])
            play = f"https://archive.org/download/{ident}/{name}"
        if not play:
            continue                         # 没有可播文件 ⇒ 不进流（「去除无法播放的」）
        duration = (meta.get("metadata") or {}).get("runtime") or ""
        items.append({
            "id": f"archive-{ident}",
            "kind": "video",
            "title": (doc.get("title") or ident)[:120],
            "summary": (doc.get("description") or "").strip()[:400] or None,
            "cover": f"https://archive.org/services/img/{ident}",
            "mediaURL": play,
            "pageURL": f"https://archive.org/details/{ident}",
            "sourceID": "archive",
            "sourceName": "Internet Archive",
            "tags": ["public-domain", "archive"],
            "publishDate": str(doc.get("year")) if doc.get("year") else None,
            "durationText": str(duration) if duration else None,
            "scoreText": None,
        })
        time.sleep(0.2)                      # 对公共 API 客气一点
    return items


# ------------------------------- 合并 -------------------------------

def merge_sources(existing: list[dict], wanted: list[dict]) -> tuple[list[dict], int]:
    by_id = {s["id"]: dict(s) for s in existing}
    added = 0
    for src in wanted:
        if src["id"] in by_id:
            by_id[src["id"]].update({k: v for k, v in src.items() if v not in (None, [], "")})
            by_id[src["id"]].setdefault("capabilities", [])
        else:
            by_id[src["id"]] = src
            added += 1
    return list(by_id.values()), added


def merge_items(existing: list[dict], fresh: list[dict]) -> list[dict]:
    seen = {(i.get("sourceID"), i.get("mediaURL") or i.get("cover") or i.get("id")) for i in existing}
    out = list(existing)
    for item in fresh:
        key = (item.get("sourceID"), item.get("mediaURL") or item.get("cover") or item.get("id"))
        if key in seen:
            continue
        seen.add(key)
        out.append(item)
    return out


def unplayable(item: dict) -> bool:
    """放不出来的判定 —— 与 App 侧 DYUnifiedMedia 同一口径。"""
    kind = item.get("kind")
    if kind in ("video", "audio"):
        return not str(item.get("mediaURL") or "").startswith(("http://", "https://"))
    if kind == "image":
        return not str(item.get("cover") or "").startswith(("http://", "https://"))
    if kind == "text":
        return not (item.get("summary") or "").strip()
    return True


def prune_unplayable(feed: dict) -> int:
    """去掉放不出来的条目（历史产物里这类很多：guoapp 的 video 条目没有 mediaURL）。"""
    items = feed.get("items", [])
    kept = [i for i in items if not unplayable(i)]
    feed["items"] = kept
    return len(items) - len(kept)


def validate(feed: dict) -> list[str]:
    """只校验结构（App 的 Codable 契约），可播性由 prune_unplayable 处理。"""
    problems = []
    for src in feed.get("sources", []):
        for field in ("id", "name", "capabilities", "adult"):
            if field not in src:
                problems.append(f"source {src.get('id')!r} 缺字段 {field}")
    for item in feed.get("items", []):
        for field in ("id", "kind", "title", "tags", "sourceID", "sourceName"):
            if field not in item:
                problems.append(f"item {item.get('id')!r} 缺字段 {field}")
    return problems


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--registry", default=str(REGISTRY))
    ap.add_argument("--feed", default=str(FEED))
    ap.add_argument("--fetch", choices=["archive", "none"], default="none")
    ap.add_argument("--query", default=DEFAULT_QUERY)
    ap.add_argument("--limit", type=int, default=12)
    ap.add_argument("--check", action="store_true", help="只校验现有产物，不写文件")
    args = ap.parse_args()

    feed_path = Path(args.feed)
    feed = json.loads(feed_path.read_text()) if feed_path.exists() else {"version": 1, "sources": [], "items": []}

    if args.check:
        problems = validate(feed)
        bad = sum(1 for i in feed.get("items", []) if unplayable(i))
        print(f"源 {len(feed.get('sources', []))} / 条目 {len(feed.get('items', []))}"
              f"（其中放不出来 {bad} 条）；契约问题 {len(problems)}")
        for p in problems[:20]:
            print("  ✗ " + p)
        return 1 if problems else 0

    registry = json.loads(Path(args.registry).read_text())
    wanted = registry_sources(registry)
    feed["sources"], added = merge_sources(feed.get("sources", []), wanted)
    print(f"源登记：登记表里 {len(wanted)} 个，新增 {added}，合计 {len(feed['sources'])}")

    if args.fetch == "archive":
        print(f"抓取 Internet Archive（{args.query}，上限 {args.limit}）…")
        try:
            fresh = archive_items(args.limit, args.query)
        except Exception as exc:
            print(f"抓取失败（不写坏数据）：{exc}")
            fresh = []
        before = len(feed["items"])
        feed["items"] = merge_items(feed.get("items", []), fresh)
        print(f"条目：抓回 {len(fresh)}，去重后新增 {len(feed['items']) - before}，合计 {len(feed['items'])}")

    dropped = prune_unplayable(feed)
    if dropped:
        print(f"去掉放不出来的条目 {dropped} 条（历史产物里 video 条目没有 mediaURL）")

    problems = validate(feed)
    if problems:
        print("产物不符合 App 契约，拒绝写入：")
        for p in problems[:10]:
            print("  ✗ " + p)
        return 1

    feed["generatedAt"] = time.strftime("%Y-%m-%d %H:%M")
    feed_path.write_text(json.dumps(feed, ensure_ascii=False, indent=1) + "\n")
    kinds = {}
    for item in feed["items"]:
        kinds[item["kind"]] = kinds.get(item["kind"], 0) + 1
    print(f"写入 {feed_path}：{len(feed['sources'])} 源 / {len(feed['items'])} 条（{kinds}）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
