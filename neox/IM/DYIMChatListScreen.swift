//
//  DYIMChatListScreen.swift
//  Telegram 观感的会话列表 + 聊天页（T2/T3 的第一刀）
//
//  只吃三样东西：DYIMStore 的快照、DYIMPresentation（颜色/文案/度量）、DYIMFeed（拉取动作）。
//  规矩：视图不许自己算未读数、不许自己拼「昨天」，也不许持有消息数组。
//

import SwiftUI
import UserNotifications

// MARK: - 会话列表

struct DYIMChatListScreen: View {
    @Environment(\.dyIMPresentation) private var presentation
    @Environment(\.colorScheme) private var scheme
    @State private var revision: UInt64 = 0
    /// 系统通知权限开着吗（关着就在顶部提示"收不到提醒"——参考图第一行就是这件事）
    @State private var noticesOn = true
    /// 系统通知权限开着吗（关着就在顶部提示"收不到提醒" —— 参考图第一行就是这件事）
    @State private var query = ""
    @State private var openChat: DYIMChat?
    @State private var showModelSettings = false
    @State private var showNetworkSettings = false
    /// 信息页的登录入口（私信属于账号，没登录就只有一句提示）
    @State private var showLogin = false

    /// 作为标签页被全屏包住时，需要自己收起来；作为导航推入时留空
    var onClose: (() -> Void)?
    var onOpenLegacy: (() -> Void)?

    private var feed: DYIMFeed { .shared }
    private var store: DYIMStore { .shared }

    /// 信息页只放**登录账号的私信与对话**（用户口径）。
    /// AI 会话、群聊、局域网房间都不在这里 —— 它们不是"谁给我发的消息"，
    /// 混在私信列表里只会让「有谁找过我」这件事看不清。
    private var chats: [DYIMChat] {
        _ = revision   // 订阅靠这个版本号推动重算
        guard feed.isSignedIn else { return [] }
        let all = store.conversationSnapshot().filter { $0.kind == .direct }
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.preview.localizedCaseInsensitiveContains(query)
        }
    }

    private func refreshNoticePermission() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        noticesOn = settings.authorizationStatus == .authorized
            || settings.authorizationStatus == .provisional
    }

    @ViewBuilder
    private var noticesRows: some View {
        if !noticesOn {
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "bell.slash")
                        .font(.system(size: 13))
                    Text("当前无法接收朋友的消息提醒")
                        .font(DYTelegram.ListWeChat.previewFont)
                    Spacer(minLength: 6)
                    Text("打开提醒")
                        .font(DYTelegram.ListWeChat.previewFont)
                    Image(systemName: "chevron.right").font(.system(size: 11))
                }
                .foregroundStyle(presentation.color(.subtitle))
                .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
            .listRowBackground(presentation.color(.listBackground))
            .accessibilityIdentifier("im.notice.off")
        }

        Button {
            NotificationCenter.default.post(name: .dyOpenInteractions, object: nil)
        } label: {
            HStack(spacing: DYTelegram.ListWeChat.avatarTitleSpacing) {
                ZStack {
                    RoundedRectangle(cornerRadius: DYTelegram.ListWeChat.avatarRadius, style: .continuous)
                        .fill(DYDesign.Palette.danger.opacity(0.85))
                        .frame(width: DYTelegram.ListWeChat.avatarSize,
                               height: DYTelegram.ListWeChat.avatarSize)
                    Image(systemName: "heart.fill")
                        .font(.system(size: 20))
                        .foregroundStyle(presentation.color(.unreadBadgeText))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("互动消息").font(DYTelegram.ListWeChat.titleFont)
                    Text(interactionSummary)
                        .font(DYTelegram.ListWeChat.previewFont)
                        .foregroundStyle(presentation.color(.subtitle))
                        .lineLimit(1)
                }
            }
            .padding(.vertical, DYTelegram.ListWeChat.rowVerticalPadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("im.interactions")
    }

    /// 互动消息的副标题：有数据说数据，没数据就说清楚"这里是干什么的"
    private var interactionSummary: String {
        // 本页拿不到通知未读数（那在宿主页）；这里只描述用途，不编数字
        "别人赞过你、评论过你都会出现在这里"
    }

    /// 微信的未读角标：红底白字、最小 18pt 的圆角方块，压在头像右上角；>99 收成 99+
    @ViewBuilder
    var body: some View {
        List {
            // 参考图（抖音消息页）最上面两行：提醒开关提示条 + 「互动消息」入口。
            // 这两行不是装饰：一个是"我收不到提醒也不知道"，一个是"谁来找过我"的汇总。
            noticesRows
            if chats.isEmpty {
                emptyState
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            } else {
                ForEach(chats) { chat in
                    Button {
                        openChat = chat
                    } label: {
                        DYIMChatRow(chat: chat)
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
                    .listRowSeparatorTint(presentation.color(.separator))
                    .accessibilityIdentifier("im.row.\(chat.id)")
                    .contextMenu {
                        Button {
                            store.setPinned(!chat.isPinned, conversationID: chat.id)
                        } label: {
                            Label(chat.isPinned ? "取消置顶" : "置顶",
                                  systemImage: chat.isPinned ? "pin.slash" : "pin")
                        }
                        .accessibilityIdentifier("im.pin")
                        Button {
                            store.setMuted(!chat.isMuted, conversationID: chat.id)
                        } label: {
                            Label(chat.isMuted ? "开启通知" : "静音",
                                  systemImage: chat.isMuted ? "bell" : "bell.slash")
                        }
                        .accessibilityIdentifier("im.mute")
                        Divider()
                        Button(role: .destructive) {
                            store.remove(conversationID: chat.id)
                        } label: {
                            Label("删除会话", systemImage: "trash")
                        }
                        .accessibilityIdentifier("im.delete")
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background { DYDesign.GlassBackdrop() }
        .modifier(DYDesign.GlassBar())
        .scrollContentBackground(.hidden)
        .background(presentation.color(.listBackground))
        .searchable(text: $query, prompt: Text(presentation.strings.search))
        .accessibilityIdentifier("im.search")
        .navigationTitle(presentation.strings.chatsTitle)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await feed.refresh() }
        // 登录成功 → 立刻重拉会话（不等用户重进页面）。
        // 退登 → 也走这条：清掉旧账号的会话，别让下一个登录的人看到别人的私信。
        .onReceive(NotificationCenter.default.publisher(for: .dyAccountChanged)) { _ in
            Task { await feed.refresh() }
        }
        .task {
            await refreshNoticePermission()
            // 没登录就别打网络：直接把话说清楚
            guard feed.isSignedIn else { return }
            await feed.refresh()
        }
        .fullScreenCover(item: $openChat) { chat in
            NavigationStack {
                DYIMChatScreen(chat: chat)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(presentation.strings.back) { openChat = nil }
                                .accessibilityIdentifier("im.back")
                        }
                    }
            }
        }
        .ddOnChange(of: store.sequenceMarker) { _, _ in revision &+= 1 }
        .sheet(isPresented: $showLogin, onDismiss: { Task { await feed.refresh() } }) {
            DYAppLoginScreen()
        }
        // 左缘右滑关闭：左上角不再放可见返回键（用户口径）。
        // 手势兜底，避免"没有返回键 + 底栏被盖住"时无处可退。
        .overlay(alignment: .leading) {
            if let onClose {
                Rectangle()
                    .fill(Color.clear)
                    .frame(width: 20)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 12).onEnded { value in
                        if value.translation.width > 60 { onClose() }
                    })
                    .accessibilityHidden(true)
            }
        }
        .toolbar {
            if let onClose {
                // 左上角不再放返回键；右上角留搜索/设置，标题居中（参考图口径）
                ToolbarItem(placement: .principal) { EmptyView() }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        showModelSettings = true
                    } label: { Label("模型与网络", systemImage: "brain") }
                    .accessibilityIdentifier("im.menu.connect")
                    if let onOpenLegacy {
                        Divider()
                        Button {
                            onOpenLegacy()
                        } label: { Label("抖音私信（旧版）", systemImage: "clock.arrow.circlepath") }
                    }
                } label: {
                    Image(systemName: "square.and.pencil")
                }
                .accessibilityIdentifier("im.menu")
            }
        }
        .sheet(isPresented: $showModelSettings) {
            NavigationStack {
                DYIMConnectSettingsScreen()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showModelSettings = false }
                        }
                    }
            }
        }
        .accessibilityIdentifier("im.list")
        .overlay(alignment: .bottom) { statusBar }
        .dyIMPresentation(scheme)
    }

    @ViewBuilder
    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "bubble.left.and.bubble.right")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(presentation.color(.subtitle))
            Text(feed.isSignedIn ? presentation.strings.emptyInbox : presentation.strings.needsLogin)
                .font(.system(size: 15))
                .foregroundStyle(presentation.color(.subtitle))
                .multilineTextAlignment(.center)

            // 空状态：只讲「怎么把私信弄出来」。
            // 以前这里是三步引导（配模型 / 设房间口令 / 开 AI 会话）——那些是 AI 会话的入口，
            // 而信息页现在只放登录账号的私信与对话，引导跟着一起简化。
            VStack(alignment: .leading, spacing: 10) {
                if !feed.isSignedIn {
                    step(done: false,
                         title: "登录抖音账号",
                         detail: "私信属于账号：登录后才看得到谁给你发过消息") {
                        showLogin = true
                    }
                } else {
                    step(done: !store.conversationSnapshot().isEmpty,
                         title: "导入账号会话",
                         detail: DYIdentityStore.load().nickname.isEmpty
                            ? "把登录账号的私信接进这个列表"
                            : "从 \(DYIdentityStore.load().nickname) 导入") {
                        Task { await feed.refresh() }
                    }
                }
            }
            .padding(16)
            .background(presentation.color(.listRow),
                        in: RoundedRectangle(cornerRadius: DYDesign.Radius.card, style: .continuous))
            .padding(.horizontal, 24)
            .accessibilityIdentifier("im.onboarding")
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 80)
        .accessibilityIdentifier("im.empty")
    }

    /// 一步引导：做完了打勾（勾是状态，不是装饰）
    private func step(done: Bool, title: String, detail: String,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 17))
                    .foregroundStyle(done ? presentation.color(.accent) : presentation.color(.subtitle))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(presentation.color(.title))
                    Text(detail)
                        .font(.system(size: 12))
                        .foregroundStyle(presentation.color(.subtitle))
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                if !done {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(presentation.color(.subtitle))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("im.step.\(title.prefix(2))")
    }

    /// 只显示「真的失败了」，而不是拿零条会话冒充空列表
    @ViewBuilder
    private var statusBar: some View {
        if let error = feed.status.lastError, !error.isEmpty {
            Text(error)
                .font(.system(size: 13))
                // 反色：亮色模式是黑底白字，深色模式自动变成白底黑字（都看得见）
                .foregroundStyle(presentation.color(.listBackground))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(presentation.color(.title).opacity(0.88), in: Capsule())
                .padding(.bottom, 16)
                .accessibilityIdentifier("im.error")
        }
    }
}

// MARK: - 会话行（Telegram 度量全部走 presentation.metrics）

struct DYIMChatRow: View {
    @Environment(\.dyIMPresentation) private var presentation
    let chat: DYIMChat

    /// WeChat 口径（DYTelegram.ListWeChat）：头像 48 + 未读红点在**头像右上角**，
    /// 标题 16 常规、摘要 14 次要、时间 12。原来那套是 Telegram 的（54/17 semibold/红色胶囊在右下），
    /// 用户要的是"会话界面和微信一致"，所以这里按微信排。
    private var m: DYTelegram.ListWeChat.Type { DYTelegram.ListWeChat.self }

    var body: some View {
        HStack(alignment: .top, spacing: m.avatarTitleSpacing) {
            avatar
                .overlay(alignment: .topTrailing) { unreadBadge.offset(x: 8, y: -6) }
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(chat.title)
                        .font(m.titleFont)
                        .foregroundStyle(presentation.color(.title))
                        .lineLimit(1)
                    if chat.isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(presentation.color(.subtitle))
                    }
                    Spacer(minLength: 8)
                    Text(presentation.timeLabel(chat.lastAt))
                        .font(m.timeFont)
                        .foregroundStyle(presentation.color(.subtitle))
                        .monospacedDigit()
                }
                Text(chat.preview)
                    .font(m.previewFont)
                    .foregroundStyle(presentation.color(.subtitle))
                    .lineLimit(1)
                // 对方是谁、从哪台设备来：平台 + 地址（有才显示；微信没有这行，属于我们多给的在场感）
                if let platform = chat.peerPlatform, !platform.isEmpty {
                    Text([platform, chat.peerHost].compactMap { $0 }
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 11))
                        .foregroundStyle(presentation.color(.subtitle).opacity(0.8))
                        .lineLimit(1)
                        .accessibilityIdentifier("im.peer.\(chat.id)")
                }
            }
        }
        .padding(.horizontal, m.rowHorizontalPadding)
        .padding(.vertical, m.rowVerticalPadding)
        .frame(minHeight: m.rowMinHeight, alignment: .top)
        .contentShape(Rectangle())
    }

    /// 顶部两条：提醒提示条 + 互动消息（参考图口径）
    @ViewBuilder
    private var unreadBadge: some View {
        if chat.unreadCount > 0 {
            Text(chat.unreadCount > 99 ? "99+" : "\(chat.unreadCount)")
                .font(DYTelegram.ListWeChat.badgeFont)
                .foregroundStyle(presentation.color(.unreadBadgeText))
                .padding(.horizontal, 5)
                .frame(minWidth: DYTelegram.ListWeChat.badgeMinWidth,
                       minHeight: DYTelegram.ListWeChat.badgeMinWidth)
                .background(presentation.color(.unreadBadge),
                            in: RoundedRectangle(cornerRadius: DYTelegram.ListWeChat.badgeCorner,
                                                 style: .continuous))
                .accessibilityIdentifier("im.unread")
        }
    }

    /// 微信头像：48×48 的**圆角方**（不是圆），没头像时用名字首字
    private var avatar: some View {
        ZStack {
            RoundedRectangle(cornerRadius: DYTelegram.ListWeChat.avatarRadius, style: .continuous)
                .fill(presentation.color(.accent).opacity(0.85))
            Text(String(chat.title.prefix(1)))
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(presentation.color(.unreadBadgeText))
        }
        .frame(width: DYTelegram.ListWeChat.avatarSize, height: DYTelegram.ListWeChat.avatarSize)
    }
}
