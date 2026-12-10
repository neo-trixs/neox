#!/usr/bin/env python3
"""判据：源协议 —— 一个源要「存在」，先过清单校验。

来源：三份参考实现（小果影视 guoapp / i短剧 iDuanJu / one-api）的交集
——源是可插拔的，但插进来之前必须声明边界、由宿主校验。

钉四件事（对应 docs/decisions/002-source-protocol.md）：
 1. 清单模型存在：id / name / kind / domains / feedURL / playURL / sha256 / signature；
 2. validate() 会拒绝：缺名字、没域名、域名写路径、sha256 长度不对、取数入口不是 https；
 3. 域名白名单可判定（allows），子域按后缀匹配；
 4. 无源无板块：装源入口走的是这条校验，而不是"填个 URL 就进列表"。
"""

from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MANIFEST = ROOT / "neox/Models/DYSourceManifest.swift"
STORE = ROOT / "neox/DYRemoteSourceStore.swift"
DOC = ROOT / "docs/decisions/002-source-protocol.md"

problems: list[str] = []

if not MANIFEST.exists():
    problems.append("缺 neox/Models/DYSourceManifest.swift：源协议没有落地")
else:
    body = MANIFEST.read_text(encoding="utf-8")
    for field in ("var id", "var name", "var kind", "var domains",
                  "var feedURL", "var playURL", "var sha256", "var signature"):
        if field not in body:
            problems.append(f"清单缺字段 {field}")
    for rule, why in (
        ('problems.append("缺 id")', "validate 没查 id"),
        ('problems.append("缺名称")', "validate 没查名称"),
        ("domains.isEmpty", "validate 没查域名白名单"),
        ("sha.count != 64", "validate 没查内容哈希长度"),
        ('!url.hasPrefix("https://")', "validate 没要求 https"),
    ):
        if rule not in body:
            problems.append(why)
    if "func allows(" not in body or "hasSuffix" not in body:
        problems.append("没有域名白名单判定（allows），子域也没覆盖")

if not DOC.exists():
    problems.append("缺 docs/decisions/002-source-protocol.md（三仓交集与取舍要留档）")


# ---- 接线：装源路径必须真的过清单校验（不能"填个地址就进列表"）
if not STORE.exists():
    problems.append("缺 DYRemoteSourceStore.swift")
else:
    store = STORE.read_text(encoding="utf-8")
    for need, why in (
        ("DYSourceManifest(", "装源没有生成清单"),
        ("probe.validate()", "装源没有调用 validate：清单只是摆设"),
        ("contentHash", "源没有记录内容哈希（换内容发现不了）"),
    ):
        if need not in store:
            problems.append(why)

if problems:
    print(f"源协议判据：{len(problems)} 个问题")
    for p in problems:
        print("  ✗ " + p)
    sys.exit(1)
print("源协议判据：清单四要素 + validate 五条拒绝 + 域名白名单（子域后缀匹配）")
