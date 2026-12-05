#!/usr/bin/env python3
"""分层边界（取自 Telegram 的分层纪律：领域模型不许依赖 UI 框架）。

1. neox/Models/*.swift 只许 import Foundation（不许 SwiftUI / UIKit / Combine / WebKit）。
2. 领域模型不许再定义在视图文件里（DYAweme 只能住在 Models/）。
3. 模型必须是值语义 + Sendable（Codable/Equatable/Sendable 三件套），
   免得跨 actor 传递时又要 @unchecked。
4. 视图文件不许出现模型定义（struct 名以 DY 开头且声明了 Codable 的，必须在 Models/）。
"""
import pathlib, re

ROOT = pathlib.Path(__file__).resolve().parent.parent
MODELS = ROOT / "neox" / "Models"
# 视图层 = neox/ 下除 Models/ 外的全部 Swift（巨文件已拆成多个文件，不再只看单文件）
VIEW_FILES = sorted(f for f in (ROOT / "neox").rglob("*.swift") if MODELS not in f.parents)
assert VIEW_FILES, "neox/ 下要有视图层文件"
FEEDVIEW = "\n".join(f.read_text(encoding="utf-8") for f in VIEW_FILES)

files = sorted(MODELS.glob("*.swift"))
assert files, "neox/Models/ 下要有领域模型文件"

BANNED = ["import SwiftUI", "import UIKit", "import Combine", "import WebKit", "import AVKit"]
for f in files:
    src = f.read_text(encoding="utf-8")
    for b in BANNED:
        # 只看真实代码行：注释里提到 "import SwiftUI" 不算
        code = "\n".join(l for l in src.split("\n") if not l.strip().startswith("//"))
        assert b not in code, "%s 不许 %s（领域模型不依赖 UI 框架）" % (f.name, b)
    assert "import Foundation" in src, "%s 要显式 import Foundation" % f.name

# DYAweme 只住在 Models/
assert "struct DYAweme" not in FEEDVIEW, "DYAweme 不许再定义在视图文件里"
aweme = (MODELS / "DYAweme.swift").read_text(encoding="utf-8")
assert "struct DYAweme" in aweme, "DYAweme 要在 Models/DYAweme.swift"
m = re.search(r"struct DYAweme[^{]*\{", aweme)
decl = m.group(0)
for proto in ["Identifiable", "Codable", "Equatable", "Sendable"]:
    assert proto in decl, "DYAweme 缺 %s（值语义 + 可跨 actor 传递）" % proto

# 视图文件里不许有「带 Codable 的 DY* 模型定义」。
# 棘轮（ratchet）：历史遗留的模型仍嵌在非 Models/ 文件里，逐条记账；
# 不允许新增，清掉一条就要从名单里删掉，否则下面的 assert 会报「名单已过期」。
KNOWN_MODEL_DEBT = {
    "DYIMUser",                       # neox/DYNativeIM.swift
    "DYEmoji", "DYFriend",            # neox/DYExtrasModels.swift
    "DYInterestProfile",              # neox/DYRecommendEngine.swift
    "DYMediaItem", "DYMediaSource", "DYMediaFeed",  # neox/DYMediaSource.swift
    "DYForwardContact",               # neox/DouyinForwardPanel.swift
    "DYCachedNoticePage",             # neox/DYMessageModels.swift
    "DYFeedSession",                  # neox/DouyinVideoCache.swift
    "DYNotice",                       # neox/DouyinBridge+More.swift
}
found, new = set(), []
for f in VIEW_FILES:
    src = f.read_text(encoding="utf-8")
    for hit in re.finditer(r"^(?:public |private |fileprivate )?struct (DY\w+)[^{]*\{", src, re.M):
        line_end = src.index("\n", hit.start())
        head = src[hit.start():line_end]
        if "Codable" not in head:
            continue
        found.add(hit.group(1))
        if hit.group(1) not in KNOWN_MODEL_DEBT:
            ln = src[:hit.start()].count("\n") + 1
            new.append("%s:%d %s" % (f.name, ln, hit.group(1)))
assert not new, "模型不许定义在视图文件里（新违规）：\n  " + "\n  ".join(new)
stale = KNOWN_MODEL_DEBT - found
assert not stale, "这些模型已经不住在视图文件里了，从 KNOWN_MODEL_DEBT 删掉：%s" % sorted(stale)

print("ok layer boundary（模型债 %d 条，已记账）" % len(found))
