// nt-ui::components::indicators —— 未读角标 / 输入中三点 / 状态点。
//
// 未读角标：Telegram 的规则是「1–99 显示数字，>99 显示 99+」，
// 两位数时胶囊自动变宽（不是固定圆），这里照做。
//
// 输入中三点：三点依次呼吸，周期固定 1.2s，单点延迟 0.16s。
// 减弱动态开启时退化为静态「正在输入…」文字（不做缩放）。

import SwiftUI

public struct NtBadge: View {
    let count: Int
    @Environment(\.ntTheme) private var theme

    public init(count: Int) { self.count = count }

    public var body: some View {
        Text(label)
            .ntText(NtToken.Typography.caption, weight: .semibold, color: theme.chat.unreadBadgeText)
            .monospacedDigit()
            .padding(.horizontal, count > 9 ? 6 : 0)
            .frame(minWidth: 20, minHeight: 20)
            .background(Capsule().fill(theme.chat.unreadBadge.color))
            .accessibilityLabel("\(count) 条未读")
    }

    private var label: String { count > 99 ? "99+" : "\(count)" }
}

/// 输入中指示器（聊天列表行的副标题位，或聊天头部）。
public struct NtTypingIndicator: View {
    let tint: NtRGBA
    @Environment(\.ntTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @NtState private var phase: Int = 0

    private let timer = Timer.publish(every: 0.4, on: .main, in: .common).autoconnect()

    public init(tint: NtRGBA? = nil) {
        self.tint = tint ?? NtTheme.light.colors.inkMuted
    }

    public var body: some View {
        if reduceMotion {
            Text("正在输入…")
                .ntText(NtToken.Typography.bodySm, weight: .regular, color: tint)
                .accessibilityLabel("正在输入")
        } else {
            HStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(tint.color)
                        .frame(width: 5, height: 5)
                        .opacity(phase == index ? 1 : 0.35)
                        .scaleEffect(phase == index ? 1.15 : 1)
                }
            }
            .frame(height: 20)
            .onReceive(timer) { _ in
                withAnimation(.easeOut(duration: 0.25)) {
                    phase = (phase + 1) % 3
                }
            }
            .accessibilityLabel("正在输入")
        }
    }
}

/// 小状态点（在线/未读列表里的「新消息」标记）。
public struct NtStatusDot: View {
    let color: NtRGBA
    let diameter: CGFloat

    public init(color: NtRGBA, diameter: CGFloat = 8) {
        self.color = color
        self.diameter = diameter
    }

    public var body: some View {
        Circle()
            .fill(color.color)
            .frame(width: diameter, height: diameter)
    }
}
