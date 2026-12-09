//
//  DYIMModels.swift
//  IM 领域模型（吸收 Telegram-iOS 的架构判断：模型只描述状态，不持有视图、不发请求）
//
//  Telegram 的做法值得抄的地方（判断，不是代码）：
//  1. 会话与消息是**值类型模型**，界面只读；所有变更是「事务」，不是随手改数组。
//  2. 一条消息的**投递状态**是模型的一部分（draft/sending/sent/delivered/failed），
//     不是视图里的临时变量 —— 否则切页回来状态就丢了。
//  3. 附件（媒体）与消息解耦：消息只引用附件，由单独的媒体管线负责本地缓存/远程下载。
//

import Foundation

// MARK: - 会话

enum DYIMPeerKind: String, Codable {
    case direct      // 单聊（人）
    case group       // 群聊
    case agent       // 会话背后是 Neo（阶段三要接的）
}

struct DYIMChat: Identifiable, Codable, Equatable {
    let id: String
    var title: String
    var avatarURL: String?
    var kind: DYIMPeerKind
    /// 列表预览：最后一条消息的摘要（媒体类消息显示成「[视频]」这种）
    var preview: String
    /// 最后活动时间（秒）；相对文案在展示层算，模型不存「昨天」这种会过期的字符串
    var lastAt: TimeInterval
    var unreadCount: Int
    var isPinned: Bool
    var isMuted: Bool
    /// 未读里是否有人 @ 我 / 是 agent 的提问：Telegram 用不同颜色标出来
    var hasAttention: Bool
    /// 对方从哪来：平台名（抖音 / 局域网 / 模型）——「这个人是谁」的第一层信息
    var peerPlatform: String? = nil
    /// 对方的来源地址（局域网对端 IP、中继域名）。聊天里显示，用来判断「他是不是我隔壁那台设备」
    var peerHost: String? = nil
}

// MARK: - 消息

enum DYIMChatMessageAuthor: String, Codable {
    case me, peer, agent, system
}

enum DYIMChatKind: String, Codable {
    case text, image, video, file, voice, toolCall
}

/// 投递状态：Telegram 靠这套小状态建立信任感，我们的会话也要有
enum DYIMChatMessageState: String, Codable {
    case draft, sending, sent, delivered, failed
}

/// 附件：只描述「是什么、从哪取」，不描述怎么播放（那是媒体管线的事）
struct DYIMChatAttachment: Codable, Equatable {
    enum Source: String, Codable {
        case video      // 走 DYVideoCache / ShortVideoPlayer
        case image
        case file
    }
    var source: Source
    var remoteURL: String?
    /// 已经在本地缓存里时的路径（视频走 DYVideoCache.localURL）
    var localPath: String?
    var duration: TimeInterval?
    var byteCount: Int64?
    /// 图片/视频首帧的占位尺寸，避免加载时列表跳动。
    /// 用两个 Int 而不是 CGSize：模型层只 import Foundation，不为了一个尺寸把 CoreGraphics 拖进来。
    var pixelWidth: Int?
    var pixelHeight: Int?
}

struct DYIMChatMessage: Identifiable, Codable, Equatable {
    let id: String
    let conversationID: String
    var author: DYIMChatMessageAuthor
    var kind: DYIMChatKind
    var text: String
    var attachment: DYIMChatAttachment?
    var sentAt: TimeInterval
    var state: DYIMChatMessageState
    var failure: String?
    /// agent 的工具步骤（阶段三用；人能折叠展开看它在干什么）
    var toolSteps: [String]

    var isOutgoing: Bool { author == .me }
}

// MARK: - 事务（唯一允许的变更形态）

/// 一次变更的结果：谁新增、谁更新、谁删除、顺序是否变了。
/// 视图拿到事务就知道该插哪一行、刷新哪一行，不需要整体 diff（Telegram 的 MessageHistoryTransaction 思路）。
struct DYIMTransaction: Equatable {
    var insertedConversations: [String] = []
    var updatedConversations: [String] = []
    var deletedConversations: [String] = []
    var insertedMessages: [String] = []
    var updatedMessages: [String] = []
    var deletedMessages: [String] = []
    var orderChanged = false

    var isEmpty: Bool {
        insertedConversations.isEmpty && updatedConversations.isEmpty && deletedConversations.isEmpty
            && insertedMessages.isEmpty && updatedMessages.isEmpty && deletedMessages.isEmpty && !orderChanged
    }

    static func conversationUpdated(_ id: String) -> DYIMTransaction {
        var txn = DYIMTransaction(); txn.updatedConversations = [id]; return txn
    }

    static func messageInserted(_ id: String) -> DYIMTransaction {
        var txn = DYIMTransaction(); txn.insertedMessages = [id]; return txn
    }

    static func messageUpdated(_ id: String) -> DYIMTransaction {
        var txn = DYIMTransaction(); txn.updatedMessages = [id]; return txn
    }

    func merged(with other: DYIMTransaction) -> DYIMTransaction {
        var out = self
        out.insertedConversations += other.insertedConversations
        out.updatedConversations += other.updatedConversations
        out.deletedConversations += other.deletedConversations
        out.insertedMessages += other.insertedMessages
        out.updatedMessages += other.updatedMessages
        out.deletedMessages += other.deletedMessages
        out.orderChanged = orderChanged || other.orderChanged
        return out
    }
}

extension DYIMChatMessage {
    /// 列表里的预览文案（Telegram 就是「[视频]」「[图片]」这种）。
    /// 放在模型上而不是 store 里：store 是 @MainActor，展示层在非隔离上下文也要能读。
    var previewText: String {
        switch kind {
        case .text: return text
        case .image: return "[图片]"
        case .video: return "[视频]"
        case .file: return "[文件]"
        case .voice: return "[语音]"
        case .toolCall: return "[\(text)]"
        }
    }
}

// MARK: - 线路与配置模型（住在 Models/，因为它们是数据不是视图）

/// 一条线路上传的东西：密文 + 最少的路由信息（不含明文内容）
struct DYIMEnvelope: Codable, Equatable {
    var chatID: String
    var sender: String        // 发送方标识（设备名/用户自定义昵称，不是账号）
    var nonce: String         // base64，AES-GCM 需要
    var ciphertext: String    // base64
    var tag: String           // base64（AES-GCM 认证标签，缺了就没法验证篡改）
    var sentAtMS: UInt64

    /// 中继/局域网对端能看到的全部内容就是这些字段（chatID/sender/时间），正文是密文
    var deviceVisibleSummary: String { "\(sender)→\(chatID) @\(sentAtMS)" }
}

struct DYIMLLMConfig: Equatable, Codable {
    var baseURL: String = "https://api.openai.com/v1"
    var model: String = "gpt-4o-mini"
    var temperature: Double = 0.7
    var systemPrompt: String = "你是 Neo 里的助手，回答简洁、直接，用中文。"

    /// 只看配置本身；「密钥在不在」由 DYIMLLMStore.isReady 判（模型层不碰 Keychain）
    var isConfigured: Bool {
        !baseURL.trimmingCharacters(in: .whitespaces).isEmpty
            && !model.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// 会话列表里显示的名字（只用主机名，不显示路径与密钥）
    var hostLabel: String {
        URL(string: baseURL)?.host ?? baseURL
    }
}

struct DYIMNetworkConfig: Codable, Equatable {
    var lanEnabled = true
    /// 自己部署的中继；留空就只用局域网（仍然是完整可用的形态）
    var relayURL = ""
    /// 房间名：不同房间密钥不同，串不到一起
    var room = "neox"
    var displayName = "我的设备"

    var relayIsValid: Bool {
        guard !relayURL.isEmpty, let url = URL(string: relayURL) else { return false }
        return url.scheme == "ws" || url.scheme == "wss"
    }
}

// MARK: - 会话级模型配置（数据，不是视图）

struct DYIMChatConfig: Codable, Equatable {
    /// 空表示跟随全局模型
    var model: String = ""
    /// 空表示跟随全局系统提示
    var systemPrompt: String = ""
}
