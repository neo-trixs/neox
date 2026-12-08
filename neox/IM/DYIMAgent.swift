//
//  DYIMAgent.swift
//  会话里的「对方」可以是一个大模型：同一个聊天界面，不同的对话对象。
//
//  为什么放在 IM 层而不是另做一个 AI 页：
//  对话就是对话 —— 历史、流式输出、失败重试、引用上下文，这些在聊天页里已经解决了。
//  另开一个「AI 助手」页，等于把同一件事重写一遍，然后两边都不完整。
//
//  规矩：
//  - 只吃 store 里的历史（不另存上下文，避免两处不一致）
//  - 流式片段边收边写同一条消息（不放一屏碎片）
//  - 出错就明确标失败，把原因给用户看；不静默重试（付费接口重试等于花两次钱）
//

import Foundation

@MainActor
final class DYIMAgent {
    static let shared = DYIMAgent()

    private let store = DYIMStore.shared
    private var running: Set<String> = []   // 正在生成的会话，防重入
    private var tasks: [String: Task<Void, Never>] = [:]

    /// 界面用它决定「发送键」还是「停止键」
    func isGenerating(_ chatID: String) -> Bool { running.contains(chatID) }

    /// 停止生成：已经流出来的字留在气泡里，剩下的不再请求
    func stop(in chatID: String) {
        tasks[chatID]?.cancel()
        tasks[chatID] = nil
        running.remove(chatID)
        if let last = store.messagesSnapshot(chatID).last, last.author == .peer, last.state == .sending {
            // 停在「已收到一段」而不是「失败」：这些字是真的拿到了
            store.updateState(last.text.isEmpty ? .failed : .delivered,
                              messageID: last.id, conversationID: chatID)
        }
    }

    /// 新建一个 AI 会话（同一个列表里，和人对等的存在）
    @discardableResult
    func createChat(title: String? = nil, id: String = "agent:\(UUID().uuidString.prefix(8))") -> DYIMChat {
        let config = DYIMLLMStore.load()
        let chat = DYIMChat(
            id: id,
            title: title ?? "助手 · \(config.model)",
            avatarURL: nil,
            kind: .agent,
            preview: DYIMLLMStore.isReady ? "已连接 \(config.hostLabel)" : "还没配置模型",
            lastAt: Date().timeIntervalSince1970,
            unreadCount: 0,
            isPinned: false,
            isMuted: false,
            hasAttention: false
        )
        store.perform { conversations, _ in
            if !conversations.contains(where: { $0.id == chat.id }) {
                conversations.insert(chat, at: 0)
            }
            var txn = DYIMTransaction()
            txn.insertedConversations = [chat.id]
            txn.orderChanged = true
            return txn
        }
        return chat
    }

    /// 把一句话交给模型，流式写回同一条消息
    func reply(in chatID: String, limit: Int = 20) async {
        guard !running.contains(chatID) else { return }
        running.insert(chatID)
        defer {
            running.remove(chatID)
            tasks[chatID] = nil
        }

        let history = store.messagesSnapshot(chatID)
            .filter { $0.kind == .text && !$0.text.isEmpty && $0.state != .failed }
            .suffix(limit)
            .map { DYIMLLMTurn(role: $0.isOutgoing ? .user : .assistant, text: $0.text) }

        let replyID = "agent-\(UUID().uuidString.prefix(8))"
        store.appendMessage(DYIMChatMessage(
            id: replyID, conversationID: chatID, author: .peer, kind: .text, text: "",
            attachment: nil, sentAt: Date().timeIntervalSince1970,
            state: .sending, failure: nil, toolSteps: []
        ))

        var accumulated = ""
        do {
            let chatConfig = DYIMChatConfigStore.load(chatID)
            for try await piece in DYIMLLM(model: chatConfig.model,
                                           systemPrompt: chatConfig.systemPrompt).stream(Array(history)) {
                if Task.isCancelled { break }
                accumulated += piece
                store.updateText(accumulated, messageID: replyID, conversationID: chatID)
            }
            guard !accumulated.isEmpty else { throw DYIMLLM.Failure.empty }
            store.updateState(.delivered, messageID: replyID, conversationID: chatID)
        } catch {
            // 已经流出来的部分留在气泡里，免得用户看到一屏空白；失败原因单独记
            let reason = (error as NSError).localizedDescription
            if accumulated.isEmpty {
                store.updateText("（没接通：\(reason)）", messageID: replyID, conversationID: chatID)
            }
            store.updateState(.failed, messageID: replyID, conversationID: chatID)
        }
    }
}
