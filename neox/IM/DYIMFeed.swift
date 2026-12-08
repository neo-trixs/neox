//
//  DYIMFeed.swift
//  把协议层的数据喂进 DYIMStore（T6b：桥已经通了，这里负责「谁来推」）
//
//  分工：
//  - DYIMBridge  只做字段映射（Foundation，可测）
//  - DYIMStore   只做状态与事务（@MainActor，单一写入口）
//  - DYIMFeed    只做「拉取 → 过桥 → 进 store → 报错」这一条流水线
//
//  纪律：这里不许放视图状态，也不许把消息塞进自己的数组；失败只报给人看，不吞、不猜着重发。
//

import Foundation

@MainActor
final class DYIMFeed {
    static let shared = DYIMFeed()

    /// 最近一次同步的结果，界面用它显示「上次更新 / 出错原因」
    struct Status: Equatable {
        var isLoading = false
        var lastLoadedAt: Date?
        var lastError: String?
    }

    private(set) var status = Status()
    private let store = DYIMStore.shared
    /// 登录态还没拿到时不打网络，直接告诉界面「未登录」
    private var me: UInt64 { DYNativeIM.shared.selfUID }

    var isSignedIn: Bool { me > 0 }

    // MARK: - 会话列表

    func refresh() async {
        guard !status.isLoading else { return }
        status.isLoading = true
        defer { status.isLoading = false }
        do {
            let conversations = try await DYNativeIM.shared.loadConversations(maxPages: 4)
            store.applyWire(conversations, me: me)
            status.lastLoadedAt = Date()
            status.lastError = nil
        } catch {
            // 真话：拉不到就说拉不到，不把空列表当成「你没有会话」
            status.lastError = (error as NSError).localizedDescription
        }
    }

    // MARK: - 单个会话

    /// 打开会话：拉最近一页消息，覆盖该会话的消息段。
    /// 返回 false 表示没拉到（界面该显示重试，而不是显示空白聊天页）。
    @discardableResult
    func loadMessages(chatID: String, limit: Int = 30) async -> Bool {
        guard let wire = DYNativeIM.shared.conversations[chatID] else {
            status.lastError = "会话不存在或已失效"
            return false
        }
        do {
            let page = try await DYNativeIM.shared.messagePage(wire, before: 0, limit: limit)
            store.applyWireMessages(page.messages, conversationID: chatID, me: me)
            store.markRead(chatID)
            return true
        } catch {
            status.lastError = (error as NSError).localizedDescription
            return false
        }
    }

    // MARK: - 发消息

    /// 本地先落一条「发送中」，再真的发；回执拿不准就停在「未确认」，不自动重发。
    func send(_ text: String, to chatID: String) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let clientID = "local-\(UUID().uuidString.prefix(8))"
        let pending = DYIMChatMessage(
            id: clientID,
            conversationID: chatID,
            author: .me,
            kind: .text,
            text: trimmed,
            attachment: nil,
            sentAt: Date().timeIntervalSince1970,
            state: .sending,
            failure: nil,
            toolSteps: []
        )
        store.appendMessage(pending)

        // AI 会话：同一套气泡，只是对面是模型
        if store.conversation(chatID)?.kind == .agent {
            await DYIMAgent.shared.reply(in: chatID)
            return
        }

        // 配了房间口令 + 连上了（局域网或自建中继）⇒ 走端到端直发，不经过任何服务器
        if store.conversation(chatID)?.kind == .direct,
           DYIMNetworkRuntime.shared.deliver(text: trimmed, chatID: chatID) {
            store.updateState(.sent, messageID: clientID, conversationID: chatID)
            return
        }

        do {
            _ = try await DYNativeIM.shared.sendText(trimmed, to: chatID)
            store.updateState(.sent, messageID: clientID, conversationID: chatID)
        } catch DYIMError.unconfirmed {
            // 请求已发出但回执不完整：停在「发送中（未确认）」，**绝不自动重发**
            // —— 重发在用户眼里就是「我说了两遍」
            store.updateState(.sending, messageID: clientID, conversationID: chatID)
            status.lastError = DYIMError.unconfirmed.errorDescription
        } catch {
            store.updateState(.failed, messageID: clientID, conversationID: chatID)
            status.lastError = (error as NSError).localizedDescription
        }
    }
}
