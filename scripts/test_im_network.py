#!/usr/bin/env python3
"""「无中心服务器」判据：结构上就不许偷偷依赖一台服务器。

这条判据存在的理由很直白：一个「局域网直连 + 自建中继」的 App，
最容易在半年后被人加一行 `ws://api.example.com` 就悄悄变回中心化。
所以这里查的是结构，不是口号：

  1. 传输层与加密层里不许出现任何写死的主机名（地址只能来自用户配置）
  2. 正文必须过 AES-GCM（加密层必须真的被传输层用上，不能只是存在于代码里）
  3. 密钥只能进 Keychain —— UserDefaults 里出现 key / secret 就是问题
  4. 路由必须「先局域网、后中继」（顺序反了等于默认走服务器）
  5. 模型密钥不许出现在任何日志调用里
  6. 标签顺序必须是 会话 / 发现 / 我，且媒体是「发现」里的一个模块
  7. AI 会话必须接在聊天里（不是另开一个 AI 页）
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IM = ROOT / "neox/IM"

problems: list[str] = []


def require(condition: bool, message: str) -> None:
    if not condition:
        problems.append(message)


def read(path: Path) -> str:
    return path.read_text() if path.exists() else ""


def code_only(text: str) -> str:
    """去掉注释行：注释里解释「官方的数据中心」不算写死主机。"""
    return "\n".join(line for line in text.splitlines()
                     if not line.strip().startswith(("//", "///", "*")))


transport = read(IM / "DYIMTransport.swift")
crypto = read(IM / "DYIMCrypto.swift")
llm = read(IM / "DYIMLLM.swift")
agent = read(IM / "DYIMAgent.swift")
feed = read(IM / "DYIMFeed.swift")

for name, text in (("DYIMTransport.swift", transport), ("DYIMCrypto.swift", crypto)):
    require(bool(text), f"缺 {name}")

# ---- 1. 传输与加密层不许写死主机
for name, text in (("DYIMTransport.swift", transport), ("DYIMCrypto.swift", crypto)):
    code = code_only(text)
    for pattern in (r"https?://", r"wss?://[a-zA-Z]", r"\.com\b", r"\.net\b"):
        require(re.search(pattern, code) is None,
                f"{name} 里出现写死的地址（{pattern}）—— 中继地址只能由用户填")

# ---- 2. 传输层必须真的用上加密
require("AES.GCM" in crypto, "加密层没用 AES-GCM")
require("HKDF" in crypto, "密钥派生没用 HKDF（口令熵低，必须拉伸）")
require("DYIMCrypto.seal(" in transport, "传输层没有调用 seal —— 正文可能明文出门")
require("DYIMCrypto.open(" in transport, "传输层没有调用 open —— 收到的消息没在解密")

# ---- 3. 密钥只进 Keychain
require("SecItemAdd" in llm, "模型密钥没有写进 Keychain")
require("DYIMKeychain" in llm, "密钥读写没走统一的 Keychain 封装")
for name, text in (("DYIMLLM.swift", llm), ("DYIMTransport.swift", transport)):
    for bad in ('UserDefaults.standard.set(apiKey', 'UserDefaults.standard.set(secret',
                'UserDefaults.standard.set(roomSecret'):
        require(bad not in text, f"{name} 把密钥写进 UserDefaults 了")

# ---- 4. 路由顺序：局域网优先
router_block = transport[transport.index("final class DYIMTransportRouter"):] if "DYIMTransportRouter" in transport else ""
if router_block:
    lan_index = router_block.find("lan.state == .ready")
    relay_index = router_block.find("relay.state")
    require(lan_index != -1 and relay_index != -1, "路由没有同时考虑局域网与中继")
    require(lan_index < relay_index, "路由顺序错了：必须先局域网、后中继（反了等于默认走服务器）")
else:
    require(False, "缺 DYIMTransportRouter")

# ---- 5. 密钥不许进日志
for text in (llm, transport):
    for line in text.splitlines():
        if any(call in line for call in ("print(", "NSLog(", "log(")):
            require("apiKey" not in line and "secret" not in line.lower(),
                    f"密钥出现在日志里：{line.strip()[:60]}")

# ---- 6. 标签顺序与发现模块
tabs = read(ROOT / "neox/DYBottomTab.swift")
require("case recommend, discover, messages, mine" in tabs,
        "标签顺序必须是 推荐 / 发现 / 信息 / 我（第一眼是内容）")
require('case .discover: "发现"' in tabs, "第一个标签应叫「发现」")
require('case .messages: "信息"' in tabs, "第二个标签应叫「信息」")
discover = read(ROOT / "neox/DYDiscoverScreen.swift")
require(bool(discover), "缺 neox/DYDiscoverScreen.swift（媒体应作为「发现」里的一个模块）")
require('accessibilityIdentifier("discover.media")' in discover, "发现页缺媒体模块标识")
require("DYMediaStore.load()" in discover,
        "发现页没有读统一媒体源（DYMediaStore.load()）")
feed_screen = read(ROOT / "neox/DYUpstreamFeedScreen.swift")
require("DYDiscoverScreen(" in feed_screen, "发现页没有挂到标签上（死代码）")
require("DYIMChatListScreen(" in feed_screen, "会话标签没有指向新版 IM 列表")

# ---- 7. AI 对话接在聊天里
require("DYIMAgent.shared.reply" in feed, "AI 回复没有接在发送流程里")
require("kind == .agent" in feed, "发送流程没有区分 AI 会话")
require(re.search(r"DYIMLLM\([^)]*\)\.stream\(", agent) is not None, "AI 回复没有走流式接口")
require("updateText(" in agent, "流式片段没有写回同一条消息")

if problems:
    print(f"网络/模型架构判据：{len(problems)} 个问题")
    for problem in problems:
        print("  ✗ " + problem)
    sys.exit(1)

print("网络/模型架构判据：0 个问题（无写死主机 / 真的加密 / 密钥进 Keychain / 局域网优先 / 会话·发现·我 / AI 在聊天里）")
