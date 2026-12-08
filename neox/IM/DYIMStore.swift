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
    private var conversations: [DYIMChat] = []
    private var messages: [String: [DYIMChatMessage]] = [:]
    private var sequence: UInt64 = 0

    /// 订阅：拿到事务；`nil` 表示「全量重置」（首次装载 / 换账号）
    private var observers: [UUID: (DYIMTransaction) -> Void] = [:]
    /// 收工时可订阅（测试用）
    private var inbox: [DYIMTransaction] = []

    // MARK: - 读

    func conversationSnapshot() -> [DYIMChat] {
        conversations.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
            return lhs.lastAt > rhs.lastAt
        }
    }

    func messagesSnapshot(_ conversationID: String) -> [DYIMChatMessage] {
        messages[conversationID] ?? []
    }

    func conversation(_ id: String) -> DYIMChat? {
        conversations.first { $0.id == id }
    }

    /// 测试与调试用：取走已产生的事务
    /// 版本号：每次写入 +1。视图用它驱动重算，避免自己缓存一份状态。
    var sequenceMarker: UInt64 { sequence }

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
    func perform(_ body: (inout [DYIMChat], inout [String: [DYIMChatMessage]]) -> DYIMTransaction) -> DYIMTransaction {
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
    func replaceAll(conversations newConversations: [DYIMChat],
                    messages newMessages: [String: [DYIMChatMessage]]) {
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
    func appendMessage(_ message: DYIMChatMessage) -> DYIMTransaction {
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
                conversations[index].preview = message.previewText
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
    func updateState(_ state: DYIMChatMessageState, messageID: String,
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

    /// 流式回复要靠它：同一条消息边收边改文本（不是每条碎片都新起一条消息）
    @discardableResult
    func updateText(_ text: String, messageID: String, conversationID: String) -> DYIMTransaction {
        perform { conversations, allMessages in
            var txn = DYIMTransaction()
            guard var list = allMessages[conversationID],
                  let index = list.firstIndex(where: { $0.id == messageID }) else { return txn }
            list[index].text = text
            allMessages[conversationID] = list
            if let chatIndex = conversations.firstIndex(where: { $0.id == conversationID }) {
                conversations[chatIndex].preview = list[index].previewText
            }
            txn.updatedMessages = [messageID]
            return txn
        }
    }

    /// 改名（会话设置里改的标题要落到列表上）
    @discardableResult
    func rename(conversationID: String, to title: String) -> DYIMTransaction {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return DYIMTransaction() }
        return mutateConversation(conversationID) { $0.title = trimmed }
    }

    /// 置顶 / 静音 / 删除：会话行上的三个动作，都走事务（不做整体重排）
    @discardableResult
    func setPinned(_ pinned: Bool, conversationID: String) -> DYIMTransaction {
        mutateConversation(conversationID) { $0.isPinned = pinned }
    }

    @discardableResult
    func setMuted(_ muted: Bool, conversationID: String) -> DYIMTransaction {
        mutateConversation(conversationID) { $0.isMuted = muted }
    }

    @discardableResult
    func remove(conversationID: String) -> DYIMTransaction {
        perform { conversations, allMessages in
            var txn = DYIMTransaction()
            guard let index = conversations.firstIndex(where: { $0.id == conversationID }) else { return txn }
            conversations.remove(at: index)
            allMessages[conversationID] = nil
            txn.deletedConversations = [conversationID]
            txn.orderChanged = true
            return txn
        }
    }

    private func mutateConversation(_ id: String,
                                    _ body: (inout DYIMChat) -> Void) -> DYIMTransaction {
        perform { conversations, _ in
            var txn = DYIMTransaction()
            guard let index = conversations.firstIndex(where: { $0.id == id }) else { return txn }
            body(&conversations[index])
            txn.updatedConversations = [id]
            return txn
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

    /// 预览文案在模型上（`DYIMChatMessage.previewText`）：store 是 @MainActor，
    /// 展示层不该为了读一段文案被拖进主线程隔离。
}

// MARK: - 协议层入口（T6：DYNativeIM 的数据就是从这里进来的）

extension DYIMStore {
    /// 一次性同步整份会话列表（协议层每次拉取的是全量首页）。
    /// 走 `replaceAll` 而不是逐条 perform：协议层给的是权威快照，逐条合并反而会留下旧条目。
    @discardableResult
    func applyWire(_ conversations: [DYIMConversation], me: UInt64) -> DYIMTransaction {
        let chats = conversations
            .filter { !$0.hiddenInMainList }
            .map { DYIMBridge.chat(from: $0, last: $0.last, me: me) }
        replaceAll(conversations: chats, messages: [:])
        var txn = DYIMTransaction()
        txn.insertedConversations = chats.map(\.id)
        txn.orderChanged = true
        return txn
    }

    /// 单个会话的消息整段替换（打开会话时拉最近 N 条）
    @discardableResult
    func applyWireMessages(_ wireMessages: [DYIMMessage], conversationID: String, me: UInt64) -> DYIMTransaction {
        let messages = wireMessages.compactMap {
            DYIMBridge.message(from: $0, me: me, conversationID: conversationID)
        }.sorted { $0.sentAt < $1.sentAt }
        // 返回事务本身：这个方法的契约就是「告诉你改了什么」
        return perform { conversations, allMessages in
            allMessages[conversationID] = messages
            var txn = DYIMTransaction()
            txn.insertedMessages = messages.map(\.id)
            if let index = conversations.firstIndex(where: { $0.id == conversationID }),
               let last = messages.last {
                conversations[index].preview = last.previewText
                conversations[index].lastAt = max(conversations[index].lastAt, last.sentAt)
                txn.updatedConversations = [conversationID]
            }
            return txn
        }
    }
}
