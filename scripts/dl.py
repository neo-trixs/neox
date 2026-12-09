#!/usr/bin/env python3
"""抗抖动下载器：分片 + 并行 + 断点续传 + 每片重试。

为什么需要它：这台 Mac 到 GitHub 的链路是**单路被限速、偶发断流**——
实测同一条 26.8 MB 的 release 资产：
  · 单连接  curl -C -      ≈ 10–30 KB/s（还会 60s 超时 0 字节）
  · 并行 8 片              ≈ 90 KB/s（8 片同时推进，断一片不影响其它片）
raw.githubusercontent.com 甚至连 TLS 握手都过不去（curl code=000）。
所以下载不能靠"一条连接硬撑"，得靠**多连接分摊 + 断点续传**。

用法：
  python3 scripts/dl.py <url> <输出路径> [--token X] [--chunk 2M] [--par 8] [--json]

特性：
  · 先 HEAD/GET 探总长度与是否支持 Range；不支持就退回单流续传；
  · 分片落盘到 <输出>.parts/，每片独立重试（默认 8 次，指数退避）；
  · 全部拿到才拼接，最后校验字节数与（若给了 --sha256）哈希；
  · 可重复执行：已完成的片不会重下（这才是"断点续传"的意义）。
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

UA = "neox-dl/1.0"
# api.github.com 的 release 资产默认返回 JSON 元数据，必须显式要二进制；
# 对普通 URL 多带这个头没有副作用。
ACCEPT = "Accept: application/octet-stream"


def probe(url: str, token: str | None) -> tuple[int, bool]:
    """返回 (总长度, 是否支持分段)。"""
    cmd = ["curl", "-sSL", "-o", "/dev/null", "-D", "-", "--max-time", "40",
           "-r", "0-0", "-H", f"User-Agent: {UA}", "-H", ACCEPT]
    if token:
        cmd += ["-H", f"Authorization: Bearer {token}"]
    out = subprocess.run(cmd + [url], capture_output=True, text=True).stdout
    total, ranged = 0, False
    for line in out.splitlines():
        low = line.lower()
        if low.startswith("content-range:"):
            ranged = True
            tail = line.split("/")[-1].strip()
            if tail.isdigit():
                total = int(tail)
        elif low.startswith("content-length:") and not total:
            v = line.split(":")[-1].strip()
            if v.isdigit():
                total = int(v)
    return total, ranged


def fetch_range(url: str, start: int, end: int, dest: Path, token: str | None,
                tries: int = 8) -> int:
    """下一段。已存在的部分会接着下（.part 里是这段自己的前缀）。"""
    for attempt in range(tries):
        have = dest.stat().st_size if dest.exists() else 0
        want = end - start + 1
        if have >= want:
            return have
        cmd = ["curl", "-sSL", "--fail", "-o", "-", "--max-time", "120",
               "-r", f"{start + have}-{end}", "-H", f"User-Agent: {UA}", "-H", ACCEPT]
        if token:
            cmd += ["-H", f"Authorization: Bearer {token}"]
        with dest.open("ab") as fh, subprocess.Popen(cmd + [url], stdout=subprocess.PIPE) as proc:
            assert proc.stdout is not None
            shutil.copyfileobj(proc.stdout, fh, 1 << 20)
            proc.wait()
        if (dest.stat().st_size if dest.exists() else 0) >= want:
            return want
        time.sleep(min(2 ** attempt, 15))
    return dest.stat().st_size if dest.exists() else 0


def download(url: str, out: Path, token: str | None, chunk: int, par: int,
             sha256: str | None) -> dict:
    total, ranged = probe(url, token)
    out.parent.mkdir(parents=True, exist_ok=True)
    if out.exists() and total and out.stat().st_size == total:
        pass                                             # 已经是完整文件
    elif ranged and total:
        parts = out.with_suffix(out.suffix + ".parts")
        parts.mkdir(exist_ok=True)
        spans = [(i, s, min(s + chunk - 1, total - 1))
                 for i, s in enumerate(range(0, total, chunk))]
        with ThreadPoolExecutor(max_workers=par) as pool:
            list(pool.map(lambda sp: fetch_range(url, sp[1], sp[2], parts / f"{sp[0]:05d}", token),
                          spans))
        with out.open("wb") as fh:
            for i, _, _ in spans:
                fh.write((parts / f"{i:05d}").read_bytes())
        shutil.rmtree(parts, ignore_errors=True)
    else:                                                # 不支持分段：单流续传
        have = out.stat().st_size if out.exists() else 0
        fetch_range(url, have, max(total, have) + (chunk if not total else 0) - 1, out, token)

    size = out.stat().st_size
    result = {"path": str(out), "bytes": size, "expected": total, "ranged": ranged}
    if total and size != total:
        result["error"] = f"字节数不符：{size} != {total}"
    if sha256:
        digest = hashlib.sha256(out.read_bytes()).hexdigest()
        result["sha256"] = digest
        if digest != sha256:
            result["error"] = f"sha256 不符：{digest} != {sha256}"
    return result


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("url")
    ap.add_argument("out")
    ap.add_argument("--token", default=os.environ.get("GH_TOKEN"))
    ap.add_argument("--chunk", default="2M")
    ap.add_argument("--par", type=int, default=8)
    ap.add_argument("--sha256", default=None)
    ap.add_argument("--json", action="store_true")
    args = ap.parse_args()

    chunk = args.chunk
    size = int(chunk[:-1]) * {"K": 1024, "M": 1 << 20, "G": 1 << 30}[chunk[-1].upper()] \
        if chunk[-1].upper() in "KMG" else int(chunk)

    started = time.time()
    result = download(args.url, Path(args.out), args.token, size, args.par, args.sha256)
    result["seconds"] = round(time.time() - started, 1)
    result["kb_per_s"] = int(result["bytes"] / 1024 / max(result["seconds"], 0.1))
    if args.json:
        print(json.dumps(result, ensure_ascii=False))
    else:
        print(f"{result['path']} · {result['bytes']} 字节 · {result['seconds']}s "
              f"· {result['kb_per_s']} KB/s" + (f" · {result['error']}" if result.get("error") else ""))
    return 0 if not result.get("error") else 1


if __name__ == "__main__":
    sys.exit(main())
