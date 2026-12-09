#!/usr/bin/env python3
"""判据：仓库里不许有「生成物」。

为什么要有这条 —— 这条判据是被两次真实事故逼出来的，两次都不是业务 bug：

  1. `test_danmaku_layout.py` 把 swiftc 的编译缓存建在仓库根（dir=ROOT），
     判据被中断就留下 `.danmaku-regression-*`；一次 `git add -A` 把 **404 个**
     编译缓存文件（module-cache / *.swiftmodule / 可执行）提进了仓库。
     症状不是"仓库变大"，而是 xcodebuild 报 `filename used twice`，整条构建红。
  2. `dist/media_feed.json` 是 155 条的旧产物，`neox/Resources/media_feed.json`
     是剪掉放不出来的条目之后的 57 条。两份同名文件、两种内容，谁是"真源"没人说得清。
  3. `node_modules/` 425 个文件被提交，而仓库里**连 package.json 都没有** ——
     版本不可复现，却看起来"依赖齐了"。

共同点：这些都是「机器生成的、可以随时重新生成的」东西。它们在仓库里的唯一效果，
是让下一次真出问题时，人先去怀疑它们。

判定规则（拦截清单，不是白名单）：
  · 目录：node_modules/ dist/ build/ .build/ __pycache__/ module-cache/ *.dSYM/
  · 文件：*.ipa *.pyc *.pcm *.swiftmodule *.xcresult *.xcarchive
  · 判据的临时目录：.danmaku-*/ .tracked-probe-*
白名单：node_modules 之外的 `Packages/NeoxCore/.build` 由 .gitignore 管，不在这里点。

Run: python3 scripts/test_repo_hygiene.py [-v]
"""

from __future__ import annotations

import subprocess
import sys
import unittest
from fnmatch import fnmatch
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# 目录名出现在路径的任意一段就算命中
DIR_RULES = ("node_modules", "dist", "build", ".build", "__pycache__",
             "module-cache", "DerivedData", "xcuserdata")
SUFFIX_RULES = (".ipa", ".pyc", ".pcm", ".swiftmodule", ".xcresult",
                ".xcarchive", ".dSYM")
NAME_RULES = (".DS_Store",)

# 有人会问「build/ 是不是有例外」：没有。build_unsigned_ipa.sh 第一行就 rm -rf build dist，
# 说明它们本来就是可丢弃的；谁要留就留成文档或配置，不要留成产物。


def tracked_files() -> list[str]:
    """仓库里被跟踪的路径。quotePath=false：中文文件名不能变成 \345\233\276 那种转义。"""
    result = subprocess.run(["git", "-c", "core.quotePath=false", "ls-files"],
                            cwd=ROOT, capture_output=True, text=True, check=True)
    return [line for line in result.stdout.splitlines() if line]


def violations(paths: list[str]) -> list[str]:
    bad = []
    for path in paths:
        parts = path.split("/")
        if any(part in DIR_RULES for part in parts[:-1]) and parts[0] != "Packages":
            bad.append(f"{path}（{next(p for p in parts[:-1] if p in DIR_RULES)}/ 是生成目录）")
            continue
        # 文件后缀，以及「目录本身带后缀」的形态（X.dSYM/Contents/…）
        if any(part.endswith(suffix) for part in parts for suffix in SUFFIX_RULES):
            bad.append(f"{path}（{next(s for s in SUFFIX_RULES if path.endswith(s) or any(p.endswith(s) for p in parts))} 是生成物）")
            continue
        if any(fnmatch(parts[-1], name) for name in NAME_RULES):
            bad.append(f"{path}（{parts[-1]} 是系统垃圾）")
            continue
        if any(fnmatch(part, ".danmaku-*") or fnmatch(part, ".tracked-probe-*")
               for part in parts):
            bad.append(f"{path}（判据临时目录残留）")
    return bad


class RepoHygieneTests(unittest.TestCase):
    def test_no_generated_output_is_tracked(self):
        bad = violations(tracked_files())
        self.assertEqual(bad, [], "这些东西是生成物，重新生成即可，不该被跟踪：\n  "
                         + "\n  ".join(bad[:20])
                         + (f"\n  …… 共 {len(bad)} 条" if len(bad) > 20 else ""))

    def test_rules_catch_known_incidents(self):
        """判据自己也要被验：上两次事故的路径形态必须能抓住。"""
        cases = [
            ".danmaku-regression-1eqqbbld/module-cache/Foundation-2GBHS8US664OT.swiftmodule",
            "dist/media_feed.json",
            "node_modules/css-select/lib/attributes.js",
            # 夹具故意不写 `neox/` 前缀：元判据 test_gate_paths 会把它当真实路径去核对
            "App.app/Frameworks/X.framework/X.dSYM/Contents/Info.plist",
            "build/neox.build/Release/x.pcm",
            "plugins/scripts/.tracked-probe-0f2ab23453d4",
        ]
        bad = violations(cases)
        self.assertEqual(len(bad), len(cases), f"漏抓：{set(cases) - set(b.split('（')[0] for b in bad)}")

    def test_source_layout_still_passes(self):
        """反向：正常情况下不该误报（真实源码/文档/配置全部放行）。"""
        cases = [
            "neox/DYDiscoverScreen.swift",
            "scripts/test_repo_hygiene.py",
            "docs/build-unsigned-ipa.md",
            "config/neo-media-sources.json",
            "Packages/NeoxCore/Sources/NeoxCore/DYProxyPool.swift",
            "neox/Resources/media_feed.json",
            "package.json",
            "package-lock.json",
        ]
        self.assertEqual(violations(cases), [])


if __name__ == "__main__":
    unittest.main(verbosity=2, argv=[sys.argv[0]])
