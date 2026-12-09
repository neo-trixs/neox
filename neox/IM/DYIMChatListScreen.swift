//
//  DYIMChatListScreen.swift
//  Telegram 观感的会话列表 + 聊天页（T2/T3 的第一刀）
//
//  只吃三样东西：DYIMStore 的快照、DYIMPresentation（颜色/文案/度量）、DYIMFeed（拉取动作）。
//  规矩：视图不许自己算未读数、不许自己拼「昨天」，也不许持有消息数组。
//

import SwiftUI

// MARK: - 会话列表

struct DYIMChatListScreen: View {
    @Environment(\.dyIMPresentation) private var presentation
    @Environment(\.colorScheme) private var scheme
    @State private var revision: UInt64 = 0
    @State private var query = ""
    @State private var openChat: DYIMChat?
    @State private var showModelSettings = false
    @State private var showNetworkSettings = false

    /// 作为标签页被全屏包住时，需要自己收起来；作为导航推入时留空
    var onClose: (() -> Void)?
    var onOpenLegacy: (() -> Void)?

    private var feed: DYIMFeed { .shared }
    private var store: DYIMStore { .shared }

    private var chats: [DYIMChat] {
        _ = revision   // 订阅靠这个版本号推动重算
        let all = store.conversationSnapshot()
        guard !query.isEmpty else { return all }
        return all.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.preview.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        List {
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
        .background(presentation.color(.listBackground))
        .searchable(text: $query, prompt: Text(presentation.strings.search))
        .accessibilityIdentifier("im.search")
        .navigationTitle(presentation.strings.chatsTitle)
        .navigationBarTitleDisplayMode(.large)
        .refreshable { await feed.refresh() }
        .task {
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
        .toolbar {
            if let onClose {
                ToolbarItem(placement: .cancellationAction) {
                    Button(presentation.strings.back) { onClose() }
                        .accessibilityIdentifier("im.close")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button {
                        let chat = DYIMAgent.shared.createChat()
                        openChat = chat
                    } label: { Label("新建 AI 会话", systemImage: "sparkles") }
                    .accessibilityIdentifier("im.new.agent")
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

            // 「装完该干什么」：空状态不是一堵墙，是三步引导（做完一条打一个勾）
            VStack(alignment: .leading, spacing: 10) {
                step(done: DYIMLLMStore.isReady,
                     title: "配置模型（自带钥匙）",
                     detail: DYIMLLMStore.isReady ? DYIMLLMStore.load().hostLabel : "支持任何 OpenAI 兼容接口") {
                    showModelSettings = true
                }
                step(done: !DYIMNetworkStore.roomSecret.isEmpty,
                     title: "设一个房间口令",
                     detail: "两台设备口令一致就能直连，不经服务器") {
                    showModelSettings = true
                }
                step(done: !store.conversationSnapshot().isEmpty,
                     title: "开一个会话",
                     detail: "AI 助手或局域网里的人") {
                    openChat = DYIMAgent.shared.createChat()
                }
                // 没好友时不清零：把登录账号的会话接过来（有账号就有内容）
                if DYIdentityStore.load().isSignedIn {
                    step(done: false,
                         title: "导入账号会话",
                         detail: DYIdentityStore.load().nickname.isEmpty
                            ? "把登录账号的会话接进这个列表"
                            : "从 \(DYIdentityStore.load().nickname) 导入") {
                        Task { await feed.refresh() }
                    }
                }
            }
            .padding(16)
            .background(presentation.color(.listRow), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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

    var body: some View {
        HStack(spacing: 12) {
            avatar
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(chat.title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(presentation.color(.title))
                        .lineLimit(1)
                    if chat.isMuted {
                        Image(systemName: "bell.slash.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(presentation.color(.subtitle))
                    }
                    Spacer(minLength: 4)
                    Text(presentation.timeLabel(chat.lastAt))
                        .font(.system(size: 13))
                        .foregroundStyle(presentation.color(.subtitle))
                }
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(chat.preview)
                            .font(.system(size: 15))
                            .foregroundStyle(presentation.color(.subtitle))
                            .lineLimit(1)
                        // 对方是谁、从哪台设备来：平台 + 地址（有才显示）
                        if let platform = chat.peerPlatform, !platform.isEmpty {
                            Text([platform, chat.peerHost].compactMap { $0 }
                                .filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.system(size: 11))
                                .foregroundStyle(presentation.color(.subtitle).opacity(0.85))
                                .lineLimit(1)
                                .accessibilityIdentifier("im.peer.\(chat.id)")
                        }
                    }
                    Spacer(minLength: 4)
                    if chat.unreadCount > 0 {
                        Text("\(chat.unreadCount)")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(presentation.color(.unreadBadgeText))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(presentation.color(.unreadBadge), in: Capsule())
                            .accessibilityIdentifier("im.unread")
                    }
                }
            }
        }
        .padding(.horizontal, presentation.metrics.rowHorizontalPadding)
        .padding(.vertical, presentation.metrics.rowVerticalPadding)
        .contentShape(Rectangle())
    }

    private var avatar: some View {
        ZStack {
            Circle().fill(presentation.color(.accent).opacity(0.85))
            Text(String(chat.title.prefix(1)))
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(presentation.color(.unreadBadgeText))
        }
        .frame(width: presentation.metrics.avatarSize, height: presentation.metrics.avatarSize)
    }
}
