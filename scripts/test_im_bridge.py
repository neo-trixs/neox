#!/usr/bin/env python3
"""协议层 → 界面层的桥（T6）判据：真编译、真跑，不是只读文本。

`neox/DYNativeIM.swift` 顶着 UIKit/WebKit，本机编译不了整份；
但桥（`neox/IM/DYIMBridge.swift`）只依赖 Foundation 与两个 wire 协议——
所以这里用**桩类型**顶替协议层（字段名与真实类型一致），把映射逻辑编出来跑一遍。

验的是这些容易错、错了又很隐蔽的点：
  - 未读数 = badge - readBadge（协议原样），不是猜
  - 最后一条由对方发出 + 未读 ⇒ hasAttention
  - aweType/aweme_type → 视频/图片；content 里的 URL → 附件来源
  - 系统提示消息保留为 .system，不可见消息（type ≥ 50000）返回 nil
  - 时间从毫秒转秒（协议是 createdMS）
"""

from __future__ import annotations

import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MODELS = ROOT / "neox/Models/DYIMModels.swift"
BRIDGE = ROOT / "neox/IM/DYIMBridge.swift"

HARNESS = r'''
import Foundation

// 桩：字段名与 neox/DYNativeIM.swift 的真实类型一致（这里只放桥用到的部分）
struct DYIMConversation {
    let id: String; let name: String; let avatar: String; let type: Int
    let badge: Int; let readBadge: Int; let pinned: Bool; let muted: Bool
    let peerSec: String; let last: DYIMMessage?
}
struct DYIMMessage {
    let serverID: UInt64; let type: Int; let createdMS: UInt64
    let content: String; let secSender: String; let isSystem: Bool
}

var failures = 0
func check(_ condition: Bool, _ name: String) {
    if !condition { failures += 1; print("FAIL " + name) }
}

// 1) 会话：未读数、群聊、置顶
let group = DYIMConversation(id: "c1", name: "群一", avatar: "https://a/x.jpg", type: 2,
                             badge: 5, readBadge: 2, pinned: true, muted: false,
                             peerSec: "", last: nil)
let chat = DYIMBridge.chat(from: group, last: group.last, me: 7)
check(chat.unreadCount == 3, "未读数应等于 badge - readBadge")
check(chat.kind == .group, "type=2 是群聊")
check(chat.isPinned, "置顶要带过来")
check(chat.avatarURL == "https://a/x.jpg", "头像要带过来")

// 2) 视频消息：kind / 附件 / 时间单位
let videoJSON = #"{"aweType": 2, "video": {"url": "https://v/1.mp4"}, "desc": "看这个"}"#
let videoMsg = DYIMMessage(serverID: 11, type: 7, createdMS: 1_700_000_000_000,
                           content: videoJSON, secSender: "peer", isSystem: false)
if let message = DYIMBridge.message(from: videoMsg, me: 7, conversationID: "c1") {
    check(message.kind == .video, "aweType=2 应判为视频")
    check(message.author == .peer, "对方发的消息作者是 peer")
    check(message.attachment?.source == .video, "附件来源应是 video")
    check(message.attachment?.remoteURL == "https://v/1.mp4", "附件要取到视频地址")
    check(abs(message.sentAt - 1_700_000_000) < 0.001, "createdMS 要转成秒")
    check(message.previewText == "[视频]", "视频在列表里的预览是 [视频]")
} else {
    check(false, "视频消息不该被过滤掉")
}

// 3) 系统提示：保留，且不当作我发的
let systemJSON = #"{"tips":"对方回复前只能发一条"}"#
let sysMsg = DYIMMessage(serverID: 12, type: 1, createdMS: 1_700_000_001_000,
                         content: systemJSON, secSender: "", isSystem: true)
if let message = DYIMBridge.message(from: sysMsg, me: 7, conversationID: "c1") {
    check(message.author == .system, "系统提示的作者应是 system")
    check(message.text == "对方回复前只能发一条", "系统提示要取到文案")
} else {
    check(false, "系统提示不该被过滤掉")
}

// 4) 不可见消息：type ≥ 50000 直接丢
let hidden = DYIMMessage(serverID: 13, type: 60000, createdMS: 0,
                         content: "{}", secSender: "", isSystem: false)
check(DYIMBridge.message(from: hidden, me: 7, conversationID: "c1") == nil, "特殊类型消息应被过滤")

// 5) 单聊 + 最后一条是对方发的 + 未读 ⇒ hasAttention，预览取最后一条文案
let peerMsg = DYIMMessage(serverID: 21, type: 7, createdMS: 1_700_000_002_000,
                          content: #"{"text":"在吗"}"#, secSender: "peer", isSystem: false)
let direct = DYIMConversation(id: "c2", name: "单聊", avatar: "", type: 1,
                              badge: 1, readBadge: 0, pinned: false, muted: false,
                              peerSec: "p1", last: peerMsg)
let chat2 = DYIMBridge.chat(from: direct, last: direct.last, me: 7)
check(chat2.kind == .direct, "type=1 是单聊")
check(chat2.preview == "在吗", "预览应取最后一条消息")
check(chat2.hasAttention, "对方发的未读消息要标注意")
check(chat2.avatarURL == nil, "空头像应为 nil 而不是空串")

print(failures == 0 ? "PASS im bridge: 未读/群单聊/视频附件/系统提示/过滤/预览" : "BRIDGE FAILED \(failures)")
exit(failures == 0 ? 0 : 1)
'''


def main() -> int:
    for path in (MODELS, BRIDGE):
        if not path.exists():
            print(f"缺文件：{path}")
            return 2
    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        harness = tmp_path / "main.swift"
        harness.write_text(HARNESS)
        binary = tmp_path / "bridge-tests"
        build = subprocess.run(["swiftc", str(MODELS), str(BRIDGE), str(harness), "-o", str(binary)],
                               capture_output=True, text=True, timeout=300)
        if build.returncode != 0:
            errors = [line for line in build.stderr.splitlines() if "error:" in line]
            print("编译失败：\n  " + "\n  ".join(errors[:6] or [build.stderr[-500:]]))
            return 1
        run = subprocess.run([str(binary)], capture_output=True, text=True, timeout=120)
        print((run.stdout + run.stderr).strip())
        return run.returncode


if __name__ == "__main__":
    sys.exit(main())
