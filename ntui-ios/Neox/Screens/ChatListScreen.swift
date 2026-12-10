// ChatListScreen —— 会话列表。
//
// 结构逐条对齐 Telegram 的 ChatListController：
// 1. 顶部大标题（"会话"）+ 右上角新建键；
// 2. 搜索条：raised 底、无描边、内置放大镜（不是系统 searchable 的表格样式）；
// 3. 置顶区 / 全部区两个分节，行内未读加粗 + 角标，正在输入时副标题位换成三点；
// 4. 空状态用一句说明 + 一个动作（不是插画）。

import SwiftUI
import NtUI

struct ChatListScreen: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.ntTheme) private var theme
    @NtState private var query = ""

    /// iPad 分栏时传入：选中会话交给外部（不压导航栈）。
    /// 传 nil = iPhone 行为（NavigationLink 入栈）。
    var selection: Binding<String?>? = nil

    private var filtered: [ChatSummary] {
        let base = model.chats
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return base }
        return base.filter {
            $0.title.localizedCaseInsensitiveContains(query)
                || $0.subtitle.localizedCaseInsensitiveContains(query)
        }
    }

    private var pinned: [ChatSummary] { filtered.filter(\.pinned) }
    private var others: [ChatSummary] { filtered.filter { !$0.pinned } }

    var body: some View {
        VStack(spacing: 0) {
            header
            searchBar

            if filtered.isEmpty {
                NtEmptyState(
                    systemImage: "bubble.left",
                    title: "没有匹配的会话",
                    message: "换个关键词试试，或清空搜索。",
                    actionTitle: "清空搜索",
                    action: { query = "" },
                    actionIdentifier: "empty-search-action"
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if !pinned.isEmpty {
                            NtSectionHeader("置顶", identifier: "section-pinned")
                            section(pinned)
                        }
                        if !others.isEmpty {
                            NtSectionHeader("全部会话", identifier: "section-all")
                            section(others)
                        }
                    }
                    .padding(.bottom, theme.geometry.space8)
                }
            }
        }
        .background(theme.colors.surface.color)
        .ntHiddenSystemNavBar()
    }

    // MARK: - 顶部

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("会话")
                .ntText(NtToken.Typography.display, weight: .bold, color: theme.colors.ink)
            Spacer()
            NtIconButton("square.and.pencil", label: "新建会话", tint: theme.colors.clayAccent) {}
        }
        .padding(.horizontal, theme.geometry.space4)
        .padding(.top, theme.geometry.space2)
        .padding(.bottom, theme.geometry.space2)
    }

    private var searchBar: some View {
        HStack(spacing: theme.geometry.space2) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(theme.colors.inkMuted.color)
            TextField("搜索", text: $query)
                .textFieldStyle(.plain)
                .accessibilityIdentifier("search-field")
                .ntText(NtToken.Typography.bodyLg, color: theme.colors.ink)
            if !query.isEmpty {
                NtIconButton("xmark.circle.fill", label: "清空搜索", tint: theme.colors.inkMuted, size: 14) {
                    query = ""
                }
            }
        }
        .padding(.horizontal, theme.geometry.space2 + 2)
        .frame(height: 38)
        .background(
            RoundedRectangle(cornerRadius: theme.geometry.radiusButtonLg, style: .continuous)
                .fill(theme.colors.surfaceRaised.color)
        )
        .padding(.horizontal, theme.geometry.space4)
        .padding(.bottom, theme.geometry.space1)
    }

    // MARK: - 分节

    private func section(_ chats: [ChatSummary]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(chats.enumerated()), id: \.element.id) { index, chat in
                rowLink(chat)

                if index < chats.count - 1 {
                    Rectangle()
                        .fill(theme.colors.hairline.color)
                        .frame(height: theme.geometry.hairline)
                        // 分隔线从文字左边缘起（Telegram 的内缩规则）
                        .padding(.leading, 44 + theme.geometry.space4 + theme.geometry.space2)
                }
            }
        }
    }

    /// 两种入口：分栏（Button + selection）/ 入栈（NavigationLink）。
    /// 分栏下不能再用 NavigationLink —— 那会把详情压进 sidebar 的栈里，
    /// 右侧栏永远空着。
    @ViewBuilder
    private func rowLink(_ chat: ChatSummary) -> some View {
        if let selection {
            Button {
                model.markRead(chat.id)
                selection.wrappedValue = chat.id
            } label: {
                row(chat)
            }
            .buttonStyle(NtPressableStyle(theme: theme, fill: .row))
        } else {
            NavigationLink(value: chat.id) {
                row(chat)
            }
            .buttonStyle(NtPressableStyle(theme: theme, fill: .row))
            .simultaneousGesture(TapGesture().onEnded { model.markRead(chat.id) })
        }
    }

    private func row(_ chat: ChatSummary) -> some View {
        HStack(spacing: theme.geometry.space2 + 2) {
            NtAvatar(
                initials: chat.initials,
                seed: chat.avatarSeed,
                size: 52,
                presence: model.typingChats.contains(chat.id) ? .online : .none
            )

            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: theme.geometry.space1) {
                    Text(chat.title)
                        .ntText(NtToken.Typography.bodyLg, weight: chat.unread > 0 ? .semibold : .medium, color: theme.colors.ink)
                        .lineLimit(1)
                    if chat.pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.colors.inkMuted.color)
                    }
                    Spacer(minLength: 4)
                    Text(chat.time)
                        .ntText(NtToken.Typography.caption, color: chat.unread > 0 ? theme.accentText(on: theme.colors.surface) : theme.colors.inkMuted)
                        .monospacedDigit()
                }

                HStack(alignment: .firstTextBaseline, spacing: theme.geometry.space2) {
                    if model.typingChats.contains(chat.id) {
                        NtTypingIndicator(tint: theme.accentText(on: theme.colors.surface))
                    } else {
                        Text(chat.displaySubtitle)
                            .ntText(NtToken.Typography.bodySm, color: theme.colors.inkMuted)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    if chat.unread > 0 {
                        NtBadge(count: chat.unread)
                    }
                }
            }
        }
        .padding(.horizontal, theme.geometry.space4)
        .padding(.vertical, theme.geometry.space2)
        // 分栏里选中行要留痕（Telegram 用同色 raised 底）
        .background(
            selection?.wrappedValue == chat.id
                ? theme.colors.surfaceRaised.color
                : Color.clear
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(chat.title)，\(chat.displaySubtitle)")
        .accessibilityValue(chat.unread > 0 ? "\(chat.unread) 条未读" : "")
        .accessibilityIdentifier("chat-row-\(chat.id)")
    }
}
