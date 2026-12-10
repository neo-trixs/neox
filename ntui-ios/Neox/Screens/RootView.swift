// RootView —— App 骨架（Tab + 导航栈）。
//
// 布局思路来自 Telegram 的 root controller：两个一级目的地（会话 / 设置），
// 会话列表与设置各自独立导航栈；进入会话时**隐藏系统的导航条**，用
// NtChatHeader 自己画（因为我们要两行标题 + 动态副标题，系统条放不下）。
//
// 这里刻意不用 `.navigationTitle`：那会把设计权交回系统，字号/间距不再由
// token 驱动 —— 与「组件只消费 NtTheme」的纪律冲突。
//
// 启动参数（LaunchOptions）可把初始屏幕定到 chat/settings，供 CI 截图。

import SwiftUI
import NtUI

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.ntTheme) private var theme
    @NtState private var selectedChatId: String?
    /// 竖屏 iPad 下 NavigationSplitView 默认会把侧栏收起来（只留一个展开键），
    /// 那就不是"分栏"了。显式要求双栏常显 + balanced（侧栏窄、详情宽）。
    @NtState private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        Group {
            switch LaunchOptions.screen {
            case "chat":
                NavigationStack {
                    ChatScreen(chatId: LaunchOptions.chatId)
                }
            case "settings":
                NavigationStack { SettingsScreen() }
            default:
                if NtDevice.family == .pad { split } else { tabs }
            }
        }
        .background(theme.colors.surface.color)
        // RTL 可测：见 LaunchOptions.layoutDirection 的说明
        .environment(\.layoutDirection, LaunchOptions.layoutDirection ?? .leftToRight)
    }

    /// iPad：左列表 + 右会话（Telegram 的 ChatListController 分栏形态）。
    /// 与 iPhone 的差别只在「详情放哪」——行、头部、气泡全是同一套组件，
    /// 所以分栏不会产生第二套 UI 代码。
    private var split: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            ChatListScreen(selection: $selectedChatId)
                .navigationSplitViewColumnWidth(min: 300, ideal: 340, max: 440)
        } detail: {
            if let selectedChatId {
                // .id 保证换会话时输入框/回复态重建，不串到下一个会话
                ChatScreen(chatId: selectedChatId, showsBack: false)
                    .id(selectedChatId)
            } else {
                NtEmptyState(
                    systemImage: "bubble.left.and.bubble.right",
                    title: "选一个会话",
                    message: "左侧列表点一行，这里会显示消息。"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.colors.surface.color)
                .accessibilityIdentifier("split-placeholder")
            }
        }
        .navigationSplitViewStyle(.balanced)
        .ntHiddenSystemNavBar()
    }

    private var tabs: some View {
        TabView {
            NavigationStack {
                ChatListScreen()
                    .navigationDestination(for: String.self) { chatId in
                        ChatScreen(chatId: chatId)
                    }
            }
            .tabItem { Label("会话", systemImage: "bubble.left.and.bubble.right.fill") }

            NavigationStack {
                SettingsScreen()
            }
            .tabItem { Label("设置", systemImage: "slider.horizontal.3") }
        }
    }
}
