#!/usr/bin/env python3
"""IM 架构判据：状态只有一处可写、变更只走事务、表现层数据包必须被用、媒体本地优先。

吸收 Telegram-iOS 的架构判断（Engine / PresentationData / MediaBox / Transaction），
换来四条可以机器检查的规矩 —— 否则「架构」只是文档里的一句话：

  1. **单一写者**：`var conversations` / `var messages` 只许出现在 DYIMStore 里
  2. **事务制**：DYIMStore 的写入口是 `perform(`，且事务类型带增/改/删三类字段
  3. **表现层数据包**：DYIMPresentation 同时含 strings + metrics + color 取法，
     视图要能只靠它拿到颜色与文案（不再各自摸 DYTelegram 或裸数字）
  4. **媒体本地优先**：DYIMMediaPipeline 必须先查本地（localPath / DYVideoCache）再回远程，
     且顺序在代码里可验证（local 分支在 remote 分支之前）
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
IM = ROOT / "neox/IM"
MODELS_DIR = ROOT / "neox/Models"

problems: list[str] = []


def require(condition: bool, message: str) -> None:
    if not condition:
        problems.append(message)


# 领域模型按分层纪律住在 neox/Models/（test_layer_boundary 会盯），其余三件在 neox/IM/
files = {path.name: path.read_text() for path in IM.glob("*.swift")}
files["DYIMModels.swift"] = (MODELS_DIR / "DYIMModels.swift").read_text()
require(files != {}, "neox/IM/ 下没有任何文件（架构层没落地）")

joined = "\n".join(files.values())

# ---- 1. 单一写者：模型数组只在 store 里声明
for name, text in files.items():
    if name == "DYIMStore.swift":
        continue
    # 只认「存起来」的声明；`var messages: [X] { ... }` 这种计算属性是在读快照，允许
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.endswith("{") or " { " in stripped:
            continue
        declaration = re.match(r"(?:private\s+)?var\s+(conversations|messages)\b", stripped)
        if declaration:
            problems.append(f"{name} 自己声明了可变 {declaration.group(1)} —— 状态只能由 DYIMStore 持有")

store = files.get("DYIMStore.swift", "")
require("private var conversations" in store, "DYIMStore 没把 conversations 声明成 private（外部就能改）")
require("private var messages" in store, "DYIMStore 没把 messages 声明成 private")
require("@MainActor" in store, "DYIMStore 应限定在主线程（否则事务投递与 UI 读写竞争）")

# ---- 2. 事务制
require("func perform(" in store, "DYIMStore 缺 perform( 写入口 —— 变更必须走事务")
require("func deliver(" in store, "DYIMStore 缺 deliver( —— 事务要投递给订阅者")
models = files.get("DYIMModels.swift", "")
for field in ("insertedConversations", "updatedConversations", "deletedConversations",
              "insertedMessages", "updatedMessages", "deletedMessages", "orderChanged"):
    require(field in models, f"DYIMTransaction 缺字段 {field}（不吃增/改/删三类就没法增量刷新）")
require("func merged(with" in models, "DYIMTransaction 缺合并（多笔变更要能合成一笔投递）")

# ---- 3. 表现层数据包
presentation = files.get("DYIMPresentation.swift", "")
for piece in ("struct DYIMStrings", "struct DYIMMetrics", "struct DYIMPresentation",
              "func color(", "func timeLabel(", "EnvironmentValues", "dyIMPresentation"):
    require(piece in presentation, f"表现层数据包缺 {piece}")
require("DYTelegram.List.avatarSize" in presentation and "DYTelegram.Bubble.cornerRadius" in presentation,
        "度量应从 DYTelegram 令牌推导，不要另抄一套数字")
# 相对时间必须由展示层算：代码里（不含注释）不许出现写死的「昨天」文案
for name, text in files.items():
    if name == "DYIMPresentation.swift":
        continue
    code_only = "\n".join(line for line in text.splitlines()
                          if not line.strip().startswith(("//", "///", "*")))
    require("昨天" not in code_only, f"{name} 的代码里出现写死的「昨天」—— 相对时间应由展示层算")

# ---- 4. 媒体本地优先
media = files.get("DYIMMediaPipeline.swift", "")
require("DYVideoCache.localURL" in media, "媒体管线没复用视频缓存（聊天里的视频应与播放器共用一份缓存）")
first_local = media.find("origin: .local")
first_remote = media.find("origin: .remote")
require(first_local != -1 and first_remote != -1, "媒体管线缺 local/remote 两种来源")
require(first_local < first_remote, "媒体管线先远程后本地 —— 必须本地优先，否则聊天里的视频每次都要下载")
require("FileManager.default.fileExists" in media, "本地文件要用 fileExists 验真，不能只信路径字段")

# ---- 5. 投递状态是模型的一部分（不许做成视图里的临时变量）
state_block = re.search(r"enum DYIMChatMessageState[^{]*\{(.*?)\n\}", models, re.S)
require(state_block is not None, "缺 DYIMChatMessageState 枚举")
if state_block:
    declared = set(re.findall(r"\b(draft|sending|sent|delivered|failed)\b", state_block.group(1)))
    for state in ("draft", "sending", "sent", "delivered", "failed"):
        require(state in declared, f"投递状态缺 {state}（Telegram 的信任感就靠这套小状态）")

# ---- 6. T6：协议层入口必须经桥 + store 入口，不许在界面层另存一份状态
bridge_path = IM / "DYIMBridge.swift"
require(bridge_path.exists(), "缺 neox/IM/DYIMBridge.swift（协议层 → 界面层的桥）")
if bridge_path.exists():
    bridge = bridge_path.read_text()
    require("import Foundation" in bridge, "桥只该依赖 Foundation（不拖 UIKit，才编得动、测得动）")
    # 只看代码行：注释里解释「原生协议文件顶着 UIKit」不算依赖
    bridge_code = "\n".join(line for line in bridge.splitlines()
                            if not line.strip().startswith(("//", "///", "*")))
    for forbidden in ("import SwiftUI", "import UIKit", "import WebKit"):
        require(forbidden not in bridge_code, f"桥里出现 {forbidden} —— 映射逻辑不该依赖 UI 框架")
    require("protocol DYIMWireConversation" in bridge, "桥要用 wire 视图协议隔离协议层类型")
    require("extension DYIMConversation: DYIMWireConversation" in bridge,
            "真实协议类型要用 extension 满足 wire 视图（这样测试能用桩跑同一份映射）")
    require("func chat(" in bridge and "func message(" in bridge, "桥缺会话/消息映射函数")
require("func applyWire(" in store, "DYIMStore 缺 applyWire —— 协议层数据没有入口进事务")
require("func applyWireMessages(" in store, "DYIMStore 缺 applyWireMessages —— 单个会话的消息进不来")
require("DYIMBridge.chat(" in store and "DYIMBridge.message(" in store,
        "applyWire* 必须走桥做映射，不能在 store 里另写一套字段映射")

# ---- 7. T2/T3：界面必须只读快照、只吃 presentation，而且必须真的挂得上（不是死代码）
list_screen = IM / "DYIMChatListScreen.swift"
chat_screen = IM / "DYIMChatScreen.swift"
for screen in (list_screen, chat_screen):
    require(screen.exists(), f"缺 {screen.name}")
if list_screen.exists() and chat_screen.exists():
    for screen in (list_screen, chat_screen):
        code = screen.read_text()
        # 视图不许另存一份状态：状态只在 store 里。
        # 只认「存起来」的写法（@State 或带初值的属性）；计算属性（读快照）是允许的。
        for pattern in (r"@State[^\n]*var (conversations|messages)\b",
                        r"var (conversations|messages)\s*:[^\n=]*=\s*\["):
            require(re.search(pattern, code) is None,
                    f"{screen.name} 自己存了消息/会话数组 —— 状态只许在 DYIMStore")
        require("conversationSnapshot()" in code or "messagesSnapshot(" in code,
                f"{screen.name} 没有从 store 快照读数据")
        # 颜色与度量走 presentation，不许裸写十六进制或圆角数字
        require("Color(hex:" not in code, f"{screen.name} 里出现裸十六进制颜色 —— 必须走 presentation")
        require("presentation.metrics" in code, f"{screen.name} 没有用 presentation.metrics 的度量")
    chat = chat_screen.read_text()
    require("DYIMFeed.shared.send" in chat or "feed.send(" in chat,
            "聊天页没有把发送交给 DYIMFeed —— 视图不该自己发网络请求")
    require("im.send" in chat and "im.composer" in chat, "聊天页缺输入栏/发送按钮的可测标识")

# 会话页入口现在在「我 → 信息」（设置页不再承担导航）：钉住"有人能打开它"，防死代码
mine_screen = ROOT / "neox/DYMineScreen.swift"
host = ROOT / "neox/DYUpstreamFeedScreen.swift"
require(".dyOpenMessages" in mine_screen.read_text(encoding="utf-8"),
        "「我」里没有信息入口（新版会话页会变成死代码）")
require("DYIMChatListScreen(" in host.read_text(encoding="utf-8"),
        "宿主页没有把消息入口指向 DYIMChatListScreen")

print(f"IM 架构判据：{len(files)} 个文件，{len(problems)} 个问题")
for problem in problems:
    print("  ✗ " + problem)
sys.exit(0 if not problems else 1)
