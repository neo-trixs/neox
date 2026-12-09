#!/usr/bin/env python3
"""取包脚本的判据：Range 续传 / 忽略 Range / 断连重试 / 长度不符，四种都要对。

为什么值得一条判据：这条链路坏起来是**静默**的 ——
  · 服务端忽略 Range 却照样 append ⇒ 文件比总长大，"下载完成"打出来了，装不上；
  · 两份进程并发 append ⇒ 同样的坏文件；
  · 缺 1 字节 ⇒ `unzip -t` 才报错，而人已经在等安装；
这三种我都真踩过（一次花了 12 分钟）。所以用本地 HTTP 服务把四种形态都摆出来，
让脚本在没有网络的情况下也能证明自己不会产出坏包。

Run: python3 scripts/test_fetch_ipa.py -v
"""

from __future__ import annotations

import hashlib
import importlib.util
import random
import threading
import unittest
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from tempfile import TemporaryDirectory

ROOT = Path(__file__).resolve().parents[1]


def load_module():
    path = ROOT / "scripts" / "fetch_ipa.py"
    spec = importlib.util.spec_from_file_location("neox_fetch_ipa", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


ASSET = load_module()


class RangeServer:
    """最小的 Range 服务：可切「忽略 Range」「首包断连」，并记下每次请求的范围。"""

    def __init__(self, blob: bytes, ignore_range=False, truncate_first=False):
        self.blob = blob
        self.ignore_range = ignore_range
        self.truncate_first = truncate_first
        self.ranges: list[str] = []
        server = self

        class Handler(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.1"

            def log_message(self, *args):        # 安静
                pass

            def do_GET(self):
                header = self.headers.get("Range", "")
                server.ranges.append(header)
                start, end = 0, len(server.blob) - 1
                status = 200
                if header.startswith("bytes=") and not server.ignore_range:
                    raw = header.split("=", 1)[1]
                    first, _, last = raw.partition("-")
                    start = int(first)
                    end = min(int(last), len(server.blob) - 1)
                    status = 206
                body = server.blob[start:end + 1]
                self.send_response(status)
                self.send_header("Content-Type", "application/octet-stream")
                self.send_header("Content-Length", str(len(body)))
                if status == 206:
                    self.send_header("Content-Range", f"bytes {start}-{end}/{len(server.blob)}")
                self.end_headers()
                if server.truncate_first:
                    server.truncate_first = False
                    self.wfile.write(body[: max(1, len(body) // 2)])
                    self.wfile.flush()
                    self.close_connection = True
                    return
                self.wfile.write(body)

        self.httpd = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.url = f"http://127.0.0.1:{self.httpd.server_address[1]}/asset"
        self.thread = threading.Thread(target=self.httpd.serve_forever, daemon=True)
        self.thread.start()

    def close(self):
        self.httpd.shutdown()
        self.httpd.server_close()


def blob(size=2_500_000, seed=7) -> bytes:
    rng = random.Random(seed)
    return bytes(rng.getrandbits(8) for _ in range(size))


class ChunkPlanTests(unittest.TestCase):
    def test_covers_whole_file_without_gaps(self):
        for total in (0, 1, 999_999, 1_000_000, 2_000_001):
            plan = ASSET.chunks(total, 1_000_000)
            self.assertEqual(sum(end - start + 1 for start, end in plan), total)
            self.assertEqual(plan[0][0] if plan else 0, 0)
            for (_, prev_end), (next_start, _) in zip(plan, plan[1:]):
                self.assertEqual(prev_end + 1, next_start, "分块之间不许有空隙或重叠")

    def test_rejects_negative(self):
        with self.assertRaises(ValueError):
            ASSET.chunks(-1)


class DownloadTests(unittest.TestCase):
    def setUp(self):
        self.tmp = TemporaryDirectory()
        self.out = Path(self.tmp.name) / "asset.part"

    def tearDown(self):
        self.tmp.cleanup()

    def test_fresh_download_matches_byte_for_byte(self):
        data = blob()
        server = RangeServer(data)
        try:
            ASSET.download(server.url, len(data), self.out, chunk=700_000, log=lambda *a, **k: None)
        finally:
            server.close()
        self.assertEqual(hashlib.sha256(self.out.read_bytes()).hexdigest(),
                         hashlib.sha256(data).hexdigest())

    def test_resumes_from_existing_prefix(self):
        """续传必须从盘上真实字节位置开始，而不是从 0 —— 否则白花流量还容易错位。"""
        data = blob()
        self.out.write_bytes(data[:300_000])
        server = RangeServer(data)
        try:
            ASSET.download(server.url, len(data), self.out, chunk=500_000, log=lambda *a, **k: None)
        finally:
            server.close()
        self.assertEqual(self.out.read_bytes(), data)
        self.assertIn("bytes=300000-", server.ranges[0])

    def test_range_ignored_by_server_never_appends_twice(self):
        """服务端回 200 + 整份文件时，必须从 0 重写。append 就是那个 28MB 的坏包。"""
        data = blob()
        server = RangeServer(data, ignore_range=True)
        try:
            ASSET.download(server.url, len(data), self.out, chunk=600_000, log=lambda *a, **k: None)
        finally:
            server.close()
        self.assertEqual(len(self.out.read_bytes()), len(data))
        self.assertEqual(self.out.read_bytes(), data)

    def test_retries_after_connection_cut(self):
        data = blob()
        server = RangeServer(data, truncate_first=True)
        try:
            ASSET.download(server.url, len(data), self.out, chunk=800_000, retries=4,
                           log=lambda *a, **k: None)
        finally:
            server.close()
        self.assertEqual(self.out.read_bytes(), data)

    def test_oversized_stale_part_is_dropped(self):
        """盘上残留比总长大 = 上一次追加坏了：不能拿它续，必须删掉重来。"""
        data = blob()
        self.out.write_bytes(data + b"junkjunk")
        server = RangeServer(data)
        try:
            ASSET.download(server.url, len(data), self.out, chunk=900_000, log=lambda *a, **k: None)
        finally:
            server.close()
        self.assertEqual(self.out.read_bytes(), data)

    def test_length_mismatch_raises(self):
        data = blob()
        server = RangeServer(data)
        try:
            with self.assertRaises(ASSET.FetchError):
                ASSET.download(server.url, len(data) + 1, self.out, chunk=900_000, retries=2,
                               log=lambda *a, **k: None)
        finally:
            server.close()


class AssetPickTests(unittest.TestCase):
    def test_picks_highest_build_of_ipa_only(self):
        rel = {"tag_name": "build-200", "assets": [
            {"name": "neox-2.0.8-build149-unsigned.ipa", "size": 1, "url": "a"},
            {"name": "neox-2.0.8-build193-unsigned.ipa", "size": 2, "url": "b"},
            {"name": "neox-2.0.8-build193.dSYM.zip", "size": 3, "url": "c"},
        ]}
        self.assertEqual(ASSET.pick_asset(rel)["url"], "b")

    def test_no_ipa_is_an_error(self):
        with self.assertRaises(ASSET.FetchError):
            ASSET.pick_asset({"tag_name": "build-1", "assets": [{"name": "notes.txt"}]})



class ParallelDownloadTests(unittest.TestCase):
    """并行分片是这台机子能下完大文件的唯一现实路子，得钉住。

    实测（2026-12-09，26.8MB release 资产）：单连接 10–30 KB/s 且会断流，
    8 片并行 ≈143 KB/s 且断一片不影响其它片。所以：
      · 大文件默认走并行，且必须校验字节数；
      · dl.py 必须能续传（已完成的片不重下）；
      · 并行失败要能退回单流，而不是整次下载失败。
    """

    def test_parallel_is_default_for_big_files(self):
        source = (ROOT / "scripts/fetch_ipa.py").read_text()
        self.assertIn("PARALLEL_CHUNKS", source)
        self.assertIn("total > 4 << 20", source, "大文件要走并行分片")
        self.assertIn("got.get(\"bytes\") == total", source, "并行下完必须校验字节数")
        self.assertIn("退回单流续传", source, "并行失败要有兜底")

    def test_dl_module_resumes_and_verifies(self):
        source = (ROOT / "scripts/dl.py").read_text()
        self.assertIn("content-range", source.lower(), "要能从 Content-Range 读总长度")
        self.assertIn("start + have", source, "已下的字节要接着下（断点续传）")
        self.assertIn("sha256", source, "支持哈希校验")
        self.assertIn("application/octet-stream", source,
                      "api.github.com 资产必须显式要二进制，否则拿到 JSON 元数据")


if __name__ == "__main__":
    unittest.main(verbosity=2)
