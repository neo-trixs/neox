//
//  DYIMStore.swift
//  IM 状态的唯一持有者（吸收 Telegram-iOS 的 Engine 边界：存储层只认事务，不认视图）
//
//  规矩（判据 scripts/test_im_architecture.py 会盯）：
//  1. 会话与消息数组只在这里声明；别处只能读快照。
//  2. 一切变更走 `perform(_:)`，返回事务；订阅者按事务增量刷新，不做整体 diff。
//  3. 事务是同步产生、异步投递：写的时候不重入，读/刷的时候在 main。
//

import Foundation

@MainActor
final class DYIMStore {
    static let shared = DYIMStore()

    /// 唯一可变状态（别处不许再有 `var conversations` / `var messages`）
    private var conversations: [DYIMConversation] = []
    private var messages: [String: [DYIMMessage]] = [:]
    private var sequence: UInt64 = 0

    /// 订阅：拿到事务；`nil` 表示「全量重置」（首次装载 / 换账号）
    private var observers: [UUID: (DYIMTransaction) -> Void] = [:]
    /// 收工时可订阅（测试用）
    private var inbox: [DYIMTransaction] = []

    // MARK: - 读

    func conversationSnapshot() -> [DYIMConversation] {
        conversations.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            return lhs.lastAt > rhs.lastAt
        }
    }

    func messagesSnapshot(_ conversationID: String) -> [DYIMMessage] {
        messages[conversationID] ?? []
    }

    func conversation(_ id: String) -> DYIMConversation? {
        conversations.first { $0.id == id }
    }

    /// 测试与调试用：取走已产生的事务
    func drainTransactions() -> [DYIMTransaction] {
        defer { inbox.removeAll() }
        return inbox
    }

    // MARK: - 订阅

    @discardableResult
    func observe(_ handler: @escaping (DYIMTransaction) -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    func unobserve(_ token: UUID) {
        observers[token] = nil
    }

    // MARK: - 写（唯一入口）

    /// 在事务里改状态。闭包只拿到可变的会话/消息副本，必须返回「改了什么」。
    @discardableResult
    func perform(_ body: (inout [DYIMConversation], inout [String: [DYIMMessage]]) -> DYIMTransaction) -> DYIMTransaction {
        var workingConversations = conversations
        var workingMessages = messages
        let transaction = body(&workingConversations, &workingMessages)
        guard !transaction.isEmpty else { return transaction }
        conversations = workingConversations
        messages = workingMessages
        deliver(transaction)
        return transaction
    }

    /// 全量装载（首次进来 / 换账号）：清空后一次性替换，订阅者收到「顺序变了」
    func replaceAll(conversations newConversations: [DYIMConversation],
                    messages newMessages: [String: [DYIMMessage]]) {
        conversations = newConversations
        messages = newMessages
        var transaction = DYIMTransaction()
        transaction.insertedConversations = newConversations.map(\.id)
        transaction.insertedMessages = newMessages.flatMap { $0.value.map(\.id) }
        transaction.orderChanged = true
        deliver(transaction)
    }

    private func deliver(_ transaction: DYIMTransaction) {
        sequence &+= 1
        inbox.append(transaction)
        for handler in observers.values { handler(transaction) }
    }

    // MARK: - 常用变更（把「怎么改」收在这里，别让视图手搓数组）

    @discardableResult
    func appendMessage(_ message: DYIMMessage) -> DYIMTransaction {
        perform { conversations, messages in
            var thread = messages[message.conversationID] ?? []
            if let index = thread.firstIndex(where: { $0.id == message.id }) {
                thread[index] = message
                messages[message.conversationID] = thread
                return .messageUpdated(message.id)
            }
            thread.append(message)
            messages[message.conversationID] = thread
            if let index = conversations.firstIndex(where: { $0.id == message.conversationID }) {
                conversations[index].preview = Self.previewText(for: message)
                conversations[index].lastAt = max(conversations[index].lastAt, message.sentAt)
                if !message.isOutgoing, conversations[index].unreadCount >= 0 {
                    conversations[index].unreadCount += 1
                }
            }
            var txn = DYIMTransaction()
            txn.insertedMessages = [message.id]
            txn.updatedConversations = [message.conversationID]
            txn.orderChanged = true
            return txn
        }
    }

    /// 只改投递状态（发送中 → 已送达 → 失败）：不动顺序、不动未读
    @discardableResult
    func updateState(_ state: DYIMMessageState, messageID: String,
                     conversationID: String, failure: String? = nil) -> DYIMTransaction {
        perform { _, messages in
            guard var thread = messages[conversationID],
                  let index = thread.firstIndex(where: { $0.id == messageID }) else { return DYIMTransaction() }
            thread[index].state = state
            thread[index].failure = failure
            messages[conversationID] = thread
            return .messageUpdated(messageID)
        }
    }

    @discardableResult
    func markRead(_ conversationID: String) -> DYIMTransaction {
        perform { conversations, _ in
            guard let index = conversations.firstIndex(where: { $0.id == conversationID }),
                  conversations[index].unreadCount != 0 || conversations[index].hasAttention else {
                return DYIMTransaction()
            }
            conversations[index].unreadCount = 0
            conversations[index].hasAttention = false
            return .conversationUpdated(conversationID)
        }
    }

    /// 媒体类消息在列表里的预览文案（Telegram 就是「[视频]」「[图片]」这种）
    static func previewText(for message: DYIMMessage) -> String {
        switch message.kind {
        case .text: return message.text
        case .image: return "[图片]"
        case .video: return "[视频]"
        case .file: return "[文件]"
        case .voice: return "[语音]"
        case .toolCall: return "[\(message.text)]"
        }
    }
}
