// NeoxApp —— 应用入口。
//
// 装配顺序（唯一入口，子视图不再各自算主题）：
//   AppModel（状态） → .ntThemed(mode)（主题下发） → RootView（Tab 骨架）
//
// 主题模式是**用户态**（持久化到 UserDefaults），与 Telegram 的
// `PresentationThemeSettings` 同思路：外观是可变的运行时状态，不是编译期常量。

import SwiftUI
import NtUI

#if canImport(UIKit)
import UIKit
#endif

@main
struct NeoxApp: App {
    @NtStateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .ntThemed(model.themeMode)
                .tint(NtTheme.light.colors.clayAccent.color)
                // 状态栏/导航条底色跟随主题，避免亮色皮肤下出现暗色条
                #if canImport(UIKit)
                .preferredColorScheme(model.themeMode == .system ? nil : (model.themeMode == .dark ? .dark : .light))
                #endif
        }
    }
}

/// 一张会话的摘要（列表行数据）。
struct ChatSummary: Identifiable, Hashable {
    let id: String
    let title: String
    let subtitle: String
    let time: String
    let unread: Int
    let pinned: Bool
    let avatarSeed: String
    let initials: String
    let isOutgoingLast: Bool

    /// 展示用副标题：自己发的最后一条带「你: 」前缀（Telegram 同款）。
    var displaySubtitle: String {
        isOutgoingLast ? "你: \(subtitle)" : subtitle
    }
}

/// 全局状态。
///
/// 用 ObservableObject 而不是 @Observable 宏：本机工具链不带 SwiftUI/观察宏插件，
/// 宏写法在验证腿上编译不过（见 NtState.swift 的说明）。@Published 是属性包装器，
/// 两种工具链都成立。
@MainActor
final class AppModel: ObservableObject {
    // MARK: - 外观（用户态，持久化）

    @Published var themeMode: NtThemeMode = .system {
        didSet { UserDefaults.standard.set(themeMode.rawValue, forKey: Self.themeKey) }
    }

    /// 气泡主圆角（正典 token = 22；设置页可调，演示「主题是数据」）
    @Published var bubbleMainRadius: Double = 22
    @Published var mergeBubbleCorners: Bool = true
    @Published var hasTails: Bool = true

    // MARK: - 数据

    @Published var chats: [ChatSummary] = AppModel.fixtureChats
    @Published private(set) var messages: [String: [NtChatMessage]] = AppModel.fixtureMessages
    @Published private(set) var typingChats: Set<String> = []
    @Published var draft: String = ""

    private static let themeKey = "neox.themeMode"

    /// 发送协议（幂等 / 竞态 / 状态机）。纯逻辑，见 NtSendPipeline。
    private var pipeline = NtSendPipeline()

    init() {
        // CI 截图的启动参数优先（Debug）；否则读用户上次选择。
        if let forced = LaunchOptions.themeMode {
            themeMode = forced
        } else if let raw = UserDefaults.standard.string(forKey: Self.themeKey),
                  let mode = NtThemeMode(rawValue: raw) {
            themeMode = mode
        } else {
            themeMode = .system
        }
    }

    /// 当前用户设定的气泡圆角策略。
    var bubbleCorners: NtBubbleCorners {
        NtBubbleCorners(
            mainRadius: bubbleMainRadius,
            // 辅助圆角与主圆角保持正典比例（主 22 : 辅 8 = 1 : 0.36）
            auxiliaryRadius: max(6, (bubbleMainRadius * 0.36).rounded()),
            mergeBubbleCorners: mergeBubbleCorners,
            hasTails: hasTails
        )
    }

    func conversation(_ chatId: String) -> [NtChatMessage] {
        messages[chatId] ?? []
    }

    // MARK: - 发送（乐观 UI + 投递状态推进 + 模拟对方回话）

    func send(_ text: String, to chatId: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let outgoingId = UUID().uuidString
        // 幂等：同一个 clientId 连点两次只入队一次（这里 clientId 每次新生成，
        // 但 UI 层的重复调用（例如键盘回车 + 点发送）会因文本已被清空而天然去重）
        guard pipeline.enqueue(clientId: outgoingId, text: trimmed, conversation: chatId) != nil else { return }
        let now = Date()
        var list = conversation(chatId)
        list.append(
            NtChatMessage(
                id: outgoingId,
                authorId: "me",
                authorName: "我",
                isOutgoing: true,
                text: trimmed,
                date: now,
                delivery: NtSendPipeline.delivery(for: pipeline.state(of: outgoingId) ?? .queued)
            )
        )
        withAnimation(.easeOut(duration: 0.22)) {
            messages[chatId] = list
            bumpChat(chatId, lastText: trimmed, isOutgoing: true)
        }

        // 投递状态：sending → sent → read（演示气泡右侧勾标记的三种状态）
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            self.advanceDelivery(chatId: chatId, messageId: outgoingId, to: .sent, ackSeq: 1)
            try? await Task.sleep(nanoseconds: 900_000_000)
            self.advanceDelivery(chatId: chatId, messageId: outgoingId, to: .read, ackSeq: 2)
        }

        // 模拟对方：先「正在输入」，再回一条
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            self.typingChats.insert(chatId)
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            self.typingChats.remove(chatId)
            self.appendIncoming(to: chatId, text: Self.reply(for: trimmed))
        }
    }

    private func advanceDelivery(
        chatId: String,
        messageId: String,
        to delivery: NtChatMessage.Delivery,
        ackSeq: Int
    ) {
        // 协议层先判：非法迁移 / 过期 ack 一律丢弃，UI 不会被拉回旧态
        let target: NtSendState
        switch delivery {
        case .sent: target = .sent
        case .read: target = .read
        case .failed: target = .failed
        case .sending: target = .sending
        }
        guard pipeline.apply(clientId: messageId, to: target, ackSeq: ackSeq) else { return }

        guard var list = messages[chatId],
              let index = list.firstIndex(where: { $0.id == messageId })
        else { return }
        let old = list[index]
        list[index] = NtChatMessage(
            id: old.id,
            authorId: old.authorId,
            authorName: old.authorName,
            isOutgoing: old.isOutgoing,
            text: old.text,
            date: old.date,
            delivery: delivery,
            replyTo: old.replyTo,
            photo: old.photo
        )
        messages[chatId] = list
    }

    private func appendIncoming(to chatId: String, text: String) {
        guard var list = messages[chatId] else { return }
        let author = chats.first(where: { $0.id == chatId })?.title ?? "对方"
        list.append(
            NtChatMessage(
                id: UUID().uuidString,
                authorId: chatId,
                authorName: author,
                isOutgoing: false,
                text: text,
                date: Date(),
                delivery: .sent
            )
        )
        withAnimation(.easeOut(duration: 0.22)) {
            messages[chatId] = list
            bumpChat(chatId, lastText: text, isOutgoing: false)
        }
    }

    private func bumpChat(_ chatId: String, lastText: String, isOutgoing: Bool) {
        guard let index = chats.firstIndex(where: { $0.id == chatId }) else { return }
        let old = chats[index]
        chats[index] = ChatSummary(
            id: old.id,
            title: old.title,
            subtitle: lastText,
            time: Self.timeString(Date()),
            unread: isOutgoing ? old.unread : 0,
            pinned: old.pinned,
            avatarSeed: old.avatarSeed,
            initials: old.initials,
            isOutgoingLast: isOutgoing
        )
    }

    func markRead(_ chatId: String) {
        guard let index = chats.firstIndex(where: { $0.id == chatId }), chats[index].unread != 0 else { return }
        let old = chats[index]
        chats[index] = ChatSummary(
            id: old.id, title: old.title, subtitle: old.subtitle, time: old.time,
            unread: 0, pinned: old.pinned, avatarSeed: old.avatarSeed,
            initials: old.initials, isOutgoingLast: old.isOutgoingLast
        )
    }

    static func timeString(_ date: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }

    private static func reply(for incoming: String) -> String {
        if incoming.contains("?") || incoming.contains("？") {
            return "好问题。我看一下源码里的门禁再回你。"
        }
        if incoming.contains("气泡") || incoming.contains("圆角") {
            return "圆角是主 22 / 辅 8，合并处用辅助值 —— 和 Telegram 同一条规则。"
        }
        return "收到。我这边把 nt-ui 的形状层跑了一遍，合并与尾巴都对齐了。"
    }
}

// MARK: - 夹具（不联网，纯本地演示）

extension AppModel {
    static let fixtureChats: [ChatSummary] = [
        ChatSummary(
            id: "nt-ui", title: "nt-ui 框架", subtitle: "合并圆角改完了，尾巴只留组末条",
            time: "10:24", unread: 2, pinned: true,
            avatarSeed: "ntui", initials: "NT", isOutgoingLast: false
        ),
        ChatSummary(
            id: "neox-ios", title: "neox iOS", subtitle: "project.yml 跑通了 xcodegen",
            time: "09:58", unread: 0, pinned: true,
            avatarSeed: "neoxios", initials: "NI", isOutgoingLast: true
        ),
        ChatSummary(
            id: "design", title: "设计令牌", subtitle: "clay 在白底只有 3.1:1，正文要安全档",
            time: "昨天", unread: 0, pinned: false,
            avatarSeed: "tokens", initials: "DT", isOutgoingLast: false
        ),
        ChatSummary(
            id: "telegram", title: "Telegram 抄作业笔记", subtitle: "ListView 只渲染可见区 + 一屏预载",
            time: "昨天", unread: 5, pinned: false,
            avatarSeed: "tg", initials: "TG", isOutgoingLast: false
        ),
        ChatSummary(
            id: "release", title: "发布流水线", subtitle: "未签名 IPA 已上传",
            time: "周一", unread: 0, pinned: false,
            avatarSeed: "ci", initials: "CI", isOutgoingLast: true
        ),
    ]

    static let fixtureMessages: [String: [NtChatMessage]] = {
        let base = LaunchOptions.fixtureAnchor.addingTimeInterval(-3_600)
        func m(_ id: String, _ author: String, _ ai: String, _ text: String, _ out: Bool, _ delta: TimeInterval, reply: NtReplyPreviewModel? = nil) -> NtChatMessage {
            NtChatMessage(
                id: id, authorId: ai, authorName: author, isOutgoing: out,
                text: text, date: base.addingTimeInterval(delta), delivery: .read, replyTo: reply
            )
        }
        return [
            "nt-ui": [
                m("a1", "我", "ai", "看一下气泡的合并规则", true, 0),
                m("a2", "nt-ui", "ntui", "好，规则是三条：同作者、同日、间隔 ≤5 分钟。", false, 40),
                m("a3", "nt-ui", "ntui", "组中间用辅助圆角 8，首尾用主圆角 22。", false, 55),
                m("a4", "nt-ui", "ntui", "尾巴只在组末条、只在自己那一侧。", false, 70),
                m("a5", "我", "ai", "内边距和 Telegram 一致吗？", true, 240),
                m("a6", "nt-ui", "ntui", "水平 10 / 垂直 7，最大宽度 76%。", false, 300),
                m("a7", "nt-ui", "ntui", "另外时间戳用 tabular-nums，数字宽度不抖。", false, 320,
                  reply: NtReplyPreviewModel(author: "我", snippet: "内边距和 Telegram 一致吗？")),
                NtChatMessage(
                    id: "a8", authorId: "ntui", authorName: "nt-ui", isOutgoing: false,
                    text: "", date: base.addingTimeInterval(340), delivery: .read,
                    photo: NtPhotoPayload(
                        aspectRatio: 4.0 / 3.0,
                        placeholder: NtRGBA.token("#2A3B4D"),
                        accessibilityDescription: "气泡四角合并示意图",
                        caption: "这就是合并后的效果（组首/组中/组末）。"
                    )
                ),
            ],
            "neox-ios": [
                m("b1", "我", "ai", "project.yml 能生成工程了吗", true, 0),
                m("b2", "neox iOS", "neoxios", "能，xcodegen 通过，sources 指到 NtUI 与 Neox。", false, 90),
                m("b3", "neox iOS", "neoxios", "真机构建要走 CI（本机无 iOS SDK）。", false, 110),
            ],
            "design": [
                m("c1", "设计令牌", "tokens", "clay 在白底 3.1:1，只能当图形色。", false, 0),
                m("c2", "设计令牌", "tokens", "正文场景走 accentText 安全档，自动压暗到 4.5。", false, 25),
            ],
            "telegram": [
                m("d1", "Telegram 抄作业笔记", "tg", "ListView 只渲染可见区 + 上下各一屏。", false, 0),
                m("d2", "Telegram 抄作业笔记", "tg", "高度自报并缓存，滚动只做偏移查找。", false, 30),
                m("d3", "Telegram 抄作业笔记", "tg", "导航 pop 用欠阻尼 spring，回弹一次即停。", false, 60),
            ],
            "release": [
                m("e1", "发布流水线", "ci", "未签名 IPA 已上传到制品库。", false, 0),
                m("e2", "我", "ai", "好，等 CI 绿灯再合并。", true, 120),
            ],
        ]
    }()
}
