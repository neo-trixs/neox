// nt-ui::chat::view —— 聊天记录滚动区 + 聊天头部。
//
// 吸收 Telegram 聊天的三条「行为」细节（不是视觉细节）：
// 1. **只在贴底时才自动跟随**：用户在往上翻历史时来了新消息，绝不抢滚动位置
//    （Telegram 的 `ChatController` 用 `canAutoscroll` 控制）；这里用
//    「距底 < 80pt」判定，贴底才滚；
// 2. **发送后立刻滚到底**（乐观 UI）；同理，键盘弹出时也滚到底；
// 3. **头部标题两行结构**：名字 + 副标题（在线/正在输入/最后上线），
//    副标题是动画切换的（过渡时高度固定，不抖）。
//
// 列表用 LazyVStack 而非 List：气泡有自定义绘制（尾巴超出 rect），
// List 的行裁剪会把尾巴吃掉。

import SwiftUI

public struct NtChatTranscript: View {
    let entries: [NtTranscriptEntry]
    let corners: NtBubbleCorners
    let showsAuthorNames: Bool
    let onReachTop: (() -> Void)?
    /// 点气泡（用于「回复」手势的入口；nil = 不可点）
    let onTapMessage: ((NtChatMessage) -> Void)?
    /// 气泡测试标识（默认 bubble-<id>）
    let bubbleIdentifier: ((NtChatMessage) -> String)?
    @Environment(\.ntTheme) private var theme
    @NtState private var isPinnedToBottom = true

    public init(
        entries: [NtTranscriptEntry],
        corners: NtBubbleCorners? = nil,
        showsAuthorNames: Bool = false,
        onReachTop: (() -> Void)? = nil,
        onTapMessage: ((NtChatMessage) -> Void)? = nil,
        bubbleIdentifier: ((NtChatMessage) -> String)? = nil
    ) {
        self.entries = entries
        self.corners = corners ?? NtBubbleCorners.canonical(theme: .light)
        self.showsAuthorNames = showsAuthorNames
        self.onReachTop = onReachTop
        self.onTapMessage = onTapMessage
        self.bubbleIdentifier = bubbleIdentifier
    }

    public var body: some View {
        GeometryReader { proxy in
            ScrollViewReader { scroller in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(entries) { entry in
                            row(entry, width: proxy.size.width)
                                .id(entry.id)
                                // 插入：从底部淡入 + 轻推；删除：仅淡出。
                                // （Telegram 的 ListView 用尺寸插值，这里用 SwiftUI
                                //  能给的最近似形式；见 docs §2.2）
                                .transition(
                                    .asymmetric(
                                        insertion: .opacity.combined(with: .move(edge: .bottom)),
                                        removal: .opacity
                                    )
                                )
                        }
                        Color.clear
                            .frame(height: 1)
                            .id(Self.bottomAnchor)
                    }
                    .padding(.vertical, theme.geometry.space2)
                    .background(
                        GeometryReader { inner in
                            Color.clear.preference(
                                key: NtBottomOffsetKey.self,
                                value: inner.frame(in: .named("nt-transcript")).maxY - proxy.size.height
                            )
                        }
                    )
                }
                .coordinateSpace(name: "nt-transcript")
                .onPreferenceChange(NtBottomOffsetKey.self) { distance in
                    // distance = 内容底部 - 视口底部；< 80 视为贴底
                    isPinnedToBottom = distance < 80
                }
                .onChange(of: entries.count) { _ in
                    guard isPinnedToBottom else { return }
                    withAnimation(.easeOut(duration: theme.motion.snapMs / 1000)) {
                        scroller.scrollTo(Self.bottomAnchor, anchor: .bottom)
                    }
                }
                .onAppear {
                    scroller.scrollTo(Self.bottomAnchor, anchor: .bottom)
                }
            }
        }
    }

    private static let bottomAnchor = "nt-transcript-bottom"

    @ViewBuilder
    private func row(_ entry: NtTranscriptEntry, width: CGFloat) -> some View {
        switch entry.kind {
        case let .daySeparator(label):
            NtDaySeparator(label)
        case .message:
            if let message = entry.message {
                VStack(alignment: .leading, spacing: 2) {
                    if showsAuthorNames && !message.isOutgoing && entry.isGroupStart {
                        Text(message.authorName)
                            .ntText(NtToken.Typography.caption, weight: .semibold, color: theme.accentText(on: theme.colors.surface))
                            .padding(.leading, theme.geometry.space4 + 4)
                    }
                    if let photo = message.photo {
                        NtMediaBubble(
                            message: message,
                            photo: photo,
                            neighbors: entry.neighbors,
                            corners: corners,
                            containerWidth: width
                        )
                        // 媒体气泡暂不带标识，点击仍挂在这一层
                        .contentShape(Rectangle())
                        .onTapGesture {
                            if let onTapMessage { onTapMessage(message) }
                        }
                    } else {
                        // 手势交给气泡本体：挂在整行会让 SwiftUI 把整行合成
                        // 一个无障碍元素，气泡就没有自己的焦点/边框了。
                        NtBubble(
                            message: message,
                            neighbors: entry.neighbors,
                            corners: corners,
                            containerWidth: width,
                            identifier: bubbleIdentifier?(message) ?? "bubble-\(message.id)",
                            onTap: onTapMessage.map { handler in { handler(message) } }
                        )
                    }
                }
                .padding(.top, entry.isGroupStart ? theme.geometry.space2 : 0)
            }
        }
    }
}

private struct NtBottomOffsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

// MARK: - 聊天头部（导航栏）

public struct NtChatHeader: View {
    public enum Subtitle: Sendable, Equatable {
        case none
        case text(String)
        case typing
        case online
    }

    let title: String
    let subtitle: Subtitle
    let avatar: NtAvatar?
    let onBack: (() -> Void)?
    let trailing: AnyView?
    @Environment(\.ntTheme) private var theme

    public init(
        title: String,
        subtitle: Subtitle = .none,
        avatar: NtAvatar? = nil,
        onBack: (() -> Void)? = nil,
        @ViewBuilder trailing: () -> some View = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.avatar = avatar
        self.onBack = onBack
        self.trailing = AnyView(trailing())
    }

    public var body: some View {
        HStack(spacing: theme.geometry.space2) {
            if let onBack {
                NtIconButton("chevron.left", label: "返回", identifier: "chat-back", action: onBack)
            }
            if let avatar {
                avatar.frame(width: 32, height: 32)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .ntText(NtToken.Typography.heading3, weight: .semibold, color: theme.colors.ink)
                    .lineLimit(1)
                subtitleView
                    .frame(height: 16, alignment: .leading)
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, theme.geometry.space1)
        .padding(.vertical, theme.geometry.space1)
        .frame(minHeight: 48)
        .background(theme.colors.surface.color)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(theme.colors.hairline.color)
                .frame(height: theme.geometry.hairline)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var subtitleView: some View {
        switch subtitle {
        case .none:
            EmptyView()
        case let .text(value):
            Text(value)
                .ntText(NtToken.Typography.caption, color: theme.colors.inkMuted)
                .lineLimit(1)
        case .typing:
            NtTypingIndicator(tint: theme.accentText(on: theme.colors.surface))
        case .online:
            Text("在线")
                .ntText(NtToken.Typography.caption, color: theme.chat.presenceOnline)
        }
    }
}
