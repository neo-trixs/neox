// nt-ui::components::inputbar —— 聊天输入栏。
//
// 吸收 Telegram `AttachmentTextInputPanelNode` 的结构与几处
// 「手感」细节：
// 1. **单行时是胶囊、多行时变圆角矩形**：高度随内容增长到上限（约 5 行），
//    超过后内部滚动，输入栏本身不再长高 —— 否则键盘一顶，聊天区只剩一条缝；
// 2. **发送键是状态机**：空输入 = 语音/附件键的占位（我们退化为禁用箭头），
//    有文字立刻变成实心箭头，且切换用 spring 而不是淡入淡出；
// 3. **回复/编辑横幅在输入框之上**，带左侧竖线（语义色 = clay accent），
//    横幅高度计入输入栏总高，键盘避让自然生效；
// 4. **发送后清空 + 触觉 medium**，不等网络往返（乐观 UI）。

import SwiftUI

public struct NtInputBar: View {
    @Binding var text: String
    let placeholder: String
    let reply: NtReplyPreviewModel?
    let onSend: (String) -> Void
    let onAttach: (() -> Void)?
    let onCancelReply: (() -> Void)?
    @Environment(\.ntTheme) private var theme
    @FocusState private var focused: Bool
    @NtState private var measuredHeight: CGFloat = 0

    public init(
        text: Binding<String>,
        placeholder: String = "消息",
        reply: NtReplyPreviewModel? = nil,
        onSend: @escaping (String) -> Void,
        onAttach: (() -> Void)? = nil,
        onCancelReply: (() -> Void)? = nil
    ) {
        self._text = text
        self.placeholder = placeholder
        self.reply = reply
        self.onSend = onSend
        self.onAttach = onAttach
        self.onCancelReply = onCancelReply
    }

    public var body: some View {
        VStack(spacing: 0) {
            Divider().overlay(theme.colors.hairline.color)

            if let reply {
                replyBanner(reply)
            }

            HStack(alignment: .bottom, spacing: theme.geometry.space2) {
                if let onAttach {
                    NtIconButton("paperclip", label: "附件", tint: theme.colors.inkMuted, action: onAttach)
                }

                field

                sendButton
            }
            .padding(.horizontal, theme.geometry.space2)
            .padding(.vertical, theme.geometry.space2)
        }
        .background(theme.chat.inputBackground.color)
    }

    // MARK: - 输入框

    private var field: some View {
        TextField(placeholder, text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .lineLimit(1...5)
            .focused($focused)
            .submitLabel(.send)
            .onSubmit(send)
            .accessibilityIdentifier("nt-input")
            .ntText(NtToken.Typography.bodyLg, color: theme.chat.inputText)
            .padding(.horizontal, theme.geometry.space2 + 2)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: fieldRadius, style: .continuous)
                    .fill(theme.chat.inputField.color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: fieldRadius, style: .continuous)
                    .strokeBorder(focused ? theme.colors.focusRing.withAlpha(0.55).color : .clear, lineWidth: 1.5)
            )
            .animation(.easeOut(duration: 0.12), value: focused)
    }

    /// 单行胶囊 → 多行圆角：Telegram 同款过渡（不是硬切换）。
    private var fieldRadius: CGFloat {
        let singleLine: CGFloat = 18
        return text.contains("\n") || text.count > 30 ? theme.geometry.radiusBubble / 2 : singleLine
    }

    // MARK: - 发送键

    private var sendButton: some View {
        Button(action: send) {
            Image(systemName: "arrow.up")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(theme.contrastText(on: canSend ? theme.chat.sendButton : theme.chat.sendButtonDisabled).color)
                .frame(width: 34, height: 34)
                .background(
                    Circle().fill(canSend ? theme.chat.sendButton.color : theme.chat.sendButtonDisabled.color)
                )
        }
        .buttonStyle(NtPressableStyle(theme: theme, fill: .lift))
        .disabled(!canSend)
        .animation(.interpolatingSpring(stiffness: 320, damping: 26), value: canSend)
        .accessibilityLabel("发送")
        .accessibilityIdentifier("nt-send")
        .padding(.bottom, 2)
    }

    private var canSend: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func send() {
        guard canSend else { return }
        let outgoing = text.trimmingCharacters(in: .whitespacesAndNewlines)
        NtHaptics.play(.medium)
        onSend(outgoing)
        text = ""
    }

    // MARK: - 回复横幅

    private func replyBanner(_ model: NtReplyPreviewModel) -> some View {
        HStack(spacing: theme.geometry.space2) {
            Rectangle()
                .fill(theme.colors.clayAccent.color)
                .frame(width: 2)
                .clipShape(Capsule())

            VStack(alignment: .leading, spacing: 1) {
                Text(model.author)
                    .ntText(NtToken.Typography.caption, weight: .semibold, color: theme.accentText(on: theme.colors.surfaceRaised))
                Text(model.snippet)
                    .ntText(NtToken.Typography.bodySm, color: theme.colors.inkMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let onCancelReply {
                NtIconButton("xmark", label: "取消回复", tint: theme.colors.inkMuted, size: 14, action: onCancelReply)
            }
        }
        .padding(.horizontal, theme.geometry.space4)
        .padding(.vertical, theme.geometry.space2)
        .background(theme.colors.surfaceRaised.color)
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

/// 输入栏要展示的「回复目标」。
public struct NtReplyPreviewModel: Sendable, Equatable {
    public let author: String
    public let snippet: String

    public init(author: String, snippet: String) {
        self.author = author
        self.snippet = snippet
    }
}
