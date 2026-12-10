// SmokeTests —— 视图构造冒烟。
//
// SwiftUI 视图是纯值：构造（不渲染）就能抓到「缺依赖 / 除零 / 强制解包」
// 这类崩溃。渲染层（像素）由截图腿管（本机无 iOS 模拟器），这里只保证
// 「装配得起来」。
//
// 覆盖：气泡（四种合并态 × 收发）、记录区、输入栏、头部、列表行、空状态、
//       两种主题下的发送键/角标对比度取值路径。

import SwiftUI
import Testing
@testable import NtUI

@Suite("View smoke")
@MainActor
struct SmokeTests {
    let message = NtChatMessage(
        id: "1",
        authorId: "u1",
        authorName: "nt-ui",
        isOutgoing: false,
        text: "组中间用辅助圆角 8，首尾用主圆角 22。",
        date: Date(),
        delivery: .read
    )

    @Test("气泡各合并态可构造（亮/暗 × 收/发）")
    func bubbles() {
        for theme in [NtTheme.light, NtTheme.dark] {
            for neighbors in [NtBubbleNeighbors.single, .first, .middle, .last, .side, .extracted] {
                for outgoing in [true, false] {
                    let msg = NtChatMessage(
                        id: "x", authorId: "a", authorName: "a", isOutgoing: outgoing,
                        text: "hi", date: Date()
                    )
                    _ = NtBubble(message: msg, neighbors: neighbors, corners: .canonical(theme: theme), containerWidth: 390)
                        .ntTheme(theme)
                    _ = NtBubbleShape(
                        radii: NtBubbleCorners.canonical(theme: theme).radii(incoming: !outgoing, neighbors: neighbors),
                        incoming: !outgoing
                    ).path(in: CGRect(x: 0, y: 0, width: 180, height: 40))
                }
            }
        }
    }

    @Test("记录区与输入栏可构造")
    func transcriptAndInput() {
        let entries = NtTranscript.build(
            messages: (0..<5).map { i in
                NtChatMessage(
                    id: "\(i)", authorId: "u", authorName: "u", isOutgoing: i % 2 == 0,
                    text: "消息 \(i)", date: Date().addingTimeInterval(Double(i) * 30)
                )
            },
            dayLabel: { _ in "今天" }
        )
        #expect(entries.count >= 6, "应有日期分隔 + 5 条消息")

        _ = NtChatTranscript(entries: entries, corners: .canonical(theme: .light))
            .ntTheme(.light)
        _ = NtInputBar(
            text: .constant("草稿"),
            reply: NtReplyPreviewModel(author: "我", snippet: "内边距和 Telegram 一致吗？"),
            onSend: { _ in },
            onAttach: {},
            onCancelReply: {}
        ).ntTheme(.dark)
    }

    @Test("头部 / 行 / 角标 / 空状态可构造")
    func chrome() {
        _ = NtChatHeader(title: "nt-ui 框架", subtitle: .typing, avatar: NtAvatar(initials: "NT", seed: "ntui"))
            .ntTheme(.light)
        _ = NtCell(
            title: "设计令牌",
            subtitle: "clay 在白底只有 3.1:1",
            timeText: "昨天",
            avatar: NtAvatar(initials: "DT", seed: "tokens"),
            badge: 5,
            isUnread: true,
            isPinned: true,
            showsChevron: true
        ).ntTheme(.dark)
        _ = NtBadge(count: 120).ntTheme(.light)
        _ = NtEmptyState(systemImage: "bubble.left", title: "没有会话", message: "开始新的对话。")
            .ntTheme(.light)
        _ = NtButton("发送", variant: .primary, icon: "arrow.up") {}.ntTheme(.light)
        _ = NtIconButton("ellipsis", label: "更多") {}.ntTheme(.dark)
    }

    @Test("主题切换不改变 token 派生值")
    func themeResolution() {
        #expect(NtTheme.automatic(for: .dark) == NtTheme.dark)
        #expect(NtTheme.automatic(for: .light) == NtTheme.light)
        #expect(NtTheme.light.isDark == false)
        #expect(NtTheme.dark.isDark == true)
        #expect(NtTheme.light.geometry == NtTheme.dark.geometry, "几何与模式无关")
        #expect(NtTheme.light.motion == NtTheme.dark.motion, "动效与模式无关")
    }

    @Test("分组策略可覆写（10 分钟）")
    func customPolicy() {
        let base = Date()
        let a = NtChatMessage(id: "1", authorId: "u", authorName: "u", isOutgoing: false, text: "a", date: base)
        let b = NtChatMessage(id: "2", authorId: "u", authorName: "u", isOutgoing: false, text: "b", date: base.addingTimeInterval(600))
        #expect(!NtTranscript.sameGroup(a, b, policy: .canonical, calendar: .current))
        #expect(NtTranscript.sameGroup(a, b, policy: NtGroupingPolicy(maxGap: 900), calendar: .current))
    }

    @Test("字号阶可按名取到")
    func typeLookup() {
        #expect(NtType.step("body")?.size == 14)
        #expect(NtType.step("display")?.lineHeight == 40)
        #expect(NtType.step("nope") == nil)
    }
}
