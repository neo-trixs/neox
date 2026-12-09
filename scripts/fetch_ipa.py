#!/usr/bin/env python3
"""把 CI 打出来的 IPA 拿到本机 —— 一条命令，坏包不放行。

为什么要这个脚本：这条链路我手动走过八次，每次都从头再犯同样的三个错：

  1. **artifact 那条路拉了六次才成**（zip 容器不支持 Range，断了就重来）。
     Release asset 支持 `206` 分块 + `accept-ranges: bytes`，所以走 Release。
  2. **分块脚本并发跑两份**，两个进程往同一个文件 append ⇒ 文件比总长还大，
     `unzip -t` 报错，而"下载完成"的日志已经打出来了。
  3. **`curl -C -` 遇上忽略 Range 的响应**（200 + 整个文件）也照样 append ⇒
     同样的超大文件。看大小看不出来，只有解压才知道坏了。

所以这里的规矩是：
  - 单进程、单写者（.part 文件），范围必须被服务端确认（`206` + `Content-Range` 对上）；
  - 服务端若回 200（忽略 Range）就从 0 重来，绝不 append；
  - 长度必须精确等于 asset 声明的 size，否则整块重下；
  - 出口只有一个：`unzip -t` + `scripts/check_ipa.py` 都过了，才 rename 成正式名字。
    「下完」不等于「能用」，这两个检查才是判据。

用法：
    python3 scripts/fetch_ipa.py                       # 最新 Release 的 IPA → ~/Downloads
    python3 scripts/fetch_ipa.py --tag build-193       # 指定 tag
    python3 scripts/fetch_ipa.py --dest /tmp           # 换落地目录
    python3 scripts/fetch_ipa.py --check-only <ipa>    # 只验包，不下载

令牌：环境变量 GH_TOKEN，或 --token-file（默认 /tmp/.ghtok_x）。
退出码：0 拿到并验过；1 拿不到或验不过（此时不会有正式文件留下）。
"""

from __future__ import annotations

import argparse
import http.client
import json
import os
import re
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DEFAULT_REPO = "neo-trixs/neox"
DEFAULT_TOKEN_FILE = Path("/tmp/.ghtok_x")
DEFAULT_DEST = Path.home() / "Downloads"
CHUNK = 1_000_000          # 1MB：GitHub 的 release asset 分块实测这个粒度最稳
RETRIES = 6
TIMEOUT = 120


class FetchError(RuntimeError):
    pass


def chunks(total: int, chunk: int = CHUNK) -> list[tuple[int, int]]:
    """把 [0,total) 切成闭区间 (start,end)。0 长度返回空表。"""
    if total < 0:
        raise ValueError("total 不能为负")
    out = []
    start = 0
    while start < total:
        end = min(start + chunk, total) - 1
        out.append((start, end))
        start = end + 1
    return out


def token_from(args) -> str:
    token = os.environ.get("GH_TOKEN") or os.environ.get("GITHUB_TOKEN")
    if token:
        return token.strip()
    path = Path(args.token_file)
    if path.exists():
        return path.read_text(encoding="utf-8").strip()
    raise FetchError(f"没有令牌：设置 GH_TOKEN，或把 token 写进 {path}")


def api_json(url: str, token: str) -> dict:
    req = urllib.request.Request(url, headers={
        "Authorization": f"Bearer {token}",
        "Accept": "application/vnd.github+json",
        "User-Agent": "neox-fetch-ipa",
    })
    with urllib.request.urlopen(req, timeout=TIMEOUT) as response:
        return json.loads(response.read().decode("utf-8"))


def release(repo: str, tag: str | None, token: str) -> dict:
    url = (f"https://api.github.com/repos/{repo}/releases/tags/{tag}" if tag
           else f"https://api.github.com/repos/{repo}/releases/latest")
    return api_json(url, token)


def pick_asset(rel: dict) -> dict:
    """挑 IPA。同一份 Release 里可能有多个包，取 build 号最大的那个。"""
    ipas = [a for a in rel.get("assets", []) if a.get("name", "").endswith(".ipa")]
    if not ipas:
        raise FetchError(f"Release {rel.get('tag_name')} 里没有 .ipa 资产")

    def build_number(asset: dict) -> int:
        found = re.findall(r"build(\d+)", asset["name"])
        return int(found[-1]) if found else 0

    return max(ipas, key=build_number)


def signed_url(asset_api_url: str, token: str) -> str:
    """一次重定向解析出签名直链：后面每块都用它，不再带令牌（签名在查询串里）。"""
    req = urllib.request.Request(asset_api_url, headers={
        "Authorization": f"Bearer {token}",
        "Accept": "application/octet-stream",
        "Range": "bytes=0-0",
        "User-Agent": "neox-fetch-ipa",
    })
    with urllib.request.urlopen(req, timeout=TIMEOUT) as response:
        return response.geturl()


def _fetch_range(url: str, start: int, end: int) -> bytes:
    req = urllib.request.Request(url, headers={"Range": f"bytes={start}-{end}",
                                               "User-Agent": "neox-fetch-ipa"})
    try:
        with urllib.request.urlopen(req, timeout=TIMEOUT) as response:
            status = response.status
            body = response.read()
            content_range = response.headers.get("Content-Range", "")
    except urllib.error.HTTPError as error:            # 4xx/5xx：由调用方重试
        raise FetchError(f"HTTP {error.code}") from error
    except (urllib.error.URLError, http.client.HTTPException, OSError) as error:
        # 连接被掐断 / 半包 / 超时都算可重试：这条链路断过 75 秒
        raise FetchError(f"连接中断：{error}") from error
    want = end - start + 1
    if status == 206 and body and len(body) == want and content_range.startswith(f"bytes {start}-"):
        return body
    if status == 200:
        # 服务端忽略了 Range：整份文件回来了。上层必须从 0 重写，绝不 append。
        raise FetchError("range-ignored")
    raise FetchError(f"回应不对：status={status} len={len(body)} 期望 {want} range={content_range!r}")


PARALLEL_CHUNKS = int(os.environ.get("NEOX_DL_PAR", "8"))


def download(url: str, total: int, out: Path, chunk: int = CHUNK,
             retries: int = RETRIES, log=print) -> Path:
    """把 url 下到 out。

    两条路子：
      · **并行分片（默认，>4MB 时）** —— 这条链路单连接被限速且会断流，
        实测单流 10–30 KB/s，8 片并行 ≈143 KB/s，而且断一片不影响其它片；
      · 单流分块续传（小文件或并行失败时兜底）—— 一个 .part 单写者，按字节续传。

    无论哪条，最后只认一个事实：盘上字节数正好等于 total，否则报错不装作成功。
    """
    out = Path(out)
    if PARALLEL_CHUNKS > 1 and total > 4 << 20:
        try:
            import dl as _dl                       # 同目录的抗抖动下载器
            got = _dl.download(url, out, None, 3 << 20, PARALLEL_CHUNKS, None)
            if got.get("bytes") == total:
                log(f"并行 {PARALLEL_CHUNKS} 片下载完成：{total} 字节 · {got.get('kb_per_s')} KB/s")
                return out
            log(f"并行下载结果不对（{got}），退回单流续传")
        except Exception as error:                 # noqa: BLE001 - 并行只是加速，失败就退回
            log(f"并行下载失败（{type(error).__name__}: {error}），退回单流续传")

    out.parent.mkdir(parents=True, exist_ok=True)
    if out.exists() and out.stat().st_size > total:
        log(f"已有片段比总长还大（{out.stat().st_size} > {total}）：删掉重来")
        out.unlink()

    done = 0
    for start, end in chunks(total, chunk):
        have = out.stat().st_size if out.exists() else 0
        if have >= end + 1:                       # 这一段已经在盘上
            done = end + 1
            continue
        if have != start:                          # 片段不齐：从盘上真实位置续
            start = have
            if have >= total:
                break
            end = min(start + chunk, total) - 1
        body = None
        for attempt in range(1, retries + 1):
            try:
                body = _fetch_range(url, start, end)
                break
            except FetchError as error:
                if str(error) == "range-ignored":
                    if start == 0:
                        log("服务端不支持 Range：一次性读整份")
                        req = urllib.request.Request(url, headers={"User-Agent": "neox-fetch-ipa"})
                        with urllib.request.urlopen(req, timeout=TIMEOUT) as response:
                            body = response.read()
                            if len(body) != total:
                                raise FetchError(f"整份长度不对：{len(body)} != {total}") from None
                        out.write_bytes(body)
                        body = b""
                        break
                    log("服务端忽略了 Range：从 0 重下（不 append）")
                    out.write_bytes(b"")
                    start, end = 0, min(chunk, total) - 1
                    continue
                log(f"[{attempt}/{retries}] {start}-{end} 失败：{error}")
                if attempt == retries:
                    raise FetchError(f"{start}-{end} 重试 {retries} 次仍失败：{error}") from None
        if body:
            with out.open("ab") as handle:
                handle.write(body)
        done = end + 1
        log(f"\r{done}/{total}", end="")

    size = out.stat().st_size
    if size != total:
        raise FetchError(f"落盘长度 {size} 与声明 {total} 不一致")
    return out


def verify(path: Path) -> str:
    """验包：解压结构 + 出厂检查（check_ipa.py 才是判据）。返回它的结论行。"""
    with_path = Path(path)
    test = subprocess.run(["unzip", "-t", str(with_path)], capture_output=True, text=True)
    if test.returncode != 0:
        raise FetchError("zip 结构坏了（unzip -t 失败）：这包不能装，重新下")
    result = subprocess.run([sys.executable, str(ROOT / "scripts/check_ipa.py"), str(with_path)],
                            capture_output=True, text=True)
    if result.returncode != 0:
        raise FetchError("出厂检查没过：\n" + (result.stdout + result.stderr).strip())
    return (result.stdout.strip().splitlines() or ["检查通过"])[-1]


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description="从 GitHub Release 取最新 IPA 并验包")
    parser.add_argument("--repo", default=DEFAULT_REPO)
    parser.add_argument("--tag", default=None, help="默认最新 Release")
    parser.add_argument("--dest", default=str(DEFAULT_DEST))
    parser.add_argument("--token-file", default=str(DEFAULT_TOKEN_FILE))
    parser.add_argument("--check-only", metavar="IPA", default=None,
                        help="只验包，不下载（本地已有的包）")
    parser.add_argument("--force", action="store_true", help="本地已有同名包也重下")
    args = parser.parse_args(argv)

    try:
        if args.check_only:
            print(verify(Path(args.check_only)))
            return 0

        token = token_from(args)
        rel = release(args.repo, args.tag, token)
        asset = pick_asset(rel)
        dest = Path(args.dest) / asset["name"]

        if dest.exists() and not args.force:
            try:
                print(f"本地已有 {dest.name}：{verify(dest)}")
                return 0
            except FetchError as error:
                print(f"本地这份验不过（{error}），重下")

        part = dest.with_name(dest.name + ".part")
        print(f"{rel['tag_name']} · {asset['name']} · {asset['size'] / 1e6:.1f}MB → {dest}")
        url = signed_url(asset["url"], token)
        download(url, int(asset["size"]), part, log=lambda *a, **k: print(*a, **k, flush=True))
        print()
        print(verify(part))
        os.replace(part, dest)
        print(f"落地：{dest}")
        return 0
    except FetchError as error:
        print(f"取包失败：{error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
