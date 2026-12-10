// nt-ui::chat::send —— 发送流水线（幂等 / 竞态 / 状态机）。
//
// 吸收清单第 3、4 类里跟消息发送直接相关的四条，全部做成**纯逻辑**：
//   · 乐观更新      —— 先入队（queued）再渲染，不等网络
//   · 幂等性        —— 同一 clientId 重复入队只生效一次（连点/重试）
//   · 竞态条件      —— 旧 ack 晚到不覆盖新状态（按 seq 单调推进）
//   · 有限状态机    —— 非法迁移一律拒绝（杜绝「已读又变发送中」这类 UI 鬼态）
//
// 为什么不做成 ViewModel：这四条是**协议级**约束，与渲染无关。
// 放在纯类型里，桌面端（Rust）可以照抄同一张迁移表与同一组断言。

import Foundation

/// 单条待发消息的投递状态（与 `NtChatMessage.Delivery` 同构，但这里是协议态）。
public enum NtSendState: String, Sendable, Equatable, CaseIterable {
    case queued
    case sending
    case sent
    case read
    case failed

    /// 终态：不再接受任何迁移（failed 可通过重试进入 queued，见 `retry`）。
    public var isTerminal: Bool {
        self == .read || self == .failed
    }
}

/// 一次入队。
public struct NtOutgoingEnvelope: Identifiable, Sendable, Equatable {
    public let clientId: String
    public let text: String
    public internal(set) var state: NtSendState
    /// 本地单调序号：用于拒绝旧 ack（越大越新）
    public internal(set) var seq: Int

    public var id: String { clientId }
}

/// 发送流水线（值类型：可快照、可回滚、可单测）。
public struct NtSendPipeline: Sendable {
    /// 允许的状态迁移表（唯一事实源；测试逐条断言白名单外的都被拒）。
    public static let allowedTransitions: [NtSendState: Set<NtSendState>] = [
        .queued: [.sending, .failed],
        .sending: [.sent, .failed],
        .sent: [.read, .failed],
        .read: [],
        .failed: [.queued],
    ]

    private var envelopes: [String: NtOutgoingEnvelope] = [:]
    /// 每个会话已处理的最大 ack 序号（竞态保护）
    private var ackWatermark: [String: Int] = [:]
    private var nextSeq = 1

    public init() {}

    // MARK: - 入队（幂等）

    /// 入队；重复的 clientId 直接返回 nil（调用方据此避免重复渲染/重复请求）。
    public mutating func enqueue(clientId: String, text: String, conversation: String) -> NtOutgoingEnvelope? {
        let normalized = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }
        guard envelopes[clientId] == nil else { return nil }  // 幂等：连点只生效一次

        let envelope = NtOutgoingEnvelope(
            clientId: clientId,
            text: normalized,
            state: .queued,
            seq: nextSeq
        )
        nextSeq += 1
        envelopes[clientId] = envelope
        _ = conversation  // 预留：多会话时按会话维护 watermark（当前单会话足够）
        return envelope
    }

    // MARK: - 状态推进（合法性 + 竞态）

    /// 应用一次服务端/本地状态推进。
    /// - Parameters:
    ///   - ackSeq: 该次推进携带的单调序号；小于等于水位线即视为**过期**，丢弃。
    /// - Returns: 是否真的发生了迁移。
    @discardableResult
    public mutating func apply(
        clientId: String,
        to state: NtSendState,
        ackSeq: Int? = nil
    ) -> Bool {
        guard var envelope = envelopes[clientId] else { return false }

        if let ackSeq {
            let watermark = ackWatermark[clientId] ?? 0
            guard ackSeq > watermark else { return false }  // 旧 ack 晚到：丢弃
            ackWatermark[clientId] = ackSeq
        }

        guard Self.canTransition(from: envelope.state, to: state) else { return false }
        envelope.state = state
        envelopes[clientId] = envelope
        return true
    }

    public static func canTransition(from: NtSendState, to: NtSendState) -> Bool {
        allowedTransitions[from]?.contains(to) ?? false
    }

    /// 失败重试：failed → queued（并给一个新序号，避免与旧 ack 混淆）。
    @discardableResult
    public mutating func retry(clientId: String) -> Bool {
        guard var envelope = envelopes[clientId], envelope.state == .failed else { return false }
        envelope.state = .queued
        envelope.seq = nextSeq
        nextSeq += 1
        envelopes[clientId] = envelope
        ackWatermark[clientId] = 0
        return true
    }

    // MARK: - 读

    public func state(of clientId: String) -> NtSendState? {
        envelopes[clientId]?.state
    }

    public func pendingCount() -> Int {
        envelopes.values.filter { $0.state == .queued || $0.state == .sending }.count
    }

    public var all: [NtOutgoingEnvelope] {
        envelopes.values.sorted { $0.seq < $1.seq }
    }

    /// 把协议态映射到渲染态（气泡右侧的勾）。
    public static func delivery(for state: NtSendState) -> NtChatMessage.Delivery {
        switch state {
        case .queued, .sending: return .sending
        case .sent: return .sent
        case .read: return .read
        case .failed: return .failed
        }
    }
}
