import SwiftUI
import WebKit
import CryptoKit


struct DYStrangerListScreen: View {
    var isActive = true
    var embedded = false
    /// 同互动页：嵌在信息页右侧时标题让开状态栏
    var topInset: CGFloat = 0
    var onOpen: ((DYConversationRow) -> Void)? = nil
    var onOpeningChanged: (Bool) -> Void = { _ in }
    @ObservedObject private var cache = DYMessageCache.shared
    @Environment(\.dismiss) private var dismiss
    @State private var status = "正在读取陌生人消息…"
    @State private var opening: String?

    /// Merge both sources, then keep the same pin/time ordering as the main list.
    private var allRows: [DYConversationRow] {
        let ids = Set(cache.unfollowedRows.map(\.id))
        return (cache.unfollowedRows + cache.strangerRows.filter { !ids.contains($0.id) }).sorted(by: DYConversationRow.byTimeDesc)
    }

    @ViewBuilder var body: some View {
        if embedded {
            content.safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    Text(DYMsgRoute.stranger.title).font(.headline).padding(.vertical, 14)
                    Divider()
                }
                .frame(maxWidth: .infinity)
                .padding(.top, topInset)
                .background(Color.ddBackground)
            }
        } else {
            content.navigationTitle(DYMsgRoute.stranger.title).navigationBarTitleDisplayMode(.inline)
        }
    }

    private var content: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if allRows.isEmpty {
                    Text(status).font(.footnote).foregroundStyle(Color.primary.opacity(0.6)).padding(28)
                }
                ForEach(allRows) { row in
                    Button { Task { await open(row) } } label: { line(row) }
                        .buttonStyle(.plain)
                        // 同上：不禁用整列（会整列变暗闪一下），防连点靠 open() 里的 guard
                        .accessibilityIdentifier("douyin.stranger.row")
                }
            }
        }
        .background(Color.ddBackground.ignoresSafeArea())
        .foregroundStyle(Color.primary)
        .overlay { if opening != nil { ProgressView().tint(.primary) } }
        .task(id: isActive) { if isActive { await refresh() } else { await DYChatOpener.cancelStrangerScan() } }
    }

    private func refresh() async {
        guard let web = cache.chatModel.web else { status = "私信页面还没加载好"; return }
        guard let rows = await DYChatOpener.strangerRows(web) else {
            DYLiveModel.log("DDSTRANGER rows=nil (box not ready)")
            status = "私信页面还没加载好，请稍后重试"; return
        }
        cache.strangerRows = rows
        cache.strangerUnread = rows.reduce(0) { $0 + (Int($1.badge) ?? ($1.badge.isEmpty ? 0 : 1)) }
        Task { await cache.resolveFollow(rows.compactMap(\.sec)) }
        if rows.isEmpty { status = "暂无陌生人消息" }
        DYLiveModel.log("DDSTRANGER rows=\(rows.count) unread=\(cache.strangerUnread ?? 0)")
    }

    private func line(_ row: DYConversationRow) -> some View {
        DYConversationCell(row: row, relation: cache.relationLabel(row), followsMe: cache.followsMe(row))
    }

    /// 共用同一个网页聊天；嵌入模式由父级保存陌生人列表作为返回目的地。
    private func open(_ row: DYConversationRow) async {
        guard isActive, opening == nil else { return }
        guard let web = cache.chatModel.web else { return }
        opening = row.id
        onOpeningChanged(true)
        defer { opening = nil; onOpeningChanged(false) }
        switch await DYChatOpener.open(row, web: web) {
        case .opened:
            cache.selectedChat = row
            if let onOpen { onOpen(row) } else { dismiss() }
        case .notReady: status = "私信页面还没加载好，请稍后重试"
        case .notFound:
            status = "这条会话位置变了，已刷新列表，请再点一次"
            await refresh()
        }
    }
}
