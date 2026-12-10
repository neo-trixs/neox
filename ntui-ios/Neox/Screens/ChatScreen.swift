// ChatScreen —— 会话页装配。
//
// 装配顺序：头部（自定义）→ 记录区（NtChatTranscript）→ 输入栏（NtInputBar）
// 三条交互行为对齐 Telegram：
// 1. 进会话即标记已读（列表角标清零）；
// 2. 点气泡 → 进入「回复」态，输入栏上方出现回复横幅，可取消；
// 3. 发送后乐观插入（delivery = sending），再推进 sent/read；对方回话前先「正在输入」。
//
// 键盘避让交给系统的 safeArea（输入栏在 VStack 最底部，SwiftUI 自动顶起）。

import SwiftUI
import NtUI

struct ChatScreen: View {
    let chatId: String
    /// iPad 分栏下没有「返回」（详情常驻），头部不画返回键。
    var showsBack: Bool = true
    @EnvironmentObject private var model: AppModel
    @Environment(\.ntTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @NtState private var input = ""
    @NtState private var replyTarget: NtReplyPreviewModel?

    private var chat: ChatSummary? { model.chats.first { $0.id == chatId } }

    private var entries: [NtTranscriptEntry] {
        NtTranscript.build(
            messages: model.conversation(chatId),
            dayLabel: { date in
                if Calendar.current.isDateInToday(date) { return "今天" }
                if Calendar.current.isDateInYesterday(date) { return "昨天" }
                let c = Calendar.current.dateComponents([.month, .day], from: date)
                return "\(c.month ?? 1)月\(c.day ?? 1)日"
            }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            NtChatHeader(
                title: chat?.title ?? "会话",
                subtitle: subtitle,
                avatar: chat.map {
                    NtAvatar(initials: $0.initials, seed: $0.avatarSeed, size: 32)
                },
                onBack: showsBack ? { dismiss() } : nil,
                trailing: {
                    NtIconButton("ellipsis", label: "更多") {}
                }
            )

            NtChatTranscript(
                entries: entries,
                corners: model.bubbleCorners,
                showsAuthorNames: false,
                onTapMessage: { message in
                    NtHaptics.play(.light)
                    replyTarget = NtReplyPreviewModel(
                        author: message.isOutgoing ? "我" : message.authorName,
                        snippet: message.text
                    )
                }
            )
            .background(theme.chat.canvas.color)

            NtInputBar(
                text: $input,
                placeholder: "消息",
                reply: replyTarget,
                onSend: { text in
                    model.send(text, to: chatId)
                    replyTarget = nil
                },
                onAttach: { NtHaptics.play(.light) },
                onCancelReply: { replyTarget = nil }
            )
        }
        .background(theme.chat.canvas.color)
        .ntHiddenSystemNavBar()
        .onAppear { model.markRead(chatId) }
        .animation(.easeOut(duration: theme.motion.snapMs / 1000), value: replyTarget)
    }

    private var subtitle: NtChatHeader.Subtitle {
        if model.typingChats.contains(chatId) { return .typing }
        return chat?.unread == 0 ? .online : .text("最近在线")
    }
}

