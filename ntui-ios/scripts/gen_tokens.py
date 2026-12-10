#!/usr/bin/env python3
"""生成 iOS 侧 nt-ui 设计 token（Swift），并同步测试夹具。

真源链：crates/neo-design-tokens (Rust) → design-tokens.json (导出物)
        → 本脚本 → NtUI/Sources/NtUI/Tokens/NtGeneratedTokens.swift

用法：
    python3 app/ios/mobile/scripts/gen_tokens.py --write   # 重写生成物 + 夹具
    python3 app/ios/mobile/scripts/gen_tokens.py --check   # 只对账，不一致 rc=1

判据（L1 门）：生成物 digest == 真源 canonical json digest；Swift 侧
TokenParityTests 再逐槽位断言，双层防漂移。
"""
from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path

IOS_ROOT = Path(__file__).resolve().parents[1]
# 真源候选（按序取第一个存在的）：
#   ① Neo 仓：crates/neo-design-tokens 的导出物
#   ② neox 仓（CI 镜像）：ntui-ios/tokens/design-tokens.json（Neo 仓的字节副本）
#   ③ 本目录内 tokens/（镜像脚本写入的位置）
def _up(n: int, rel: str) -> Path | None:
    """向上 n 层再拼相对路径；层级不够时返回 None（镜像目录可能更浅）。"""
    parents = IOS_ROOT.parents
    return parents[n - 1] / rel if len(parents) >= n else None


_CANDIDATES = [
    _up(3, "app/macos/desktop/neox/design-tokens.json"),  # Neo 仓（真源）
    _up(1, "tokens/design-tokens.json"),                   # neox 仓镜像位
    IOS_ROOT / "tokens/design-tokens.json",                # 兜底：包内
]
_CANDIDATES = [p for p in _CANDIDATES if p is not None]
SOURCE = next((p for p in _CANDIDATES if p.exists()), _CANDIDATES[0])
REPO_ROOT = IOS_ROOT.parents[2] if len(IOS_ROOT.parents) > 2 else IOS_ROOT.parent
OUT_SWIFT = IOS_ROOT / "NtUI/Sources/NtUI/Tokens/NtGeneratedTokens.swift"
OUT_FIXTURE = IOS_ROOT / "NtUI/Tests/NtUITests/Fixtures/design-tokens.json"

HEADER = """// NtGeneratedTokens.swift —— 生成物，勿手改。
//
// 真源：crates/neo-design-tokens (Rust) → app/macos/desktop/neox/design-tokens.json
// 再生成：python3 app/ios/mobile/scripts/gen_tokens.py --write
// 对账：  python3 app/ios/mobile/scripts/gen_tokens.py --check
//      + NtUITests/TokenParityTests（逐槽位断言）
//
// 纪律（与 Rust 侧 L1 门同源）：本文件是 Primitive 层。组件只许消费
// `NtTheme`（Semantic 层）；直引本文件即第二套值，判红。

import Foundation

public enum NtToken {{
    /// design-tokens.json 的 schema 版本
    public static let schema = {schema}
    /// canonical json 的 sha256（对账锚点）
    public static let digest = "{digest}"

    // MARK: - Primitive · 语义色（路由到 NtTheme 后才可用）

    public enum Palette {{
        public enum Light {{
{light}
        }}

        public enum Dark {{
{dark}
        }}
    }}

    // MARK: - Primitive · 品牌渐变（模式无关）

    public enum Gradient {{
        public static let nucleus: [String] = [{nucleus}]
    }}

    // MARK: - Primitive · 几何 / 间距 / 动效

    public enum Radius {{
{radius}
        /// 结构分隔线（retina 上 = 1 物理 px）
        public static let hairline: Double = {hairline}
    }}

    public enum Space {{
{space}
    }}

    public enum Motion {{
{motion}
    }}

    // MARK: - Primitive · 字号阶 / 缓动

    public struct TypeStep: Sendable, Equatable {{
        public let name: String
        public let size: Double
        public let lineHeight: Double
        public let trackingEm: Double
    }}

    public enum Typography {{
{typesteps}
        public static let scale: [TypeStep] = [caption, label, bodySm, body, bodyLg, heading3, heading2, heading1, display]
    }}

    /// cubic-bezier 控制点（x1, y1, x2, y2）。消费方：NtMotion.animation(for:)
    public enum Ease {{
{ease}
    }}
}}
"""


def canonical_digest(doc: dict) -> str:
    payload = json.dumps(doc, sort_keys=True, separators=(",", ":"), ensure_ascii=False)
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()[:16]


def camel(name: str) -> str:
    head, *rest = name.replace("_", "-").split("-")
    return head + "".join(p[:1].upper() + p[1:] for p in rest)


def swift_str(value: str) -> str:
    return json.dumps(value, ensure_ascii=False)


def emit(doc: dict) -> str:
    sem = doc["semantic"]
    light = "\n".join(
        f"            public static let {k} = {swift_str(v)}" for k, v in sem["light"].items()
    )
    dark = "\n".join(
        f"            public static let {k} = {swift_str(v)}" for k, v in sem["dark"].items()
    )
    radius = "\n".join(
        f"        public static let {k}: Double = {float(v):g}"
        for k, v in doc["radius_px"].items()
    )
    space = "\n".join(
        f"        public static let {k}: Double = {float(v):g}" for k, v in doc["space_px"].items()
    )
    motion = "\n".join(
        f"        public static let {k}: Double = {float(v):g}" for k, v in doc["motion"].items()
    )
    typesteps = "\n".join(
        f"        public static let {camel(step['name'])} = TypeStep("
        f"name: {swift_str(step['name'])}, size: {float(step['size_px']):g}, "
        f"lineHeight: {float(step['line_height_px']):g}, "
        f"trackingEm: {float(step.get('tracking', 0.0)):g})"
        for step in doc["type_scale"]
    )
    easings = {}
    for slot, value in doc.get("css_slots", {}).items():
        if value.startswith("cubic-bezier("):
            nums = [float(x) for x in value[len("cubic-bezier(") : -1].split(",")]
            easings[slot.replace("--ease-", "")] = nums
    ease = "\n".join(
        f"        public static let {camel('ease-' + k)}: [Double] = [{', '.join(f'{n:g}' for n in v)}]"
        for k, v in easings.items()
    )
    hairline = 0.5
    for slot, value in doc.get("css_slots", {}).items():
        if slot == "--hairline-px" and value.endswith("px"):
            hairline = float(value[:-2])

    return HEADER.format(
        schema=doc["schema"],
        digest=canonical_digest(doc),
        light=light,
        dark=dark,
        nucleus=", ".join(swift_str(v) for v in doc["gradient"]["nucleus"]),
        radius=radius,
        space=space,
        motion=motion,
        typesteps=typesteps,
        ease=ease,
        hairline=f"{hairline:g}",
    )


def main() -> int:
    ap = argparse.ArgumentParser()
    group = ap.add_mutually_exclusive_group(required=True)
    group.add_argument("--write", action="store_true")
    group.add_argument("--check", action="store_true")
    ap.add_argument("--source", help="覆盖真源路径（默认按候选列表自动探测）")
    ap.add_argument("--quiet", action="store_true")
    args = ap.parse_args()

    source = Path(args.source) if args.source else SOURCE
    if not source.exists():
        print(f"source missing: {source}", file=sys.stderr)
        return 2
    doc = json.loads(source.read_text(encoding="utf-8"))
    swift = emit(doc)
    fixture = json.dumps(doc, ensure_ascii=False, indent=2, sort_keys=True) + "\n"

    if args.write:
        OUT_SWIFT.parent.mkdir(parents=True, exist_ok=True)
        OUT_FIXTURE.parent.mkdir(parents=True, exist_ok=True)
        OUT_SWIFT.write_text(swift, encoding="utf-8")
        OUT_FIXTURE.write_text(fixture, encoding="utf-8")
        if not args.quiet:
            print(f"source  {source}")
            print(f"wrote   {OUT_SWIFT}  digest={canonical_digest(doc)}")
            print(f"wrote   {OUT_FIXTURE}")
        return 0

    problems = []
    if not args.quiet:
        print(f"source  {source}  digest={canonical_digest(doc)}")
    if not OUT_SWIFT.exists():
        problems.append(f"missing {OUT_SWIFT}")
    elif OUT_SWIFT.read_text(encoding="utf-8") != swift:
        problems.append(f"stale {OUT_SWIFT} — run --write")
    if not OUT_FIXTURE.exists():
        problems.append(f"missing {OUT_FIXTURE}")
    elif OUT_FIXTURE.read_text(encoding="utf-8") != fixture:
        problems.append(f"stale {OUT_FIXTURE} — run --write")
    for p in problems:
        print(p, file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    raise SystemExit(main())
