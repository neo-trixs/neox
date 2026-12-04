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
VIEW = ROOT / "neox" / "DouyinFeedView.swift"
FEEDVIEW = VIEW.read_text(encoding="utf-8")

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
assert "struct DYAweme" not in FEEDVIEW, "DYAweme 不许再定义在 DouyinFeedView.swift"
aweme = (MODELS / "DYAweme.swift").read_text(encoding="utf-8")
assert "struct DYAweme" in aweme, "DYAweme 要在 Models/DYAweme.swift"
m = re.search(r"struct DYAweme[^{]*\{", aweme)
decl = m.group(0)
for proto in ["Identifiable", "Codable", "Equatable", "Sendable"]:
    assert proto in decl, "DYAweme 缺 %s（值语义 + 可跨 actor 传递）" % proto

# 视图文件里不许有「带 Codable 的 DY* 模型定义」
for hit in re.finditer(r"^(?:public |private |fileprivate )?struct (DY\w+)[^{]*\{", FEEDVIEW, re.M):
    line_end = FEEDVIEW.index("\n", hit.start())
    head = FEEDVIEW[hit.start():line_end]
    if "Codable" in head:
        raise AssertionError("%s 是模型，不许定义在 DouyinFeedView.swift" % hit.group(1))

print("ok layer boundary")
