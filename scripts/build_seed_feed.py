#!/usr/bin/env python3
"""生成包内种子数据 neox/Resources/media_feed.json —— 只用**实测能加载**的源。

为什么要有这个脚本：包内那份 json 原来只有 ikanbot / sorani / archive，
而 DYSourcePolicy.live 里已经没有它们 —— 于是全新安装、没有缓存时，
发现页和统一媒体源的包内数据是**空的**（单元测试 testBundledFeedLoads 就是因此红的）。
"下架源"留在文件里没问题，但文件里不能只剩"下架源"。

做法：直接向三家公开源取一次真数据，按 DYMediaItem 的形状写文件。
 · Gutendex   —— 公版书（文 / 带封面图）
 · Radio Browser —— 电台（音频，url_resolved 可直接播）
 · Hacker News —— 技术资讯（文，链到原站）

Run: python3 scripts/build_seed_feed.py [--limit 8] [--check]
      --check 只校验现有文件（离线，用在判据里）
"""

from __future__ import annotations

import argparse
import json
import sys
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "neox/Resources/media_feed.json"

# 与 DYSourcePolicy.live 必须一致（判据 test_source_liveness.py 会核对）
LIVE = ["douyin", "bilibili"]   # 用户口径：只保留抖音 + B 站

SOURCES = [
    {"id": "douyin", "name": "抖音", "baseUrl": "https://www.douyin.com", "adult": False,
     "capabilities": ["feed", "search", "login"], "license": "platform-terms"},
    {"id": "bilibili", "name": "哔哩哔哩", "baseUrl": "https://www.bilibili.com", "adult": False,
     "capabilities": ["feed", "search", "login"], "license": "platform-terms"},
]

UA = {"User-Agent": "neox-seed-builder/1.0"}


def get(url: str, timeout: int = 25):
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=timeout) as r:
        return json.loads(r.read().decode("utf-8", "replace"))


def bilibili(limit: int) -> list[dict]:
    """B 站排行榜 + playurl 直链（都是公开接口，只需 UA + Referer）。"""
    ua = ("Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 "
          "(KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1")
    # 排行榜接口现在要签名/被风控（-352），推荐流这条公开接口还通 —— 用它
    req = urllib.request.Request(
        f"https://api.bilibili.com/x/web-interface/index/top/feed/rcmd?ps={max(limit, 6)}",
        headers={"User-Agent": ua, "Referer": "https://www.bilibili.com"})
    with urllib.request.urlopen(req, timeout=25) as r:
        rows = json.loads(r.read().decode("utf-8", "replace"))["data"]["item"]
    items = []
    for row in rows[:limit]:
        bvid, cid = row.get("bvid"), row.get("cid")
        if not bvid or not cid:
            continue
        play = ""
        try:
            p = urllib.request.Request(
                f"https://api.bilibili.com/x/player/playurl?bvid={bvid}&cid={cid}&qn=64&fnval=1&platform=html5&high_quality=1",
                headers={"User-Agent": ua, "Referer": f"https://www.bilibili.com/video/{bvid}"})
            with urllib.request.urlopen(p, timeout=25) as r:
                play = json.loads(r.read().decode("utf-8", "replace"))["data"]["durl"][0]["url"]
        except Exception:
            pass
        items.append({
            "id": f"bilibili:{bvid}", "kind": "video" if play else "text",
            "title": row.get("title") or "B 站视频",
            "summary": (row.get("owner") or {}).get("name"),
            "cover": (row.get("pic") or "").replace("http://", "https://"),
            "mediaURL": play or None,
            "pageURL": f"https://www.bilibili.com/video/{bvid}",
            "sourceID": "bilibili", "sourceName": "哔哩哔哩",
            "tags": [row["tname"]] if row.get("tname") else [],
        })
    return items


def gutendex(limit: int) -> list[dict]:
    items = []
    for book in get("https://gutendex.com/books/?page=1")["results"][:limit]:
        fmts = book.get("formats", {})
        cover = fmts.get("image/jpeg")
        authors = ", ".join(a["name"] for a in book.get("authors", [])) or "佚名"
        items.append({
            "id": f"gutendex:{book['id']}",
            "kind": "text",
            "title": book["title"],
            "summary": f"{authors} · 公版书（Gutenberg #{book['id']}）",
            "cover": cover,
            "pageURL": f"https://www.gutenberg.org/ebooks/{book['id']}",
            "sourceID": "gutendex",
            "sourceName": "公版书库",
            "tags": (book.get("subjects") or [])[:3],
        })
    return items


def radio(limit: int) -> list[dict]:
    stations = get(f"https://de1.api.radio-browser.info/json/stations/topclick/{max(limit * 3, 24)}")
    items = []
    for s in stations:
        url = s.get("url_resolved") or s.get("url")
        if not url or not url.startswith("http") or s.get("hls"):
            continue
        if not s.get("codec", "").upper().startswith(("MP3", "AAC", "OGG", "OPUS")):
            continue
        items.append({
            "id": f"radio-browser:{s['stationuuid']}",
            "kind": "audio",
            "title": s.get("name") or "电台",
            "summary": " · ".join(x for x in (s.get("country"), s.get("tags", "").split(",")[0], s.get("codec")) if x),
            "mediaURL": url,
            "pageURL": s.get("homepage") or url,
            "sourceID": "radio-browser",
            "sourceName": "电台",
            "tags": [t for t in (s.get("tags") or "").split(",") if t][:3],
        })
        if len(items) >= limit:
            break
    return items


def hackernews(limit: int) -> list[dict]:
    top = get("https://hacker-news.firebaseio.com/v0/topstories.json")[: limit * 2]
    items = []
    for sid in top:
        try:
            s = get(f"https://hacker-news.firebaseio.com/v0/item/{sid}.json", timeout=15)
        except Exception:
            continue
        if not s or s.get("type") != "story" or not s.get("title"):
            continue
        link = s.get("url") or f"https://news.ycombinator.com/item?id={sid}"
        items.append({
            "id": f"hackernews:{sid}",
            "kind": "text",
            "title": s["title"],
            "summary": f"Hacker News · {s.get('score', 0)} 分 · {s.get('descendants', 0)} 条讨论",
            "pageURL": link,
            "sourceID": "hackernews",
            "sourceName": "Hacker News",
            "scoreText": f"{s.get('score', 0)} 分",
            "tags": ["HN"],
        })
        if len(items) >= limit:
            break
    return items


def check() -> int:
    """离线校验：文件在、条目够、且**没有只剩已下架的源**。"""
    problems = []
    if not OUT.exists():
        print("✗ 缺 neox/Resources/media_feed.json")
        return 1
    feed = json.loads(OUT.read_text(encoding="utf-8"))
    items = feed.get("items", [])
    ids = {i.get("sourceID") for i in items}
    dead = ids - set(LIVE)
    if len(items) < 10:
        problems.append(f"包内种子只有 {len(items)} 条（至少要 10 条，否则全新安装是空页）")
    if not (ids & set(LIVE)):
        problems.append(f"包内种子全是被下架的源 {sorted(ids)}：全新安装等于没数据")
    if dead:
        problems.append(f"包内种子含未放行的源 {sorted(dead)}（DYSourcePolicy.live 里没有）")
    for p in problems:
        print("  ✗ " + p)
    if problems:
        return 1
    print(f"包内种子：{len(items)} 条，源 {sorted(ids)}（全部在放行名单里）")
    return 0


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--limit", type=int, default=10, help="每个源取几条")
    ap.add_argument("--check", action="store_true", help="只校验现有文件（离线）")
    args = ap.parse_args()
    if args.check:
        return check()

    items: list[dict] = []
    for name, fn in (("哔哩哔哩", bilibili),):
        try:
            got = fn(args.limit)
            print(f"{name}: {len(got)} 条")
            items += got
        except Exception as e:                                   # 单个源失败不拖垮整次构建
            print(f"{name}: 取数失败（{e}）—— 这一源本次不写种子")

    if len(items) < 10:
        print("✗ 拿到的好数据太少，不覆盖现有种子文件")
        return 1

    feed = {"version": 2, "generatedAt": None, "sources": SOURCES, "items": items}
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(json.dumps(feed, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"写出 {OUT.relative_to(ROOT)}：{len(items)} 条")
    return check()


if __name__ == "__main__":
    sys.exit(main())
