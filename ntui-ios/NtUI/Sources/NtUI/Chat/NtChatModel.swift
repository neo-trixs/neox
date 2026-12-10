// nt-ui::chat —— 消息模型与「分组」算法。
//
// 这是从 Telegram-iOS 抄得最值钱的一块：**分组不是渲染时临时判断，
// 而是一次算好每条的 neighbor 关系**，渲染层只消费结果。
//
// Telegram 的规则（ChatController 的 `ChatMessageItem` 分组）：
//   g(prev, cur) = 同作者 && 同日 && 间隔 ≤ 5 分钟 && 不是被回复的独立块
// 组内：首条 top=false，末条 bottom=false，中间 both=true。
// 尾巴只出现在末条（`bottom == false` 时 drawTail=true 由半径表决定）。
//
// 我们把这条规则实现为纯函数，附单测（GroupingTests）—— 这样两端（Rust
// 桌面 / Swift iOS）可以用同一组断言验证「分组语义一致」。

import Foundation

/// 一条聊天消息（框架层最小模型：不做持久化、不做网络）。
public struct NtChatMessage: Identifiable, Sendable, Equatable {
    public enum Delivery: Sendable, Equatable {
        case sending
        case sent
        case read
        case failed
    }

    public let id: String
    /// 作者稳定 id（群聊里区分人；单聊固定对方 id）
    public let authorId: String
    public let authorName: String
    public let isOutgoing: Bool
    public let text: String
    public let date: Date
    public let delivery: Delivery
    /// 被回复消息的摘要（nil = 不是回复）
    public let replyTo: NtReplyPreviewModel?
    /// 图片附件（nil = 纯文本消息）
    public let photo: NtPhotoPayload?

    public init(
        id: String,
        authorId: String,
        authorName: String,
        isOutgoing: Bool,
        text: String,
        date: Date,
        delivery: Delivery = .sent,
        replyTo: NtReplyPreviewModel? = nil,
        photo: NtPhotoPayload? = nil
    ) {
        self.id = id
        self.authorId = authorId
        self.authorName = authorName
        self.isOutgoing = isOutgoing
        self.text = text
        self.date = date
        self.delivery = delivery
        self.replyTo = replyTo
        self.photo = photo
    }
}

/// 分组参数（可覆写：不同产品线的「同一组」时长不同）。
public struct NtGroupingPolicy: Sendable, Equatable {
    /// 同一组允许的最大间隔（秒）
    public var maxGap: TimeInterval
    /// 是否按作者分（单聊恒为 true，无群聊概念可设 false）
    public var byAuthor: Bool

    public init(maxGap: TimeInterval = 300, byAuthor: Bool = true) {
        self.maxGap = maxGap
        self.byAuthor = byAuthor
    }

    public static let canonical = NtGroupingPolicy()
}

/// 一条消息在列表中的定位结果。
public struct NtTranscriptEntry: Identifiable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case message
        /// 日期分隔胶囊（"今天" / "2026年12月9日"）
        case daySeparator(String)
    }

    public let id: String
    public let kind: Kind
    /// 消息体（分隔行时为 nil）
    public let message: NtChatMessage?
    /// 气泡合并关系
    public let neighbors: NtBubbleNeighbors
    /// 组内首条（用于显示作者名/头像）
    public let isGroupStart: Bool
    /// 组内末条（用于显示时间戳）
    public let isGroupEnd: Bool

    public init(
        id: String,
        kind: Kind,
        message: NtChatMessage?,
        neighbors: NtBubbleNeighbors,
        isGroupStart: Bool,
        isGroupEnd: Bool
    ) {
        self.id = id
        self.kind = kind
        self.message = message
        self.neighbors = neighbors
        self.isGroupStart = isGroupStart
        self.isGroupEnd = isGroupEnd
    }
}

public enum NtTranscript {
    /// 消息序列 → 渲染条目（插入日期分隔 + 计算合并关系）。
    ///
    /// 复杂度 O(n)，一次遍历；调用方可按 id 缓存（框架不含缓存策略）。
    public static func build(
        messages: [NtChatMessage],
        policy: NtGroupingPolicy = .canonical,
        calendar: Calendar = .current,
        dayLabel: (Date) -> String
    ) -> [NtTranscriptEntry] {
        var entries: [NtTranscriptEntry] = []
        entries.reserveCapacity(messages.count + 4)

        for (index, message) in messages.enumerated() {
            let previous = index > 0 ? messages[index - 1] : nil
            let next = index + 1 < messages.count ? messages[index + 1] : nil

            let needsSeparator: Bool = {
                guard let previous else { return true }
                return !calendar.isDate(previous.date, inSameDayAs: message.date)
            }()
            if needsSeparator {
                entries.append(
                    NtTranscriptEntry(
                        id: "day-\(index)",
                        kind: .daySeparator(dayLabel(message.date)),
                        message: nil,
                        neighbors: .single,
                        isGroupStart: true,
                        isGroupEnd: true
                    )
                )
            }

            let top = previous.map { sameGroup($0, message, policy: policy, calendar: calendar) } ?? false
            let bottom = next.map { sameGroup(message, $0, policy: policy, calendar: calendar) } ?? false

            entries.append(
                NtTranscriptEntry(
                    id: message.id,
                    kind: .message,
                    message: message,
                    neighbors: NtBubbleNeighbors(hasAbove: top, hasBelow: bottom),
                    isGroupStart: !top,
                    isGroupEnd: !bottom
                )
            )
        }
        return entries
    }

    /// 两条相邻消息是否同组。
    public static func sameGroup(
        _ previous: NtChatMessage,
        _ current: NtChatMessage,
        policy: NtGroupingPolicy,
        calendar: Calendar
    ) -> Bool {
        guard previous.id != current.id else { return false }
        // 对方的「正在回复你」不能与自己合并
        if policy.byAuthor && previous.authorId != current.authorId { return false }
        if previous.isOutgoing != current.isOutgoing { return false }
        guard calendar.isDate(previous.date, inSameDayAs: current.date) else { return false }
        let gap = current.date.timeIntervalSince(previous.date)
        // 时间倒序（越界数据）也不合并：否则渲染顺序会把两条粘成一坨
        return gap >= 0 && gap <= policy.maxGap
    }
}
