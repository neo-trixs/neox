// nt-ui::components::cell —— 列表行。
//
// 吸收 Telegram `ChatListItem`（聊天列表行）与 `ItemListPeerItem`（设置行）
// 的共同结构：
//   [avatar] 标题 ................ 时间
//            副标题 ......... [未读角标/勾/图标]
// 三条细节值得保留：
// 1. **分隔线内缩**：线从文字左边缘开始，不从行左边缘开始（视觉上归到内容列）；
// 2. **未读态加粗 + 未读角标**，已读态副标题带发送者前缀（"你: …"）；
// 3. **.contentShape + 整行可点**：图标/文字之间空隙也要命中（触摸目标）。
//
// 行高不写死：由字号阶 + 动态字体决定，大字号下自动长高（Dynamic Type）。

import SwiftUI

public struct NtCell: View {
    let title: String
    let subtitle: String?
    let timeText: String?
    let avatar: NtAvatar?
    let systemImage: String?
    let badge: Int
    let isUnread: Bool
    let isPinned: Bool
    let showsChevron: Bool
    /// 测试标识（XCUITest 按它取元素；nil = 不设）
    let identifier: String?
    let action: () -> Void
    @Environment(\.ntTheme) private var theme

    public init(
        title: String,
        subtitle: String? = nil,
        timeText: String? = nil,
        avatar: NtAvatar? = nil,
        systemImage: String? = nil,
        badge: Int = 0,
        isUnread: Bool = false,
        isPinned: Bool = false,
        showsChevron: Bool = false,
        identifier: String? = nil,
        action: @escaping () -> Void = {}
    ) {
        self.title = title
        self.subtitle = subtitle
        self.timeText = timeText
        self.avatar = avatar
        self.systemImage = systemImage
        self.badge = badge
        self.isUnread = isUnread
        self.isPinned = isPinned
        self.showsChevron = showsChevron
        self.identifier = identifier
        self.action = action
    }

    public var body: some View {
        Button(action: {
            NtHaptics.play(.selection)
            action()
        }) {
            HStack(spacing: theme.geometry.space2 + 2) {
                leading

                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: theme.geometry.space1) {
                        Text(title)
                            .ntText(NtToken.Typography.bodyLg, weight: isUnread ? .semibold : .medium, color: theme.colors.ink)
                            .lineLimit(1)
                        if isPinned {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(theme.colors.inkMuted.color)
                                .accessibilityLabel("已置顶")
                        }
                        Spacer(minLength: theme.geometry.space1)
                        if let timeText {
                            Text(timeText)
                                .ntText(NtToken.Typography.caption, weight: .regular, color: isUnread ? theme.accentText(on: theme.colors.surface) : theme.colors.inkMuted)
                                .monospacedDigit()
                        }
                    }

                    HStack(alignment: .firstTextBaseline, spacing: theme.geometry.space2) {
                        if let subtitle {
                            Text(subtitle)
                                .ntText(NtToken.Typography.bodySm, weight: .regular, color: theme.colors.inkMuted)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                        if badge > 0 {
                            NtBadge(count: badge)
                        }
                    }
                }

                if showsChevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.colors.inkMuted.withAlpha(0.7).color)
                }
            }
            .padding(.vertical, theme.geometry.space2)
            .padding(.horizontal, theme.geometry.space4)
            .contentShape(Rectangle())
        }
        .buttonStyle(NtPressableStyle(theme: theme, fill: .row))
        .accessibilityElement(children: .combine)
        .accessibilityValue(badge > 0 ? "\(badge) 条未读" : "")
        .accessibilityIdentifier(identifier ?? "")
    }

    @ViewBuilder
    private var leading: some View {
        if let avatar {
            avatar
        } else if let systemImage {
            ZStack {
                Circle()
                    .fill(theme.colors.surfaceRaised.color)
                    .frame(width: 32, height: 32)
                Image(systemName: systemImage)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(theme.colors.ink.color)
            }
        }
    }
}

/// 分组标题（设置页/列表分节）。全大写小字 + 字距，Telegram 的设置页同款。
public struct NtSectionHeader: View {
    let text: String
    let identifier: String?
    @Environment(\.ntTheme) private var theme

    public init(_ text: String, identifier: String? = nil) {
        self.text = text
        self.identifier = identifier
    }

    public var body: some View {
        Text(text)
            .ntText(NtToken.Typography.label, weight: .semibold, color: theme.colors.inkMuted)
            .tracking(0.6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, theme.geometry.space4)
            .padding(.top, theme.geometry.space6)
            .padding(.bottom, theme.geometry.space1)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier(identifier ?? "")
    }
}

/// 分组容器：圆角面板 + 行间 hairline（登录/设置页的成组列表）。
public struct NtGroup<Content: View>: View {
    let content: Content
    @Environment(\.ntTheme) private var theme

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        VStack(spacing: 0) {
            content
        }
        .background(
            RoundedRectangle(cornerRadius: theme.geometry.radiusPanel, style: .continuous)
                .fill(theme.colors.surfaceRaised.color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: theme.geometry.radiusPanel, style: .continuous)
                .strokeBorder(theme.colors.hairline.color, lineWidth: theme.geometry.hairline)
        )
        .padding(.horizontal, theme.geometry.space4)
    }
}
