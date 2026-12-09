import SwiftUI
import Combine
import AVFoundation
import Photos


/// Lives with the presentation request so a window transfer can remount the
/// player without restoring the original grid selection or losing progress.
 @MainActor
final class DYListPlayback: ObservableObject {
    @Published var items: [DYAweme]
    @Published var currentID: String?
    @Published var resume: [String: Double] = [:]
    @Published var liked: Set<String>
    @Published var collected: Set<String>
    @Published var loadingMore = false
    @Published var loadingOlder = false
    private var offlineCheckpoint: DYOfflineVideoStore.PlaybackCheckpoint?

    init(items: [DYAweme], start: Int) {
        self.items = items
        currentID = items.indices.contains(start) ? items[start].id : items.first?.id
        var initialLiked = Set(items.filter { $0.userDigged == 1 }.map(\.id))
        for (id, value) in DYLikeSyncCenter.shared.overrides {
            if value { initialLiked.insert(id) } else { initialLiked.remove(id) }
        }
        liked = initialLiked
        collected = Set(items.filter { $0.isCollect == 1 }.map(\.id))
    }

    func mergeIncoming(_ incoming: [DYAweme], prepend: Bool) {
        let seen = Set(items.map(\.id))
        let fresh = incoming.filter { !seen.contains($0.id) }
        guard !fresh.isEmpty else { return }
        for item in fresh {
            if DYLikeSyncCenter.shared.overrides[item.id] ?? (item.userDigged == 1) {
                liked.insert(item.id)
            }
            if item.isCollect == 1 { collected.insert(item.id) }
        }
        if prepend {
            items.insert(contentsOf: fresh, at: 0)
        } else {
            items.append(contentsOf: fresh)
        }
    }

    func applyExternalLikeChange(_ change: DYLikeChange?) {
        guard let change else { return }
        if change.liked { liked.insert(change.id) } else { liked.remove(change.id) }
        if let index = items.firstIndex(where: { $0.id == change.id }) {
            items[index].userDigged = change.liked ? 1 : 0
        }
    }

    func restoreOfflineCheckpoint(_ checkpoint: DYOfflineVideoStore.PlaybackCheckpoint) {
        offlineCheckpoint = checkpoint
        resume[checkpoint.id] = checkpoint.seconds
    }

    func updateOfflineItems(_ saved: [DYAweme]) {
        let oldIDs = Set(items.map(\.id))
        let oldIndex = items.firstIndex { $0.id == currentID } ?? 0
        let newItems = saved.filter { !oldIDs.contains($0.id) }
        liked.formUnion(newItems.filter { $0.userDigged == 1 }.map(\.id))
        collected.formUnion(newItems.filter { $0.isCollect == 1 }.map(\.id))
        items = saved
        if !saved.contains(where: { $0.id == currentID }) {
            currentID = saved.isEmpty ? nil : saved[min(oldIndex, saved.count - 1)].id
        }
    }

    func saveOfflineCheckpoint(_ id: String, seconds: Double, periodic: Bool = false) {
        guard id == currentID, seconds.isFinite, seconds >= 0 else { return }
        let checkpoint = DYOfflineVideoStore.PlaybackCheckpoint(id: id, seconds: seconds)
        if let previous = offlineCheckpoint, previous.id == id,
           abs(previous.seconds - seconds) < (periodic ? 5 : 0.10) { return }
        if DYOfflineVideoStore.saveCheckpoint(checkpoint) { offlineCheckpoint = checkpoint }
    }
}

struct DYListPlayer: View {
    @StateObject private var searchBox = DYBox<DYSearchSession>()
    @State private var searchIsSplit = false
    let bridge: DouyinBridge
    let title: String
    @StateObject private var playback: DYListPlayback
    /// 滚动位置单独一个状态：直接绑 currentID 的话，SwiftUI 在下一条滑过中线时就把它设成当前条并开播，
    /// 画面还在往上走就已经出声了。当前条只在收尾动画停住时（DYPagingSpeedBridge.didSettle）才切。
    @State private var scrollPos: String?
    let loadMore: (() async -> [DYAweme])?
    let loadOlder: (() async -> [DYAweme])?
    let onAuthor: (DYAweme) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var preloader = DYPreloader()
    @State private var showComments = false
    @State private var toast: String?
    @State private var showSettings = false
    @State private var web: DYWebTarget?
    /// 从消息点评论进来：自动开评论区并定位那条评论
    let commentFocus: DYCommentFocus?
    /// 信息里点开的分享视频：关掉时彻底收掉声音（播放器、音频引擎、音频会话）
    let hardStopOnDismiss: Bool
    /// 打开时外面已经盖了几层遮罩（信息页 / 我的）：这个播放器就在那一层之上，可以照常播
    @State private var coverLevel = DDPlayback.shared.coverDepth
    /// 点头像时作者页由播放器自己弹在上面。播放器是全屏页：交给底下的页面弹，会被播放器盖住，
    /// 要返回关掉播放器后才看到
    let presentsAuthor: Bool
    @State private var authorSheet: DYAweme.Author?
    let offlineLibrary: Bool
    @State private var networkIsOffline = false
    @State private var failedOfflineVideos: Set<String> = []
    @State private var userScrolling = false
    @State private var scrollEndTask: Task<Void, Never>?

    init(bridge: DouyinBridge, title: String, items: [DYAweme], start: Int,
         loadMore: (() async -> [DYAweme])? = nil, onAuthor: @escaping (DYAweme) -> Void,
         commentFocus: DYCommentFocus? = nil, hardStopOnDismiss: Bool = false, presentsAuthor: Bool = false) {
        self.init(bridge: bridge, title: title, playback: DYListPlayback(items: items, start: start),
                  loadMore: loadMore, onAuthor: onAuthor, commentFocus: commentFocus,
                  hardStopOnDismiss: hardStopOnDismiss, presentsAuthor: presentsAuthor)
    }

    init(bridge: DouyinBridge, title: String, playback: DYListPlayback,
         loadMore: (() async -> [DYAweme])? = nil, loadOlder: (() async -> [DYAweme])? = nil,
         onAuthor: @escaping (DYAweme) -> Void,
         commentFocus: DYCommentFocus? = nil, hardStopOnDismiss: Bool = false, presentsAuthor: Bool = false,
         offlineLibrary: Bool = false) {
        self.bridge = bridge; self.title = title
        self.presentsAuthor = presentsAuthor
        self.commentFocus = commentFocus
        self.offlineLibrary = offlineLibrary
        _networkIsOffline = State(initialValue: offlineLibrary && DYOfflineDownloads.shared.isOffline)
        self.hardStopOnDismiss = hardStopOnDismiss
        _showComments = State(initialValue: commentFocus != nil)
        _playback = StateObject(wrappedValue: playback)
        self.loadMore = loadMore
        self.loadOlder = loadOlder
        self.onAuthor = onAuthor
    }

    private var current: DYAweme? { playback.items.first { $0.id == playback.currentID } }
    private var allowsOnlineActions: Bool { !offlineLibrary || !networkIsOffline }

    var body: some View {
        DYCommentPlayerLayout(bridge: bridge, aweme: current, showComments: $showComments, focus: commentFocus,
                              onBack: { dismiss() }, backIdentifier: offlineLibrary ? "offline.library.close" : "douyin.list.back",
                              allowsComments: allowsOnlineActions, allowsResidentComments: !offlineLibrary) { insets in
            ZStack(alignment: .topLeading) {
                Color.ddBackground.ignoresSafeArea()
                pager(insets)
                if let t = toast {
                    Text(t).font(.footnote.weight(.medium)).foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(.black.opacity(0.62)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                }
            }
        }
        // 左缘右滑返回上一层（博主主页 / 我的 / 搜索结果 / 消息里点开的视频）
        .dyEdgeBack(enabled: searchBox.value == nil) { dismiss() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(offlineLibrary ? "offline.library.content" : "douyin.list.player")
        .accessibilityValue(playback.currentID ?? "")
        .accessibilityAction(.escape) { dismiss() }
        #if DEBUG
        .overlay(alignment: .topLeading) {
            Text(playback.currentID ?? "-")
                .font(.caption2).opacity(0.01)
                .accessibilityIdentifier(offlineLibrary ? "offline.library.currentID" : "douyin.list.currentID")
                .allowsHitTesting(false)
        }
        #endif
        .modifier(DYSearchPresentation(bridge: bridge, session: $searchBox.value, isSplit: $searchIsSplit,
                                      onOpen: { showComments = false }))
        .ddOnChange(of: showComments) { _, shown in if shown { searchBox.value = nil } }
        // Full-screen works own their chrome; do not inherit the author split
        // pane's hidden rail or the home page's pinned header.
        .environment(\.duoSystemBars, true)
        .environment(\.duoCleanScreen, false)
        .environment(\.duoInlineVideoNavigation, false)
        .environment(\.ddCoverLevel, offlineLibrary ? 0 : coverLevel)
        .onReceive(DYOfflineDownloads.shared.$isOffline.removeDuplicates()) { offline in
            guard offlineLibrary else { return }
            networkIsOffline = offline
            if offline { showComments = false }
        }
        .ddOnChange(of: playback.currentID) { old, new in
            if new == nil, let old, playback.items.contains(where: { $0.id == old }) {
                playback.currentID = old
                return
            }
            guard let i = playback.items.firstIndex(where: { $0.id == new }) else { return }
            if offlineLibrary {
                let id = playback.items[i].id
                scrollPos = id
                playback.saveOfflineCheckpoint(id, seconds: playback.resume[id] ?? 0)
                return
            }
            preloader.update(playback.items, current: i)
            // 不再预解首帧：界面已不用首帧图顶替，省 CPU 和解码
            loadOlderIfNeeded(around: i)
            if i >= playback.items.count - 4, let loadMore, !playback.loadingMore {
                playback.loadingMore = true
                Task {
                    let more = await loadMore()
                    playback.mergeIncoming(more, prepend: false)
                    playback.loadingMore = false
                }
            }
        }
        .onAppear {
            if !offlineLibrary, let i = playback.items.firstIndex(where: { $0.id == playback.currentID }) {
                preloader.update(playback.items, current: i)
                loadOlderIfNeeded(around: i)
            }
        }
        .onReceive(DYLikeSyncCenter.shared.$lastChange) { change in
            playback.applyExternalLikeChange(change)
        }
        .onDisappear {
            scrollEndTask?.cancel()
            preloader.clear()
            if hardStopOnDismiss {
                // 关掉分享视频：播放器拆掉的同时，把音频引擎和会话一并停掉，
                // 否则无缝音频引擎还在出声（以前返回后声音继续响）
                DDAudioEngineHub.shared.pauseAll()
                DYLiveModel.log("DDSHAREPLAY close hard-stop")
            }
        }
        .environment(\.dyOpenSettings, { if !offlineLibrary { showSettings = true } })
        .sheet(isPresented: $showSettings, onDismiss: { DDPlayback.shared.releaseCover() }) {
            DYSettingsScreen()
                .onAppear { DDPlayback.shared.pauseAll(reason: .cover) }   // 设置页也停掉视频
        }
        .fullScreenCover(item: $web) { t in DouyinWebScreen(start: t.url) }
        .modifier(DYCollectPromptHost(owner: .list))
        .sheet(item: $authorSheet, onDismiss: { if !offlineLibrary { DDPlayback.shared.releaseCover() } }) { a in
            NavigationStack {
                DYAuthorScreen(bridge: bridge, author: a, onWeb: { url in
                    authorSheet = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { web = DYWebTarget(url: url) }
                })
            }
            .onAppear { if !offlineLibrary { DDPlayback.shared.pauseAll(reason: .cover) } }
        }
    }

    @ViewBuilder private func pager(_ insets: EdgeInsets) -> some View {
        @ObservedObject var playback = playback
        // 一套分页器：推荐 / 关注 / 作者主页 / 收藏 / 离线库全部走 DYFeedPager。
        //
        // 以前这里另有一套（ScrollView + DYPagerStack + ddScrollPosition）：滚动收尾时机、
        // 「谁算当前条」、起播时机都是各算各的。症状是从作者主页点开作品只有封面在，
        // 播放器不起播 —— 因为那套里 currentID 要等收尾动画才切，而在全屏 cover 里
        // 收尾事件根本不来。统一到 DYFeedPager 之后，"当前条"由分页器自己判，
        // 和推荐界面完全同一条路径（判据 scripts/test_playback_consistency.py）。
        DYFeedPager(items: playback.items, currentID: $playback.currentID, scrollID: $scrollPos,
                    userScrolling: $userScrolling, scrollEndTask: $scrollEndTask) { item, isCurrentItem in
            page(item, insets: insets, isCurrentItem: isCurrentItem)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(offlineLibrary ? "offline.library.player" : "list.player")
    }

    @ViewBuilder private func page(_ item: DYAweme, insets: EdgeInsets, isCurrentItem: Bool) -> some View {
        let video = DYVideoPage(
            item: item, isCurrent: isCurrentItem && authorSheet == nil && web == nil,
            insets: insets, resume: playback.resume[item.id],
            liked: playback.liked.contains(item.id), collected: playback.collected.contains(item.id),
            onLike: { toggleLike(item.id, force: nil) }, onCollect: { toggleCollect(item.id) },
            onDoubleTap: { toggleLike(item.id, force: true) },
            onComments: { if requireConnection() { showComments.toggle() } },
            onSearch: { if requireConnection() {
                DYSearchSession.transition { showComments = false; searchBox.value = DYSearchSession() }
            } },
            onAuthor: { if requireConnection() {
                if presentsAuthor { authorSheet = item.author } else { onAuthor(item) }
            } },
            onSavePosition: {
                guard $0.isFinite, $0 >= 0 else { return }
                playback.resume[item.id] = $0
                if offlineLibrary { playback.saveOfflineCheckpoint(item.id, seconds: $0) }
            },
            preloader: preloader, bridge: allowsOnlineActions ? bridge : nil, onToast: { show($0) },
            // 不感兴趣：作者主页/收藏里也要有（参数顺序按 DYVideoPage 的声明来：onToast 之后）
            onDislike: offlineLibrary ? nil : { dislikeFromList(item.id) },
            moreExtras: offlineLibrary ? AnyView(EmptyView()) : AnyView(Section { DYSettingsButton() }),
            onEnded: { playNext(after: item.id) }
        )
        if offlineLibrary {
            video.environment(\.dyOfflineVideoPlayback,
                DYOfflinePlaybackContext(id: item.id, localOnly: true,
                    position: playback.items.firstIndex { $0.id == item.id }.map { $0 + 1 },
                    total: playback.items.count, onFailure: { skipFailedOfflineVideo(item.id) }, inLibrary: true,
                    onPositionUpdate: { playback.saveOfflineCheckpoint(item.id, seconds: $0, periodic: true) },
                    onlineActionsAllowed: allowsOnlineActions))
        } else {
            video
        }
    }

    /// 「不感兴趣」：记负反馈 → 从列表拿掉 → 切下一条。
    /// 不通知抖音：作者主页/收藏里的内容本来就来自这个作者/这一次收藏，
    /// 服务端那条 dislike 只会影响账号侧推荐，本地过滤才是真的要的那一步。
    private func dislikeFromList(_ id: String) {
        guard let i = playback.items.firstIndex(where: { $0.id == id }) else { return }
        DYDislikeLedger.record(playback.items[i])
        let next = i + 1 < playback.items.count ? playback.items[i + 1].id : (i > 0 ? playback.items[i - 1].id : nil)
        playback.items.remove(at: i)
        if let next {
            advance(from: id, to: next)
        } else if !playback.items.isEmpty {
            playback.currentID = playback.items[0].id
        }
        show("将减少此类推荐")
    }

    private func requireConnection() -> Bool {
        guard allowsOnlineActions else { show("联网后可用"); return false }
        return true
    }

    private func skipFailedOfflineVideo(_ id: String) {
        guard playback.currentID == id else { return }
        failedOfflineVideos.insert(id)
        let playable = nextOfflineVideo(after: id)
        if let playable { advance(from: id, to: playable.id) }
        else { show("这个离线视频无法播放") }
    }

    private func nextOfflineVideo(after id: String) -> DYAweme? {
        guard let i = playback.items.firstIndex(where: { $0.id == id }) else { return nil }
        return playback.items.dropFirst(i + 1).first {
            !failedOfflineVideos.contains($0.id) && DYOfflineVideoStore.localURL($0.id) != nil
        }
    }

    /// 「自动连播」打开时播完切下一条；到尾部先拉下一页
    /// 自动连播翻页带滑动动画；分页代理没接上时退回直接切
    private func advance(from: String, to: String) {
        if !DYPagerAdvance.request(from: from, to: to) { withAnimation { playback.currentID = to } }
    }

    @MainActor private func loadOlderIfNeeded(around i: Int) {
        guard !offlineLibrary, i <= 3, let loadOlder, !playback.loadingOlder else { return }
        playback.loadingOlder = true
        Task {
            let older = await loadOlder()
            playback.mergeIncoming(older, prepend: true)
            playback.loadingOlder = false
        }
    }

    private func playNext(after id: String) {
        if offlineLibrary {
            guard playback.currentID == id else { return }
            if let next = nextOfflineVideo(after: id) { advance(from: id, to: next.id) }
            return
        }
        guard let i = playback.items.firstIndex(where: { $0.id == id }) else { return }
        if i + 1 < playback.items.count { advance(from: id, to: playback.items[i + 1].id); return }
        guard let loadMore, !playback.loadingMore else { return }
        playback.loadingMore = true
        Task {
            let more = await loadMore()
            playback.mergeIncoming(more, prepend: false)
            playback.loadingMore = false
            if let j = playback.items.firstIndex(where: { $0.id == id }), j + 1 < playback.items.count {
                advance(from: id, to: playback.items[j + 1].id)
            }
        }
    }

    private func show(_ s: String) {
        toast = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if toast == s { toast = nil } }
    }

    private func toggleLike(_ id: String, force: Bool?) {
        guard requireConnection() else { return }
        let has = playback.liked.contains(id), want = force ?? !has
        guard want != has else { return }
        let index = playback.items.firstIndex(where: { $0.id == id })
        let item = index.map { playback.items[$0] }
        let previousDigged = item?.userDigged
        if want { playback.liked.insert(id) } else { playback.liked.remove(id) }
        if let index { playback.items[index].userDigged = want ? 1 : 0 }
        func revert(_ message: String) {
            if want { playback.liked.remove(id) } else { playback.liked.insert(id) }
            if let i = playback.items.firstIndex(where: { $0.id == id }) { playback.items[i].userDigged = previousDigged }
            show(message)
        }
        Task {
            do {
                switch try await bridge.digg(id, like: want, itemType: item?.diggItemType ?? 0) {
                case .ok:
                    let latest = playback.items.first(where: { $0.id == id }) ?? item
                    DYLikeSyncCenter.shared.record(id: id, item: latest, liked: want)
                case .notLoggedIn:
                    revert("抖音未登录：菜单 → 网页版 / 登录")
                case .failed(let why):
                    revert("点赞失败：\(why)")
                }
            } catch {
                revert("点赞失败：\(error.localizedDescription)")
            }
        }
    }

    private func toggleCollect(_ id: String) {
        guard requireConnection() else { return }
        let want = !playback.collected.contains(id)
        if want { playback.collected.insert(id) } else { playback.collected.remove(id) }
        Task {
            let r = try? await bridge.favorite(id, add: want)
            if case .ok = r {
                if want { DYCollectPrompt.shared.show(id, owner: .list) } else { show("已取消收藏") }
                return
            }
            if want { playback.collected.remove(id) } else { playback.collected.insert(id) }
            show("收藏失败")
        }
    }
}

// MARK: - 全局喜欢同步状态与缓存协调
