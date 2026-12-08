//
//  DYIMBridge.swift
//  协议层 → 界面层的桥（T6：抖音原生私信的数据喂进界面层事务）
//
//  为什么要一层「wire 视图协议」而不是直接吃 DYIMConversation：
//  `neox/DYNativeIM.swift` 顶着 UIKit/WebKit，本机没法单独编译它；
//  而映射逻辑（哪个字段进哪、媒体类型怎么判、投递状态怎么定）恰恰是最该被真跑一遍的部分。
//  所以：协议层类型用 extension 满足 `DYIMWireConversation/Message`（extension 可以住在本文件，
//  本文件只 import Foundation），映射函数只依赖协议 —— 于是可以用桩类型真跑。
//
//  另一条纪律：桥只做映射，不改状态。写入仍走 DYIMStore.perform / replaceAll。
//

import Foundation

// MARK: - wire 视图（协议层满足它，测试也能用桩满足）

protocol DYIMWireConversation {
    var id: String { get }
    var name: String { get }
    var avatar: String { get }
    var type: Int { get }          // 1 单聊 / 2 群聊
    var badge: Int { get }         // 未读角标
    var readBadge: Int { get }     // 已读角标
    var pinned: Bool { get }
    var muted: Bool { get }
    var peerSec: String { get }
}

protocol DYIMWireMessage {
    var serverID: UInt64 { get }
    var type: Int { get }
    var createdMS: UInt64 { get }
    var content: String { get }
    var secSender: String { get }
    var isSystem: Bool { get }
}

// MARK: - 真实协议层满足 wire 视图（extension 住在这里，文件本身不 import UIKit）

extension DYIMConversation: DYIMWireConversation {}
extension DYIMMessage: DYIMWireMessage {}

// MARK: - 映射

enum DYIMBridge {
    /// 协议里的 content 是一段 JSON，媒体种类就藏在里面（aweType / aweme_type / image 数组）
    static func kind(content: String) -> DYIMChatKind {
        guard let data = content.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .text
        }
        let awe = (object["aweType"] as? Int) ?? (object["aweme_type"] as? Int) ?? 0
        switch awe {
        case 2, 4, 101, 107: return .video      // 视频类
        case 68, 150: return .image             // 图集
        default: break
        }
        if object["image"] != nil || object["images"] != nil { return .image }
        if object["video"] != nil { return .video }
        if object["file"] != nil { return .file }
        if object["voice"] != nil || object["audio"] != nil { return .voice }
        return .text
    }

    /// 正文：content 里能取到文本就取文本，取不到给一句可读的占位（不要给用户看 JSON）
    static func text(content: String) -> String {
        guard let data = content.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return content
        }
        for key in ["text", "content", "tips", "title", "desc"] {
            if let value = object[key] as? String, !value.isEmpty { return value }
        }
        return ""
    }

    static func attachment(content: String) -> DYIMChatAttachment? {
        guard let data = content.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let kind = kind(content: content)
        guard kind == .video || kind == .image || kind == .file || kind == .voice else { return nil }
        var url: String?
        for key in ["url", "uri", "download_url", "src"] {
            if let value = object[key] as? String { url = value; break }
        }
        if url == nil, let video = object["video"] as? [String: Any] {
            url = (video["url"] as? String) ?? (video["play_addr"] as? String)
        }
        let duration = (object["duration"] as? Double).map { $0 > 1000 ? $0 / 1000 : $0 }
        let source: DYIMChatAttachment.Source = kind == .video ? .video : (kind == .image ? .image : .file)
        return DYIMChatAttachment(source: source, remoteURL: url, localPath: nil,
                                  duration: duration, byteCount: nil,
                                  pixelWidth: nil, pixelHeight: nil)
    }

    /// 协议会话 → 界面层会话。
    /// `me` 用来判断「最后一条是不是我发的」，未读数由 badge - readBadge 推出（协议原样保留）。
    /// `last` 单独传：协议视图里放 `(any DYIMWireMessage)?` 的话，`DYIMMessage?` 不会自动满足它
    /// （Optional 不做协议存在类型的协变），所以由调用方把最后一条消息递进来。
    static func chat(from wire: any DYIMWireConversation, last lastWire: (any DYIMWireMessage)?,
                     me: UInt64) -> DYIMChat {
        let unread = max(0, wire.badge - wire.readBadge)
        let lastMessage = lastWire.flatMap { message(from: $0, me: me, conversationID: wire.id) }
        return DYIMChat(
            id: wire.id,
            title: wire.name,
            avatarURL: wire.avatar.isEmpty ? nil : wire.avatar,
            kind: wire.type == 2 ? .group : .direct,
            preview: lastMessage?.previewText ?? "",
            lastAt: TimeInterval(lastWire?.createdMS ?? 0) / 1000,
            unreadCount: unread,
            isPinned: wire.pinned,
            isMuted: wire.muted,
            hasAttention: unread > 0 && !wire.muted && (lastMessage.map { !$0.isOutgoing } ?? false)
        )
    }

    /// 协议消息 → 界面层消息。不可见的（服务端禁用 / 特殊类型）返回 nil，别塞进列表。
    static func message(from wire: any DYIMWireMessage, me: UInt64,
                        conversationID: String) -> DYIMChatMessage? {
        if !wire.isSystem, wire.type >= 50000 { return nil }
        let kind = wire.isSystem ? DYIMChatKind.text : kind(content: wire.content)
        let isMine = me > 0 && wire.secSender.isEmpty
        let author: DYIMChatMessageAuthor = wire.isSystem ? .system : (isMine ? .me : .peer)
        return DYIMChatMessage(
            id: "\(wire.serverID)",
            conversationID: conversationID,
            author: author,
            kind: kind,
            text: text(content: wire.content),
            attachment: attachment(content: wire.content),
            sentAt: TimeInterval(wire.createdMS) / 1000,
            state: .delivered,
            failure: nil,
            toolSteps: []
        )
    }
}
