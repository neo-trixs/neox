#!/usr/bin/env python3
"""Neo 媒体源登记表 → neox 媒体源的转换判据（不联网）。

守三件事：
  1. 登记表的每个源都能变成 `DYMediaSource` 认得的形状 —— 特别是 App 契约里的
     **非可选** 字段（capabilities / adult）一定在，否则合成 Codable 直接 keyNotFound；
  2. 已有源不重复加，字段就地更新（幂等）；
  3. 放不出来的条目必须被剪掉（历史产物里 108 条 video 没有 mediaURL 就是这么漏出去的）。
"""
from pathlib import Path
import importlib.util
import unittest

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("neo_media_sources", ROOT / "scripts/neo_media_sources.py")
neo = importlib.util.module_from_spec(spec)
spec.loader.exec_module(neo)


class NeoMediaSourceTests(unittest.TestCase):
    def test_registry_sources_fill_app_contract(self):
        registry = neo.json.loads((ROOT / "config/neo-media-sources.json").read_text())
        sources = neo.registry_sources(registry)
        self.assertGreaterEqual(len(sources), 9, "登记表里的源没全转出来")
        ids = {s["id"] for s in sources}
        for expected in ("archive", "nasa", "wikimedia", "librivox", "bilibili"):
            self.assertIn(expected, ids)
        for src in sources:
            for field in ("id", "name", "capabilities", "adult"):
                self.assertIn(field, src, f"{src.get('id')} 缺非可选字段 {field}")
            self.assertIsInstance(src["capabilities"], list)
            self.assertFalse(src["adult"], "Neo 登记表里不该出现 adult 源")
            self.assertTrue(src.get("license"), f"{src['id']} 丢了 license")

    def test_merge_sources_is_idempotent(self):
        registry = neo.json.loads((ROOT / "config/neo-media-sources.json").read_text())
        wanted = neo.registry_sources(registry)
        once, added1 = neo.merge_sources([], wanted)
        twice, added2 = neo.merge_sources(once, wanted)
        self.assertEqual(added1, len(wanted))
        self.assertEqual(added2, 0, "第二次合并不许再加一遍")
        self.assertEqual(len(once), len(twice))

    def test_merge_keeps_existing_fields(self):
        existing = [{"id": "archive", "name": "旧名", "capabilities": ["video"], "adult": False,
                     "baseURL": "https://archive.org"}]
        wanted = [{"id": "archive", "name": "Internet Archive", "capabilities": ["image", "video"],
                   "adult": False, "license": "public-domain-or-item-license"}]
        merged, added = neo.merge_sources(existing, wanted)
        self.assertEqual(added, 0)
        self.assertEqual(merged[0]["name"], "Internet Archive")
        self.assertEqual(merged[0]["license"], "public-domain-or-item-license")
        self.assertEqual(merged[0]["baseURL"], "https://archive.org", "不能被空值冲掉")

    def test_unplayable_items_are_pruned(self):
        feed = {"sources": [], "items": [
            {"id": "v1", "kind": "video", "title": "有地址", "mediaURL": "https://x/a.mp4",
             "sourceID": "s", "sourceName": "s", "tags": []},
            {"id": "v2", "kind": "video", "title": "没地址", "sourceID": "s", "sourceName": "s", "tags": []},
            {"id": "a1", "kind": "audio", "title": "ftp 不算", "mediaURL": "ftp://x/a.mp3",
             "sourceID": "s", "sourceName": "s", "tags": []},
            {"id": "i1", "kind": "image", "title": "有封面", "cover": "https://x/c.jpg",
             "sourceID": "s", "sourceName": "s", "tags": []},
            {"id": "i2", "kind": "image", "title": "没封面", "sourceID": "s", "sourceName": "s", "tags": []},
            {"id": "t1", "kind": "text", "title": "有正文", "summary": "正文",
             "sourceID": "s", "sourceName": "s", "tags": []},
            {"id": "t2", "kind": "text", "title": "空正文", "summary": "  ",
             "sourceID": "s", "sourceName": "s", "tags": []},
        ]}
        dropped = neo.prune_unplayable(feed)
        self.assertEqual(dropped, 4)
        self.assertEqual([i["id"] for i in feed["items"]], ["v1", "i1", "t1"])

    def test_shipped_feed_matches_app_contract(self):
        """仓里真正打进包的 media_feed.json 必须过契约检查（否则 App 里是空页）。"""
        feed = neo.json.loads((ROOT / "neox/Resources/media_feed.json").read_text())
        self.assertEqual([], neo.validate(feed))
        self.assertEqual([], [i["id"] for i in feed["items"] if neo.unplayable(i)],
                         "打进包里还有放不出来的条目")


if __name__ == "__main__":
    unittest.main(verbosity=2)
