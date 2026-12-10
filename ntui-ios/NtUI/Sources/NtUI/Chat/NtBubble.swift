// nt-ui::chat::bubble —— 消息气泡。
//
// 几何来自 NtBubbleShape（四角独立圆角 + 尾巴），配色来自 NtTheme.chat 分区。
// 三条 Telegram 细节：
// 1. **时间戳与文字同气泡右下**（不是独立一行），且用 tabular-nums 防止
//    数字宽度抖动；短消息时时间戳跟在文字后面同行，空白用最小 6pt 兜开；
// 2. **尾巴侧留外扩 padding**：尾巴画在 rect 外侧，容器必须留出 tailOutset，
//    否则被裁掉；这正是 Telegram 用 mask 图外扩 6pt 的理由；
// 3. **最大宽度 76%**：超过就换行 —— Telegram 的 max bubble width 也是比例制
//    （随屏宽与字体缩放变化），不是固定 pt。

import SwiftUI

public struct NtBubble: View {
    let message: NtChatMessage
    let neighbors: NtBubbleNeighbors
    let corners: NtBubbleCorners
    /// 气泡最大宽度占容器的比例（0...1）
    let maxWidthRatio: CGFloat
    /// 容器可用宽度（由父层 GeometryReader 给定；nil = 不限制）
    let containerWidth: CGFloat?
    /// 测试标识（XCUITest 点气泡用）
    let identifier: String?
    /// 点气泡（回复）。手势落在气泡本体上 —— 挂在整行会让 SwiftUI
    /// 把整行合成一个无障碍元素（焦点横跨全屏）。
    let onTap: (() -> Void)?
    @Environment(\.ntTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.layoutDirection) private var layoutDirection

    public init(
        message: NtChatMessage,
        neighbors: NtBubbleNeighbors = .single,
        corners: NtBubbleCorners? = nil,
        maxWidthRatio: CGFloat = 0.76,
        containerWidth: CGFloat? = nil,
        identifier: String? = nil,
        onTap: (() -> Void)? = nil
    ) {
        self.message = message
        self.neighbors = neighbors
        self.corners = corners ?? NtBubbleCorners.canonical(theme: .light)
        self.maxWidthRatio = maxWidthRatio
        self.containerWidth = containerWidth
        self.identifier = identifier
        self.onTap = onTap
    }

    public var body: some View {
        // 尾巴方向跟「贴哪一侧」走；RTL 下自动换边（见 NtBubbleSide）
        let onTrailing = NtBubbleSide.isTrailing(isOutgoing: message.isOutgoing, layoutDirection: layoutDirection)
        let tailOnLeading = NtBubbleSide.tailOnLeading(isOutgoing: message.isOutgoing, layoutDirection: layoutDirection)
        let radii = resolvedCorners.radii(incoming: tailOnLeading, neighbors: neighbors)
        let shape = NtBubbleShape(radii: radii, incoming: tailOnLeading)

        HStack(alignment: .bottom, spacing: 0) {
            if onTrailing { Spacer(minLength: 0) }

            VStack(alignment: .leading, spacing: 3) {
                if let reply = message.replyTo {
                    replyQuote(reply)
                }
                content
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(shape.fill(bubbleColor.color))
            .padding(tailOnLeading ? .leading : .trailing, shape.tailOutset)
            .frame(maxWidth: bubbleMaxWidth, alignment: onTrailing ? .trailing : .leading)
            // 无障碍元素要落在**气泡本体**上：之前挂在含 Spacer 的外层 HStack，
            // 结果是整行都是一个焦点（VoiceOver 矩形横跨全屏，RTL 断言也量到屏宽中点）。
            .contentShape(Rectangle())
            .onTapGesture { onTap?() }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityText)
            .accessibilityIdentifier(identifier ?? "")

            if !onTrailing { Spacer(minLength: 0) }
        }
        .padding(onTrailing ? .trailing : .leading, theme.geometry.space4)
    }

    /// 供测试/日志取用的稳定标识
    public var testIdentifier: String { identifier ?? "bubble-\(message.id)" }

    // MARK: - 内容

    private var content: some View {
        // 时间戳宽度预留：用 overlay 右下角，避免文字换行把时间挤到下一行
        Text(message.text)
            .ntText(NtToken.Typography.bodyLg, color: textColor)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.trailing, metaWidthReserve)
            .overlay(alignment: .bottomTrailing) {
                meta
                    .offset(y: 1)
            }
    }

    private var meta: some View {
        HStack(spacing: 3) {
            Text(Self.timeString(message.date))
                .ntText(NtToken.Typography.caption, color: metaColor)
                .monospacedDigit()
            if message.isOutgoing {
                deliveryMark
            }
        }
    }

    @ViewBuilder
    private var deliveryMark: some View {
        switch message.delivery {
        case .sending:
            Image(systemName: "clock")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(metaColor.color)
        case .sent:
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(metaColor.color)
        case .read:
            Image(systemName: "checkmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(theme.chat.presenceOnline.color)
        case .failed:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(theme.colors.stateDanger.color)
        }
    }

    private func replyQuote(_ reply: NtReplyPreviewModel) -> some View {
        HStack(spacing: 6) {
            Rectangle()
                .fill(quoteAccent.color)
                .frame(width: 2, height: 26)
                .clipShape(Capsule())
            VStack(alignment: .leading, spacing: 0) {
                Text(reply.author)
                    .ntText(NtToken.Typography.caption, weight: .semibold, color: quoteAccent)
                Text(reply.snippet)
                    .ntText(NtToken.Typography.caption, color: metaColor)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 1)
    }

    // MARK: - 槽位

    private var resolvedCorners: NtBubbleCorners {
        NtBubbleCorners(
            mainRadius: corners.mainRadius,
            auxiliaryRadius: corners.auxiliaryRadius,
            mergeBubbleCorners: corners.mergeBubbleCorners,
            hasTails: corners.hasTails
        )
    }

    private var bubbleColor: NtRGBA {
        message.isOutgoing ? theme.chat.outgoingBubble : theme.chat.incomingBubble
    }

    private var textColor: NtRGBA {
        message.isOutgoing ? theme.chat.outgoingText : theme.chat.incomingText
    }

    private var metaColor: NtRGBA {
        message.isOutgoing ? theme.chat.outgoingMeta : theme.chat.incomingMeta
    }

    private var quoteAccent: NtRGBA {
        message.isOutgoing ? theme.chat.outgoingText.withAlpha(0.9) : theme.accentText(on: bubbleColor)
    }

    /// 时间戳预留宽度（"10:24" + 勾）。大字号下按比例放大。
    private var metaWidthReserve: CGFloat {
        let base: CGFloat = 34
        switch dynamicTypeSize {
        case .accessibility1...: return base * 1.5
        case .xxLarge: return base * 1.2
        default: return base
        }
    }

    private var bubbleMaxWidth: CGFloat? {
        guard let containerWidth else { return nil }
        return containerWidth * maxWidthRatio
    }

    private var accessibilityText: String {
        var parts: [String] = []
        if !message.isOutgoing { parts.append(message.authorName) }
        parts.append(message.text)
        parts.append(Self.timeString(message.date))
        switch message.delivery {
        case .read: parts.append("已读")
        case .sending: parts.append("发送中")
        case .failed: parts.append("发送失败")
        case .sent: break
        }
        return parts.joined(separator: "，")
    }

    /// 24 小时制 HH:mm（由日历分量拼，不用全局 DateFormatter：
    /// DateFormatter 非 Sendable，Swift 6 严格并发下静态实例会报警）。
    static func timeString(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

/// 日期分隔胶囊。
public struct NtDaySeparator: View {
    let text: String
    @Environment(\.ntTheme) private var theme

    public init(_ text: String) { self.text = text }

    public var body: some View {
        Text(text)
            .ntText(NtToken.Typography.caption, weight: .medium, color: theme.chat.dateSeparatorText)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .background(Capsule().fill(theme.chat.dateSeparator.color))
            .padding(.vertical, theme.geometry.space2)
            .accessibilityLabel(text)
    }
}
