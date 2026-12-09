//
//  DYIMChatScreen.swift
//  聊天页：气泡（自己/对方）、日期分隔、投递状态、输入栏（T2）
//
//  数据只从 DYIMStore 快照读，动作只交给 DYIMFeed：
//  发送 → 本地先落「发送中」→ 回执决定 已送达/失败/未确认（未确认不自动重发）。
//

import SwiftUI

struct DYIMChatScreen: View {
    @Environment(\.dyIMPresentation) private var presentation
    @Environment(\.colorScheme) private var scheme
    let chat: DYIMChat

    @State private var revision: UInt64 = 0
    @State private var draft = ""
    @State private var loadFailed = false
    @State private var showSettings = false
    @State private var showModelConfig = false
    @FocusState private var composerFocused: Bool

    private var store: DYIMStore { .shared }
    private var feed: DYIMFeed { .shared }

    private var messages: [DYIMChatMessage] {
        _ = revision
        return store.messagesSnapshot(chat.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: presentation.metrics.messageStackSpacing) {
                        ForEach(rows) { row in
                            switch row {
                            case .day(let label):
                                daySeparator(label)
                            case .message(let message):
                                bubble(message)
                                    .id(message.id)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 10)
                }
                .background(presentation.color(.listBackground))
                .ddOnChange(of: messages.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.18)) {
                        proxy.scrollTo(messages.last?.id, anchor: .bottom)
                    }
                }
                .overlay(alignment: .bottomLeading) { typingIndicator }
                .overlay {
                    if messages.isEmpty && !feed.status.isLoading {
                        if chat.kind == .agent, !DYIMLLMStore.isReady {
                            VStack(spacing: 10) {
                                Text("这个会话背后是大模型，但还没配置接口")
                                    .font(.system(size: 14))
                                    .foregroundStyle(presentation.color(.subtitle))
                                    .multilineTextAlignment(.center)
                                Button("配置模型") { showModelConfig = true }
                                    .buttonStyle(.borderedProminent)
                                    .accessibilityIdentifier("im.chat.configure")
                            }
                            .padding(.horizontal, 32)
                            .accessibilityIdentifier("im.chat.needsmodel")
                        } else {
                            Text(loadFailed ? presentation.strings.failed : presentation.strings.emptyThread)
                                .font(.system(size: 15))
                                .foregroundStyle(presentation.color(.subtitle))
                        }
                    }
                }
            }
            // 会话内自成一体的错误条：列表页那条在这里看不见，
            // 而「没发出去」正是聊天时最需要立刻知道的事。
            // 气泡已经带失败标记时不重复说（同一个错说两遍等于没说）。
            .overlay(alignment: .top) {
                if let error = feed.status.lastError, !error.isEmpty,
                   !(messages.last?.state == .failed && messages.last?.author == .me) {
                    Text(error)
                        .font(.system(size: 12))
                        .foregroundStyle(presentation.color(.listBackground))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(presentation.color(.title).opacity(0.88), in: Capsule())
                        .padding(.top, 6)
                        .accessibilityIdentifier("im.chat.error")
                }
            }
            composer
        }
        .navigationTitle(chat.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showSettings = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                }
                .accessibilityIdentifier("im.chat.settings")
            }
        }
        .sheet(isPresented: $showSettings) {
            DYIMChatSettingsScreen(chatID: chat.id, title: chat.title)
        }
        .sheet(isPresented: $showModelConfig) {
            NavigationStack {
                DYIMConnectSettingsScreen()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { showModelConfig = false }
                                .accessibilityIdentifier("im.chat.modelconfig.done")
                        }
                    }
            }
        }
        .task {
            let ok = await feed.loadMessages(chatID: chat.id)
            loadFailed = !ok
        }
        .ddOnChange(of: store.sequenceMarker) { _, _ in revision &+= 1 }
        .accessibilityIdentifier("im.chat")
        .dyIMPresentation(scheme)
    }

    // MARK: - 行

    private enum Row: Identifiable {
        case day(String)
        case message(DYIMChatMessage)
        var id: String {
            switch self {
            case .day(let label): "day-\(label)"
            case .message(let message): "msg-\(message.id)"
            }
        }
    }

    /// 日期分隔：按自然日切段，文案由 presentation 出（不在这里拼「昨天」）
    private var rows: [Row] {
        var out: [Row] = []
        var lastDay: DateComponents?
        for message in messages {
            let day = Calendar.current.dateComponents([.year, .month, .day],
                                                      from: Date(timeIntervalSince1970: message.sentAt))
            if day != lastDay {
                out.append(.day(presentation.timeLabel(message.sentAt)))
                lastDay = day
            }
            out.append(.message(message))
        }
        return out
    }

    private func daySeparator(_ label: String) -> some View {
        Text(label)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(presentation.color(.subtitle))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(presentation.color(.listRow).opacity(0.85), in: Capsule())
            .padding(.vertical, 6)
    }

    @ViewBuilder
    private func bubble(_ message: DYIMChatMessage) -> some View {
        if message.author == .system {
            Text(message.text)
                .font(.system(size: 12))
                .foregroundStyle(presentation.color(.subtitle))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
        } else {
            HStack(alignment: .bottom, spacing: 0) {
                if message.isOutgoing { Spacer(minLength: 40) }
                VStack(alignment: message.isOutgoing ? .trailing : .leading, spacing: 3) {
                    content(message)
                    footNote(message)
                }
                .padding(.horizontal, presentation.metrics.bubblePaddingH)
                .padding(.vertical, presentation.metrics.bubblePaddingV)
                .background(
                    RoundedRectangle(cornerRadius: presentation.metrics.bubbleCornerRadius, style: .continuous)
                        .fill(presentation.color(message.isOutgoing ? .bubbleOut : .bubbleIn))
                )
                .overlay(alignment: .bottomTrailing) { retryBadge(message) }
                if !message.isOutgoing { Spacer(minLength: 40) }
            }
            .frame(maxWidth: .infinity, alignment: message.isOutgoing ? .trailing : .leading)
        }
    }

    @ViewBuilder
    private func content(_ message: DYIMChatMessage) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let attachment = message.attachment, attachment.source == .image || attachment.source == .video {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(presentation.color(.accent).opacity(0.18))
                    .frame(width: 160, height: 110)
                    .overlay {
                        Image(systemName: attachment.source == .video ? "play.circle.fill" : "photo")
                            .font(.system(size: 26))
                            .foregroundStyle(presentation.color(.accent))
                    }
            }
            if !message.text.isEmpty {
                Text(message.text)
                    .font(.system(size: 16))
                    .foregroundStyle(presentation.color(message.isOutgoing ? .bubbleTextOut : .bubbleTextIn))
                    .textSelection(.enabled)
            }
        }
    }

    /// 失败就让它可点：点一下把同一句话重发一遍，而不是让人重新打字
    @ViewBuilder
    private func retryBadge(_ message: DYIMChatMessage) -> some View {
        if message.isOutgoing, message.state == .failed {
            Button {
                Task { await feed.send(message.text, to: chat.id) }
            } label: {
                Image(systemName: "arrow.clockwise.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(presentation.color(.accent))
                    .padding(4)
            }
            .buttonStyle(.plain)
            .offset(x: 6, y: 6)
            .accessibilityIdentifier("im.retry")
        }
    }

    /// 气泡右下角：时间 + 状态（Telegram 把状态塞在气泡里，而不是另起一行）
    private func footNote(_ message: DYIMChatMessage) -> some View {
        HStack(spacing: 4) {
            Text(presentation.timeLabel(message.sentAt))
                .font(.system(size: 11))
            switch message.state {
            case .draft: EmptyView()
            case .sending: Image(systemName: "clock")
            case .sent: Image(systemName: "checkmark")
            case .delivered: Image(systemName: "checkmark.circle")
            case .failed: Image(systemName: "exclamationmark.circle")
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(presentation.color(.subtitle))
        .accessibilityIdentifier("im.state.\(message.state.rawValue)")
    }

    /// 正在生成本身也是一种「界面状态」：让对方知道它在想，而不是界面卡住
    @ViewBuilder
    private var typingIndicator: some View {
        if generating {
            HStack(spacing: 5) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle()
                        .fill(presentation.color(.subtitle).opacity(0.55))
                        .frame(width: 6, height: 6)
                }
                Text(presentation.strings.typing)
                    .font(.system(size: 12))
                    .foregroundStyle(presentation.color(.subtitle))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(presentation.color(.listRow), in: Capsule())
            .padding(.leading, 14)
            .padding(.bottom, 8)
            .accessibilityIdentifier("im.typing")
        }
    }

    private var generating: Bool {
        _ = revision
        guard let last = messages.last else { return false }
        return last.author == .peer && last.state == .sending && last.text.isEmpty
    }

    // MARK: - 输入栏

    private var composer: some View {
        HStack(spacing: 10) {
            TextField(presentation.strings.inputPlaceholder, text: $draft, axis: .vertical)
                .lineLimit(1...4)
                .textFieldStyle(.plain)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(presentation.color(.listRow), in: Capsule())
                .focused($composerFocused)
                .accessibilityIdentifier("im.composer")
            if generating {
                // 生成中：同一个位置换成停止键。想打断就打断 —— 别让人干等
                Button {
                    DYIMAgent.shared.stop(in: chat.id)
                } label: {
                    Image(systemName: "stop.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(presentation.color(.accent))
                }
                .accessibilityIdentifier("im.stop")
            } else {
                Button {
                    let text = draft
                    draft = ""
                    Task { await feed.send(text, to: chat.id) }
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 30))
                        .foregroundStyle(draft.isEmpty ? presentation.color(.subtitle) : presentation.color(.accent))
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("im.send")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
