import SwiftUI
import Combine
import AVFoundation
import Photos


struct DYFollowFeed: View {
    @ObservedObject var bridge: DouyinBridge
    let insets: EdgeInsets
    let active: Bool
    let onAuthor: (DYAweme) -> Void
    let onLogin: () -> Void
    let onToast: (String) -> Void
    let onComments: (DYAweme) -> Void
    var onShowRecommendations: (() -> Void)? = nil
    /// 经典模式把列表模型留在不会随频道切换销毁的屏幕上，避免每次进入都重新请求。
    var retainedList: DYPagedModelHolder? = nil
    /// 经典模式把当前作品 ID 留在屏幕上。视图被拆掉后再进来，按这个 ID 恢复，而不是第一条。
    var preservedSelection: Binding<String?>? = nil
    var onChannelDrag: ((CGFloat, CGFloat) -> Void)? = nil
    var onChannelDragEnd: ((CGFloat, CGFloat, CGFloat, Bool) -> Void)? = nil
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @StateObject private var ownedList = DYPagedModelHolder()
    private var list: DYPagedModelHolder { retainedList ?? ownedList }
    @State private var ownedID: String?
    private var currentID: Binding<String?> { preservedSelection ?? $ownedID }
    /// 同上：滚动位置与「当前条」分开，停住才切当前条
    @State private var scrollPos: String?
    @State private var preloader = DYPreloader()
    @State private var resume: [String: Double] = [:]
    @State private var likedState: [String: Bool] = [:]
    @State private var collected: Set<String> = []

    private func isLiked(_ item: DYAweme) -> Bool {
        if let local = likedState[item.id] { return local }
        if let synced = DYLikeSyncCenter.shared.overrides[item.id] { return synced }
        return item.userDigged == 1
    }

    var body: some View {
        let m = list.model(bridge)
        ZStack {
            if m.items.isEmpty {
                VStack(spacing: 12) {
                    if let e = m.error {
                        Text(e).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        HStack {
                            Button("重试") {
                                m.reset(); currentID.wrappedValue = nil
                                Task {
                                    await m.loadMore()
                                    currentID.wrappedValue = DYFollowFeedSelection.restored(preserved: nil, ids: m.items.map(\.id))
                                }
                            }
                                .buttonStyle(.borderedProminent)
                            Button("登录") { onLogin() }.buttonStyle(.bordered)
                        }
                    } else if m.loading || m.hasMore {
                        ProgressView().tint(.primary)
                        Text("加载关注…").font(.footnote).foregroundStyle(.secondary)
                    } else {
                        Text("关注的人还没有新作品").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    DYPagerStack(items: m.items, currentID: currentID.wrappedValue, page: { item in
                            DYVideoPage(item: item, isCurrent: active && item.id == currentID.wrappedValue, insets: insets,
                                        resume: resume[item.id], liked: isLiked(item),
                                        collected: collected.contains(item.id) || item.isCollect == 1,
                                        onLike: { like(item.id, force: nil) }, onCollect: { collect(item.id) },
                                        onDoubleTap: { like(item.id, force: true) }, onComments: { onComments(item) },
                                        onAuthor: { onAuthor(item) }, onSavePosition: { resume[item.id] = $0 },
                                        preloader: preloader, bridge: bridge, onToast: onToast,
                                        onNavigateLeft: onChannelDrag == nil ? onShowRecommendations : nil,
                                        onChannelDrag: onChannelDrag, onChannelDragEnd: onChannelDragEnd)
                    })
                    .ddScrollTargetLayout()
                    .background(DYPagingSpeedBridge(ids: m.items.map(\.id), currentID: currentID))
                }
                .ddScrollTargetBehaviorPaging()
                .ddScrollPosition(id: $scrollPos, anchor: .center)
                .onAppear { scrollPos = currentID.wrappedValue }
                .ddOnChange(of: currentID.wrappedValue) { _, new in if scrollPos != new { scrollPos = new } }
                .scrollIndicators(.hidden)
                .ignoresSafeArea()
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("douyin.follow.feed")
        .simultaneousGesture(DragGesture(minimumDistance: 12).onChanged { value in
            guard m.items.isEmpty, let onChannelDrag,
                  abs(value.translation.width) > abs(value.translation.height) * 1.2 else { return }
            onChannelDrag(value.translation.width, 0)
        }.onEnded { value in
            if let onChannelDragEnd, m.items.isEmpty {
                let horizontal = abs(value.translation.width) > abs(value.translation.height) * 1.2
                if horizontal {
                    onChannelDragEnd(value.translation.width, value.predictedEndTranslation.width, 0, false)
                } else {
                    onChannelDragEnd(0, 0, 0, true)
                }
                return
            }
            guard m.items.isEmpty, value.translation.width < -60,
                  abs(value.translation.width) > abs(value.translation.height) * 1.2 else { return }
            onShowRecommendations?()
        })
        .task {
            #if DEBUG
            // Exercise the real following player without requiring an account.
            if ProcessInfo.processInfo.environment["DOUDUO_COMMENT_ENTRY"] == "follow",
               let id = ProcessInfo.processInfo.environment["DOUDUO_VIDEO_ID"],
               let item = try? await bridge.awemeDetail(id) {
                m.items = [item]; m.hasMore = false; currentID.wrappedValue = item.id
                return
            }
            #endif
            if m.items.isEmpty { await m.loadMore() }
            let restored = DYFollowFeedSelection.restored(preserved: currentID.wrappedValue, ids: m.items.map(\.id))
            if currentID.wrappedValue != restored { currentID.wrappedValue = restored }
        }
        .ddOnChange(of: currentID.wrappedValue) { old, new in
            if new == nil, let old, m.items.contains(where: { $0.id == old }) { currentID.wrappedValue = old; return }
            guard let i = m.items.firstIndex(where: { $0.id == new }) else { return }
            preloader.update(m.items, current: i)
            if i >= m.items.count - 4 { Task { await m.loadMore() } }
        }
        // 关注页只放关注作品。关注主播开播统一走直播页的「我的关注」。
        .ddOnChange(of: active) { _, a in if !a { preloader.clear() } }
        .onReceive(DYLikeSyncCenter.shared.$lastChange) { change in
            if let change {
                likedState[change.id] = change.liked
                if let i = m.items.firstIndex(where: { $0.id == change.id }) {
                    m.items[i].userDigged = change.liked ? 1 : 0
                }
            } else {
                likedState.removeAll()
            }
        }
        .onDisappear { preloader.clear() }
    }

    private func like(_ id: String, force: Bool?) {
        let m = list.model(bridge)
        let index = m.items.firstIndex(where: { $0.id == id })
        let item = index.map { m.items[$0] }
        let has = item.map(isLiked) ?? (likedState[id] ?? DYLikeSyncCenter.shared.overrides[id] ?? false)
        let want = force ?? !has
        guard want != has else { return }
        let previousLocal = likedState[id]
        let previousDigged = item?.userDigged
        likedState[id] = want
        if let index { m.items[index].userDigged = want ? 1 : 0 }
        func revert() {
            likedState[id] = previousLocal
            if let i = m.items.firstIndex(where: { $0.id == id }) { m.items[i].userDigged = previousDigged }
        }
        Task {
            do {
                switch try await bridge.digg(id, like: want, itemType: item?.diggItemType ?? 0) {
                case .ok:
                    let latest = m.items.first(where: { $0.id == id }) ?? item
                    DYLikeSyncCenter.shared.record(id: id, item: latest, liked: want)
                case .notLoggedIn:
                    revert()
                    onToast("抖音未登录：菜单 → 网页版 / 登录")
                case .failed(let why):
                    revert()
                    onToast("点赞失败：\(why)")
                }
            } catch {
                revert()
                onToast("点赞失败：\(error.localizedDescription)")
            }
        }
    }

    private func collect(_ id: String) {
        let want = !collected.contains(id)
        if want { collected.insert(id) } else { collected.remove(id) }
        Task {
            let r = try? await bridge.favorite(id, add: want)
            if case .ok = r {
                if want { DYCollectPrompt.shared.show(id, owner: .feed) } else { onToast("已取消收藏") }
                return
            }
            if want { collected.remove(id) } else { collected.insert(id) }
            onToast("收藏失败")
        }
    }
}
