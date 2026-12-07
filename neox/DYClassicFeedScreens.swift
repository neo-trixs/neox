import QuartzCore
import SwiftUI
import Combine
import WebKit
import AVFoundation
import PhotosUI
import NeoxCore


struct DouyinFeedScreen: View {
    @AppStorage(DDChromeMode.key) private var chromeModeRaw = DDChromeMode.classic.rawValue
    @StateObject private var shared = DYFeedShared()
    var body: some View {
        Group {
            #if NEOX_DUO_APIS   // 只有 Xcode 27（iOS 27.1 SDK）能编译，CI 的 Xcode 26 编译不过
            if #available(iOS 27.1, *), chromeModeRaw == DDChromeMode.duoClassic.rawValue {
                DYClassicFeedScreen(bridge: shared.bridge, feed: shared.feed)
            } else {
                DYUpstreamFeedScreen(bridge: shared.bridge, feed: shared.feed)
            }
            #else
            // 未定义 NEOX_DUO_APIS（默认构建，CI 的 Xcode 26）：经典 Duo 那一套整段不参与编译，
            // 首页必须落到上游推荐流。⛔ 这个 #else 不能删：少了它 Group 里一个子视图都没有
            // ⇒ 装出来的 App 是纯白屏（2026-12-07 真机复现）。
            DYUpstreamFeedScreen(bridge: shared.bridge, feed: shared.feed)
            #endif
        }
        .modifier(DYHashtagFilterPresentation())
        // 剪贴板里有抖音视频链接：回到 App 直接打开播放
        .modifier(DYSharedLinkOpener(bridge: shared.bridge))
        .background(alignment: .topLeading) {
            DYDMMonitorHost()
        }
        .task { DYLaunchMute.announce(shared.feed) }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            DYLaunchMute.announce(shared.feed)
        }
    }
}

extension DYLaunchMute {
    static let notice = "已静音播放 · 在菜单里可取消静音"
    /// 开着「默认静音」且当前确实静音时才提示（用户在菜单里取消了静音就不再提示）
    @MainActor static func announce(_ feed: DYFeedModel) {
        guard UserDefaults.standard.bool(forKey: key), UserDefaults.standard.bool(forKey: mutedKey) else { return }
        // 首屏刚出来时让开 0.6 秒，免得和启动画面挤在一起
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { feed.showToast(notice) }
    }
}

extension EnvironmentValues {
    @Entry var dyStandaloneBack: (() -> Void)? = nil
    @Entry var dyStandaloneBackIdentifier = "douyin.list.back"
}

#if NEOX_DUO_APIS   // 只有 Xcode 27（iOS 27.1 SDK）能编译，CI 的 Xcode 26 编译不过
@available(iOS 27.1, *)
struct DYClassicFeedScreen: DYRecommendFeedHost {
    init(bridge: DouyinBridge, feed: DYFeedModel) {
        self.bridge = bridge
        self.feed = feed
        // 从另一套界面切过来：接着播同一条、同一进度
        // 首次布局 LazyVStack 不认 scrollPosition 初值（会停在第一条），由 DYFeedPager.onAppear 显式滚到当前条。
        let handoff = feed.handoff()
        _resume = State(initialValue: handoff?.positions ?? [:])
        _handoffID = State(initialValue: handoff?.currentID)
        _currentID = State(initialValue: handoff?.currentID)
        _scrollID = State(initialValue: handoff?.currentID)
    }
    @State private var handoffID: String?

    @AppStorage("douyin_muted_v1") private var muted = false
    @AppStorage("douyin_bg_play_v1") private var bgPlay = false
    @AppStorage("douyin_autoplay_v1") private var autoNext = false
    @AppStorage(DYVideoFit.preferenceKey) private var autoFit = true
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    /// 签名页和推荐流由 DouyinFeedScreen 持有，两套根视图共用：切换界面模式不重新连接、不换一批视频。
    @ObservedObject var bridge: DouyinBridge
    @ObservedObject var feed: DYFeedModel
    @AppStorage(DYHashtagFilter.storageKey) private var blockedHashtags = ""
    @AppStorage(DYFeedExtras.liveKey) private var feedLiveOn = true
    @AppStorage(DYFeedExtras.adKey) private var feedAdsOn = true
    @Environment(\.dyHashtagFilterPresented) private var hashtagFilterPresented
    @State private var insets = EdgeInsets()
    @State var preloader = DYPreloader()
    @State var resume: [String: Double] = [:]
    @State var currentID: String?
    @State var scrollID: String?
    @State var userScrolling = false
    @State var scrollEndTask: Task<Void, Never>?
    @State var initialized = false
    @State var refreshing = false
    @Environment(\.dyStacksLandscapeComments) private var stacksLandscapeComments
    @Environment(\.dyDuoLandscapeWindow) private var duoLandscapeWindow
    @Environment(\.dyHingeClosed) private var hingeClosed
    @State var showComments = false
    @State private var captionItem: DYAweme?
    @State private var web: DYWebTarget?
    /// App 内登录页（关注页「登录」等入口）
    @State private var showAppLogin = false
    @State private var showSettings = false
    @State private var settingsCoverID = UUID()
    /// 首页只展示推荐（2026-12 用户裁决）：关注/直播页签已下线，
    /// 旧的 DOUDUO_STARTLIVE / DOUDUO_STARTFOLLOW 调试开关一并失效。
    @State var tab: DYTab = .recommend
    @StateObject private var live = DYLiveModel()
    /// 从推荐流点进的直播间：退出直播间就回推荐原位（不留在直播频道）
    @State private var liveFromFeed = false
    @State var searchSession: DYSearchSession?
    @State private var searchIsSplit = false
    private var showSearch: Bool { searchSession != nil }
    @State var lastFeedPull = Date.distantPast
    /// 当前大页（首页/消息/我的/直播）持久化：
    /// 以前是 @State + SwiftUI 的 TabView 选中态，重启后系统把界面恢复到「消息」，但代码里还是「首页」，
    /// 于是停在信息页、外面的视频却在播。现在两边共用这一个值。
    @AppStorage(DYMainTab.storageKey) private var mainTabRaw = DYMainTab.home.rawValue
    private var mainTab: DYMainTab {
        get { DYMainTab(rawValue: mainTabRaw) ?? .home }
        nonmutating set { mainTabRaw = newValue.rawValue }
    }
    @State private var forwardedChat: DYForwardReceipt?
    @State private var visibleVideo: DYAweme?
    @State private var cleanScreen = false
    private var statusBarImmersive: Bool {
        guard mainTab == .home else { return false }
        let menuImmersive = DYImmersiveState.shared.on && tab != .live && !DYPlaybackVisibility.shared.paused
        return cleanScreen || menuImmersive
    }
    private var showMine: Bool {
        get { mainTab == .mine }
        nonmutating set { mainTab = newValue ? .mine : .home }
    }
    @State private var authorTarget: DYAweme.Author?
    @State private var authorWorkOpen = false
    /// 跟手切换的进度，相对当前内容宽度。负值推向下一频道。
    @State private var channelFraction: CGFloat = 0
    @State private var channelNeighbor: DYTab?
    @State private var channelAuthorEdge = false
    @State private var channelWidth: CGFloat = 0
    @State private var channelSettling = false
    @State private var playbackSuspended = false
    /// 启动时就停在非首页：外层暂停只记一次，避免每次 scene 变化都加一层「被遮住」
    @State private var restoredTabPauseApplied = false
    @StateObject private var followList = DYPagedModelHolder()
    @State private var followCurrentID: String?
    private var showMessages: Bool {
        get { mainTab == .messages }
        nonmutating set { mainTab = newValue ? .messages : .home }
    }
    /// A side-by-side author pane leaves the current video visible and playing.
    private var overlayOpen: Bool { hashtagFilterPresented || (showSearch && (!searchIsSplit || searchSession?.presentsVideo == true)) || showMine || showMessages || authorWorkOpen || (authorTarget != nil && !supportsSidePanel) }
    /// 全局播放速度；长按临时倍速不修改持久化偏好。
    @AppStorage("douyin_playback_rate_v1") private var playbackRate = 1.0
    @State var noticeUnread = 0
    @State private var wideToken = UUID()
    @State private var topChrome = CGRect.zero
    /// Duo 横置（合屏外屏或完全展开内屏；半折不算）。
    @State private var duoLandscape = false
    private var titleCentersOnScreen: Bool { duoLandscape && !sidePanelOpen }
    @State private var supportsSidePanel = false
    @State private var measuredSidePanel = false
    @State private var residentComments = false
    @State private var bookFoldComments = false
    private var liveRoomOpen: Bool { tab == .live && live.entered }
    private var sidePanelOpen: Bool {
        !showSearch && (residentComments || (supportsSidePanel && (authorTarget != nil || (showComments && !presentsLandscapeComments))))
    }
    private var hidesVideoChrome: Bool { (!showSearch && (showComments || residentComments || authorTarget != nil)) || liveRoomOpen }
    private var innerPortrait: Bool { stacksLandscapeComments && !hingeClosed }
    private var compactDuoHeader: Bool { hingeClosed || innerPortrait }
    private var anchorsHeaderToWindow: Bool { horizontalCommentStatus || compactDuoHeader }

    @State private var contentTopInset: CGFloat = 0
    @State private var compactHeaderInsets = EdgeInsets()
    private var headerTopInset: CGFloat {
        max(DYDuoMetrics.windowSafeTop, DYDuoMetrics.isDuoHardware ? 0 : contentTopInset, 8)
    }

    private var commentAweme: DYAweme? { (tab == .follow ? visibleVideo : (current?.live == nil ? current : nil)) ?? captionItem }
    private var horizontalCommentStatus: Bool {
        (bookFoldComments || (duoLandscapeWindow && showComments))
            && !showSearch && authorTarget == nil && tab != .live && commentAweme != nil
    }

    private var hidesCommentStatus: Bool {
        (hingeClosed || stacksLandscapeComments) && showComments && !showSearch
            && authorTarget == nil && tab != .live && commentAweme != nil
    }

    private var presentsLandscapeComments: Bool {
        showComments && !showSearch && authorTarget == nil && tab != .live
            && DYInlineCommentPlacement.applies(to: commentAweme, enabled: stacksLandscapeComments)
    }

    /// 登录页 / 网页关掉后：重开签名页重新读登录态，再刷推荐，推荐流跟着账号走
    private func reloadAfterLogin() {
        DYLikeSyncCenter.shared.reset(reason: "reloadAfterLogin")
        live.reset()
        followList.resetModel(); followCurrentID = nil
        reloadRecommendationsAfterLogin()
        if tab == .live { Task { await live.load(bridge, reset: true) } }
    }

    var body: some View {
        systemTabs
        .modifier(DYSearchPresentation(bridge: bridge, session: $searchSession, isSplit: $searchIsSplit,
                                      onOpen: { showComments = false }))
        .environment(\.dyOpenLiveRoom, { room in
            DYSearchSession.transition { searchSession = nil }
            enterFeedLive(room)
        })
        .ddOnChange(of: showComments) { _, shown in
            if shown { searchSession = nil }
            else { captionItem = nil }
        }
        .background(DouyinBridgeHost(bridge: bridge).frame(width: 1, height: 1).allowsHitTesting(false))
        .task {
            guard !initialized else { return }
            initialized = true
            #if DEBUG
            if ProcessInfo.processInfo.environment["DOUDUO_HASHTAG_FIXTURE"] == "1", !DYOfflineDownloads.shared.isOffline {
                feed.items = feed.allowedRecommendations(DYFeedModel.hashtagFixtures)
                currentID = feed.items.first?.id
                scrollID = currentID
                return
            }
            #endif
            try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, options: DYLaunchMute.sessionOptions)
            try? AVAudioSession.sharedInstance().setActive(true)
            #if DEBUG
            if ProcessInfo.processInfo.environment["DOUDUO_SELFTEST"] == "1" { Task { await DDSelfTest.run(bridge) } }
            if ProcessInfo.processInfo.environment["DOUDUO_APITEST"] == "1" { Task { await DDApiProbe.run(bridge) } }
            if ProcessInfo.processInfo.environment["DOUDUO_SEARCHCAT"] == "1" { Task { await DDSearchCatProbe.run(bridge) } }
            if ProcessInfo.processInfo.environment["DOUDUO_IMREAD"] == "1" { Task { await DDIMReadProbe.run() } }
            if ProcessInfo.processInfo.environment["DOUDUO_CLIENTAB"] == "1" { Task { await DDClientABProbe.run() } }
            if let t = ProcessInfo.processInfo.environment["DOUDUO_IMSEND"], !t.isEmpty { Task { await DDIMSendProbe.run(t) } }
            if let js = ProcessInfo.processInfo.environment["DOUDUO_CHATJS"], !js.isEmpty { Task { await DDChatJSProbe.run(js) } }
            if ProcessInfo.processInfo.environment["DOUDUO_LIVEPROBE"] == "1" { Task { await DDFeatureProbe.run(bridge, live: live) } }
            if let spec = ProcessInfo.processInfo.environment["DOUDUO_AUTOSWIPE"] {
                let parts = spec.split(separator: ",").compactMap { Double($0) }
                let count = Int(parts.first ?? 3), dwell = parts.count > 1 ? parts[1] : 3
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(6))
                    for _ in 0..<count {
                        try? await Task.sleep(for: .seconds(dwell))
                        guard let id = currentID, let i = feed.items.firstIndex(where: { $0.id == id }), i + 1 < feed.items.count else { continue }
                        advance(from: id, to: feed.items[i + 1].id)
                    }
                    DYLiveModel.log("DDAUTOSWIPE done n=\(count)")
                }
            }
            #if DEBUG
            if ProcessInfo.processInfo.environment["DOUDUO_APISCAN"] == "1" { Task { await DYApiScanner.run(bridge) } }
            if ProcessInfo.processInfo.environment["DOUDUO_CPROBE"] == "1" { Task { await DYCommentApiProbe.run(bridge) } }
            if ProcessInfo.processInfo.environment["DOUDUO_WEBAPI"] == "1" { Task { await DYWebApiProbe.run(bridge) } }
            if ProcessInfo.processInfo.environment["DOUDUO_IMGUP"] == "1" { Task { await DYWebApiProbe.uploadSmoke(bridge) } }
            if ProcessInfo.processInfo.environment["DOUDUO_LOGINPROBE"] == "1" { Task { await DYLoginProbe.run(bridge) } }
            #endif
            if ProcessInfo.processInfo.environment["DOUDUO_EXPORTTEST"] == "1" { Task { await DDFeatureProbe.exportHeadProbe(bridge) } }
            // 真机验收用：DOUDUO_STARTLIVE=1 + DOUDUO_AUTOLIVEROOM=1 直接进房，省去手点。
            if ProcessInfo.processInfo.environment["DOUDUO_AUTOLIVEROOM"] == "1" {
                Task { @MainActor in
                    var waited = 0
                    while live.rooms.isEmpty, waited < 24 {
                        try? await Task.sleep(for: .milliseconds(500))
                        waited += 1
                    }
                    try? await Task.sleep(for: .milliseconds(800))
                    if !live.entered, !live.rooms.isEmpty { live.enterRoom() }
                }
            }
            #endif
            if tab == .live { return }   // 起手就是直播页（调试）时别把推荐流的播放器都拉起来
            if DYOfflineDownloads.shared.isOffline {
                await updateOfflineFeed(true)
                if feed.offlinePlayback { return }
            }
            // 秒开：先播上次缓存好、还没看过的；连接抖音 / 拉推荐在后台接着往后补（两套界面共用 DYFeedModel.restoreForLaunch）
            let handedOff = handoffID.map { id in feed.items.contains { $0.id == id } } ?? false
            if handedOff, let id = handoffID {
                // 从另一套界面切过来（init 里已接手进度）：列表原样沿用，不重排、不重新拉推荐
                DYLiveModel.log("DDHANDOFF id=\(id.suffix(6)) at=\(String(format: "%.1f", resume[id] ?? 0)) n=\(feed.items.count)")
                currentID = id
                scrollID = id
            } else {
                if let restored = feed.restoreForLaunch() {
                    resume = restored.positions
                    currentID = restored.currentID
                    scrollID = currentID
                }
                // 恢复的会话里「当前条之后」是上次的排法：按现在的方向 / 比例重排（当前这条不动）
                if currentIndex != nil { feed.remix(after: currentIndex, keepAll: true) }
                await feed.loadMore(bridge)
                if currentID == nil { currentID = feed.items.first?.id }
                focusCurrent()
            }
            #if DEBUG
            // 用真实作品详情复验元数据显示，不造预览数据、不做账号互动。
            if !handedOff, let id = ProcessInfo.processInfo.environment["DOUDUO_VIDEO_ID"],
               let item = try? await bridge.awemeDetail(id) {
                // 跟推荐流一样走边下边播（不登记的话播放页退成在线直连，复现不了快进卡）
                if let u = item.play.flatMap(URL.init(string:)) { DYStreamStore.shared.register(item, remote: u) }
                feed.items = [item]; currentID = item.id; scrollID = item.id
                focusCurrent()
            }
            // DOUDUO_LIVEDELAY 自动跳直播已移除：首页只展示推荐。
            let env = ProcessInfo.processInfo.environment
            if let o = env["DOUDUO_OPEN"] {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                switch o {
                case "search": openSearch()
                case "mine": showMine = true
                case "follow": tab = .follow
                // UI 测试：直接落在瓜果页（白屏回归要验「刷新媒体信息」，不能靠顶点栏）
                case "mango": tab = .mango
                case "author": authorTarget = current?.author
                case "comments": showComments = true
                case "messages": showMessages = true
                case "login": web = DYWebTarget(url: URL(string: "https://www.douyin.com/?recommend=1")!)
                case "qr": Task { await bridge.debugQRLogin() }
                case "export": Task { await bridge.debugExportCookies() }
                case "import": Task { await bridge.debugImportCookies() }
                default: break
                }
            }
            if env["WUWEI_DEBUG_DOUYIN_ADVANCE"] == "1" {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if feed.items.count > 1 { withAnimation { currentID = feed.items[1].id } }
            }
            // WUWEI_DEBUG_DOUYIN_LIVE 自动跳直播已移除：首页只展示推荐。
            if env["WUWEI_DEBUG_DOUYIN_COMMENTS"] == "1" {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                showComments = true
            }
            #endif
        }
        .task(id: currentID) {
            // 旧会话没有新增字段：只补当前作品元数据，不换播放地址、不丢进度。
            guard !feed.offlinePlayback, let id = currentID, feed.items.contains(where: { $0.id == id && $0.publishedAt == nil }),
                  let detail = try? await bridge.awemeDetail(id), !Task.isCancelled,
                  let index = feed.items.firstIndex(where: { $0.id == id }) else { return }
            feed.items[index].publishedAt = detail.publishedAt
            feed.items[index].aiDeclaration = detail.aiDeclaration
            saveSession()
        }
        .ddOnChange(of: currentID) { old, new in
            // ⚠️ 宽屏（Duo 内屏）首次布局时 ScrollView 会把 scrollPosition 回写成 nil → 没有「当前条」→ 全部不播、上滑也不认。
            // 列表非空时把 nil 顶回上一个；刷新 / 重载会先清空列表再置 nil，不受影响。
            if new == nil, let old, feed.items.contains(where: { $0.id == old }) { currentID = old; return }
            // 2A 提前起播时收尾动画还没停：等它停了再同步滚动位置，免得和收尾动画抢位置
            let wait = DYPagingDelegate.settleEndsAt - CACurrentMediaTime()
            if wait > 0 {
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: UInt64((wait + 0.02) * 1_000_000_000))
                    if currentID == new { scrollID = new }
                }
            } else { scrollID = new }
            // 滑动起播那一帧的主线程耗时：超 16ms 就是肉眼可见的顿挫，分段记下来定位
            let t0 = CACurrentMediaTime()
            DYSwipeProbe.mark("curID(\(new?.suffix(4) ?? "-"))")
            focusCurrent()
            let t1 = CACurrentMediaTime()
            saveSession()
            let t2 = CACurrentMediaTime()
            reportWatch(old: old, new: new)
            let t3 = CACurrentMediaTime()
            if t3 - t0 > 0.016 {
                DYLiveModel.log("DDSWIPECOST focus=\(Int((t1-t0)*1000))ms save=\(Int((t2-t1)*1000))ms watch=\(Int((t3-t2)*1000))ms n=\(feed.items.count)")
            }
        }
        // 侧栏作者主页与视频并排时，划到下一条视频要换成新视频作者的主页
        .ddOnChange(of: commentAweme?.id) { _, _ in followAuthorPane() }
        // 开 App 时推荐没拉到（签名还没好 / 网络抖一下）：签名一就绪立刻补拉，之后每 2 秒检查一次（补拉本身 3 秒节流）
        .onReceive(bridge.$signReady) { ok in if ok { refillIfStuck(reason: "sign") } }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in refillIfStuck(reason: "timer") }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            saveSession()
        }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in
            if DDPlayback.shared.appIsActive { saveSession() }
        }
        .ddOnChange(of: feed.items.map(\.id)) { _, _ in feedGrew() }
        .ddOnChange(of: feed.landscapeWhenWide) { _, _ in remixUpcoming() }
        .ddOnChange(of: feed.portraitMix) { _, _ in remixUpcoming() }
        .onReceive(DYOfflineDownloads.shared.$isOffline.removeDuplicates()) { offline in
            Task { await updateOfflineFeed(offline) }
        }
        .onReceive(DYOfflineDownloads.shared.$storageRevision) { _ in
            Task { await refreshOfflineQueueIfNeeded() }
        }
        .modifier(DYOfflineAutomaticDownload(ready: initialized && !feed.items.isEmpty && !feed.offlinePlayback) { try await offlineCandidates($0) })
        .task(id: blockedHashtags + (feedLiveOn ? "|live" : "|nolive") + (feedAdsOn ? "|ad" : "|noad")) { await applyHashtagFilter() }
        .onDisappear {
            live.stop()
            preloader.clear()
            DDPlayback.shared.endSettingsCover(settingsCoverID)
        }
        .environment(\.dyOpenSettings, { showSettings = true })
        .sheet(isPresented: $showSettings, onDismiss: {
            DDPlayback.shared.endSettingsCover(settingsCoverID)
            if feed.offlinePlayback { Task { await updateOfflineFeed(true, refresh: true) } }
        }) {
            DYSettingsScreen(onCacheCleared: { focusCurrent() },
                             offlineCandidateSource: { try await offlineCandidates($0) },
                             offlineInteractionBridge: bridge)
                .onAppear { DDPlayback.shared.beginSettingsCover(settingsCoverID) }
        }
        .fullScreenCover(item: $web, onDismiss: {
            // 网页里可能登录 / 过了验证：重开签名页，先重新读登录态，再刷推荐
            reloadAfterLogin()
        }) { t in
            DouyinWebScreen(start: t.url)
        }
        .sheet(isPresented: $showAppLogin, onDismiss: { reloadAfterLogin() }) { DYAppLoginScreen() }
        .modifier(DYSessionLostAlert { showAppLogin = true })
        .ddOnChange(of: bridge.followSession) { _, _ in
            followList.resetModel()
            followCurrentID = nil
        }
        .task { await refreshNoticeUnread() }
        .task {
            #if DEBUG
            // 模拟器无触摸输入：DOUDUO_MSGTEST=1 → 起播后自动打开消息页
            if ProcessInfo.processInfo.environment["DOUDUO_MSGTEST"] == "1" {
                try? await Task.sleep(for: .seconds(8))
                showMessages = true
                DYLiveModel.log("DDMSGTEST auto-open messages")
            }
            #endif
        }
        .task {
            // 只预取一页直播元数据，不拉流、不进房；用户点直播时不必再从零等列表。
            guard tab != .live else { return }
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            guard live.rooms.isEmpty, !Task.isCancelled else { return }
            await live.load(bridge, reset: true)
        }
        .ddOnChange(of: showMessages) { _, open in
            if open { DYMessageOpenProbe.tapped() }
            if !open { Task { await refreshNoticeUnread() } }
        }
        .modifier(DYDMBannerModifier(messagesVisible: showMessages, openMessages: { showMessages = true }))
        // 启动查新版本 / 刚升级完显示一次本次更新内容
        .modifier(DDReleaseNotesModifier())
        .onReceive(DYLikeSyncCenter.shared.$lastChange) { feed.applyExternalLikeChange($0) }
    }

    private var systemTabs: some View {
        TabView(selection: Binding(get: { mainTab }, set: { mainTab = $0 })) {
                        DYMineScreen(bridge: bridge,
                         onLogin: { reloadAfterLogin() },
                         onAuthor: { item in
                             mainTab = .home
                             DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { authorTarget = item.author }
                         },
                         onMessages: { mainTab = .messages })
                .environment(\.dyMineVisible, mainTab == .mine)
                .tint(nil)
            
            .tabItem { Label("我的", systemImage: "person.crop.circle") }
            .tag(DYMainTab.mine)
                        DYMessagesScreen(bridge: bridge, onMine: { mainTab = .mine }, onWeb: { url in
                mainTab = .home
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { web = DYWebTarget(url: url) }
            }, forwardedShare: forwardedChat)
            .tint(nil)
            
            .tabItem { Label("消息", systemImage: "bubble.left.and.bubble.right") }
            .tag(DYMainTab.messages)
            .badge(noticeUnread)
                        NavigationStack {
                layoutRoot
                    .background { DYHomeReselectionGuard(onDoubleTap: { tapChannel(.recommend) }).allowsHitTesting(false) }
                    .ignoresSafeArea(.container, edges: presentsLandscapeComments ? [.top, .horizontal]
                                     : hidesCommentStatus ? .horizontal : [])
                    .coordinateSpace(.named("douduo.feed"))
                    .environment(\.duoSystemBars, true)
                    .environment(\.duoInlineVideoNavigation, sidePanelOpen || hidesCommentStatus)
                    .environment(\.duoVisibleVideo, $visibleVideo)
                    .environment(\.duoCleanScreen, cleanScreen)
                    .environment(\.dyClassicBottomBar, hidesVideoChrome || cleanScreen ? 0 : DYClassicBottomBarHeight)
                    // Non-folding devices use the custom header. An empty native
                    // navigation bar would intercept its taps and cover Search.
                    .toolbarVisibility(liveRoomOpen || !DYDuoMetrics.isDuoHardware ? .hidden : .visible, for: .navigationBar)
                    .ddHideNavigationAndBottomBarBackground()
                    .toolbarColorScheme(.dark, for: .navigationBar, .bottomBar)
                    .toolbarMinimizationBehavior(.never, for: .navigationBar)
                    .ddScrollEdgeEffectHidden(true, for: .all)
                    // Hide the underlying native selector for compact
                    // sheets too, so dismissing comments does not restore
                    // a previously expanded tab picker over the video rail.
                    .modifier(DYSystemTabBar(hidden: hidesVideoChrome, owner: .home))
                    .modifier(DYCommentBarPolicy(hidesStatus: hidesCommentStatus,
                                                 usesHorizontalStatus: horizontalCommentStatus))
            }
            .tint(nil)
            
            .tabItem { Label("首页", systemImage: "house") }
            .tag(DYMainTab.home)
        }
        .environment(\.dyForwardOpenChat, { receipt in
            forwardedChat = receipt
            mainTab = .messages
        })
        .overlay(alignment: .bottom) {
            if !DYClassicBarState.shared.hidden.contains(mainTab) {
                DYClassicBottomBarHost(tab: mainTab, unread: noticeUnread, immersive: cleanScreen && mainTab == .home,
                                   onSelect: { target in
                                       mainTab = target
                                   },
                                   onImmersive: {
                                       if mainTab != .home { mainTab = .home }
                                       cleanScreen.toggle()
                                   }) { moreExtrasMenu }
            }
        }
        // Only the tab selector inherits this accent. Every tab restores the
        // existing default tint; explicitly styled buttons keep their colors.
        .tint(theme.accent.color(for: scheme))
        .toolbarColorScheme(mainTab == .home ? .dark : nil, for: .tabBar)
        // The tab container owns the system status bar when the toolbar axis changes.
        .dyCommentStatusVisibility(hidden: mainTab == .home && hidesCommentStatus)
        .ddOnChange(of: mainTab) { old, selected in
            saveSession()
            if selected != .home { DDPlayback.shared.pauseAll(reason: .cover) }
            else if old != .home { DDPlayback.shared.releaseCover() }   // 回首页要成对释放，否则一直算「被遮住」
        }
        .task {
            // 重启恢复：直接落在消息/我的/直播页时，外层视频必须保持暂停（只做一次，避免重复计数）
            if mainTab != .home, !restoredTabPauseApplied {
                restoredTabPauseApplied = true
                DDPlayback.shared.pauseAll(reason: .cover)
            }
        }
    }

    @ViewBuilder
    private var layoutRoot: some View {
        GeometryReader { geo in
            let wide = DYFeedOrientation.playAreaIsWide(geo)
            flatArrangement(geo)
                .onAppear { feed.screenWide = wide }
                .ddOnChange(of: geo.safeAreaInsets, initial: true) { _, value in
                    insets = value
                    if !showComments { compactHeaderInsets = value }
                }
                .ddOnGeometryChange(for: CGFloat.self) { proxy in
                    max(proxy.frame(in: .global).minY, proxy.safeAreaInsets.top)
                } action: { contentTopInset = $0 }
                .ddOnGeometryChange(for: Bool.self) { proxy in
                    proxy.size.width >= DYDuoMetrics.legacyWideMin || (DYDuoMetrics.foldIsActive(proxy) && proxy.size.width > proxy.size.height)
                } action: { measuredSidePanel = $0 }
                // The author page owns the work's full-screen cover. Keep that
                // exact presenter mounted during a fold, then move the author
                // page only after the user dismisses the work.
                .ddOnChange(of: measuredSidePanel, initial: true) { _, measured in
                    if !authorWorkOpen { supportsSidePanel = measured }
                }
                .ddOnChange(of: authorWorkOpen) { _, open in
                    if !open { supportsSidePanel = measuredSidePanel }
                }
                .ddOnGeometryChange(for: Bool.self) { proxy in
                    DYDuoMetrics.isDuoHardware && !DYDuoMetrics.foldIsActive(proxy) && proxy.size.width > proxy.size.height
                } action: { duoLandscape = $0 }
                .ddOnChange(of: wide) { _, w in
                    // 转屏过程中尺寸会抖几下，稳定 0.4 秒再重排
                    let token = UUID(); wideToken = token
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                        guard wideToken == token, feed.screenWide != w else { return }
                        feed.screenWide = w
                        remixUpcoming()
                    }
                }
        }
        .environment(\.dyExpandedCaptionID, captionItem == nil ? nil : commentAweme?.id)
        .environment(\.dyExpandVideoCaption, { item in
            authorTarget = nil
            captionItem = item
            showComments = true
        })
    }

    /// 一套布局通吃所有状态，且**不换容器**（换容器会重建播放器 → 黑屏 / 重播）：
    /// - 平放/外屏：视频铺满；够宽时评论从右侧滑出（视频缩窄），窄屏走底部 sheet
    /// - 半折叠：视频自动缩到一多半，另一半常驻评论（宽>高→左右分；高>宽→上下分）
    private func flatArrangement(_ geo: GeometryProxy) -> some View {
        // 评论排布四种界面同一份：DYCommentStage（原样搬自这里）
        DYCommentStage(geo: geo, bridge: bridge, aweme: commentAweme, showComments: $showComments,
                       showSearch: showSearch, isLive: tab == .live,
                       stacksLandscapeComments: stacksLandscapeComments,
                       hidesCommentStatus: hidesCommentStatus, horizontalCommentStatus: horizontalCommentStatus,
                       showsCaption: captionItem != nil,
                       authorPane: (id: authorTarget?.id, workOpen: authorWorkOpen, supportsSidePanel: supportsSidePanel),
                       onPage: tab == .recommend ? { pageBy($0) } : nil,
                       onLiveTap: tab == .recommend ? current?.live.map { l in { enterFeedLive(l.room) } } : nil,
                       feed: { feedArea },
                       author: {
                           if let author = authorTarget {
                               DYAuthorScreen(bridge: bridge, author: author,
                                              onWeb: { web = DYWebTarget(url: $0) },
                                              onClose: { withAnimation(.snappy) { authorTarget = nil } },
                                              onWorkPresentationChange: { authorWorkOpen = $0 })
                                   .id(author.id)
                           }
                       },
                       onLayout: { resident, bookFold in
                           residentComments = resident
                           bookFoldComments = bookFold
                       })
    }

    /// Only an explicit tap on the selected recommendation channel refreshes.
    /// Swipes and programmatic channel selection preserve the current video.
    private func tapChannel(_ target: DYTab) {
        guard !channelSettling else { return }
        tapChannel(target, switchTab: selectTab)
    }

    private func selectTab(_ target: DYTab) {
        DYLiveModel.log("DDTAB select target=\(target) from=\(tab) screen=classic settling=\(channelSettling) width=\(Int(channelWidth))")
        guard tab != target, !channelSettling else { return }
        showComments = false
        authorTarget = nil
        guard channelWidth > 1 else {
            tab = target
            return
        }
        channelNeighbor = target
        commitChannelDrag(to: target, duration: 0.28)
    }

    private var shownChannels: [DYTab] {
        if let channelNeighbor, channelNeighbor != tab { return [tab, channelNeighbor] }
        return [tab]
    }

    private func channelOffset(_ channel: DYTab, width: CGFloat) -> CGFloat {
        let tabs = DYClassicChannelDrag.order
        guard let settled = tabs.firstIndex(of: tab), let index = tabs.firstIndex(of: channel) else { return 0 }
        return channelFraction * width + CGFloat(index - settled) * width
    }

    private func applyChannelDrag(translation: CGFloat, width: CGFloat) {
        guard !channelSettling else { return }
        let width = width > 1 ? width : channelWidth
        guard width > 1 else { return }
        let drag = DYClassicChannelDrag.update(tab: tab, translation: translation, width: width)
        channelFraction = drag.fraction
        channelNeighbor = drag.neighbor
        channelAuthorEdge = drag.authorEdge
    }

    private func endChannelDrag(translation: CGFloat, predicted: CGFloat, width: CGFloat, cancelled: Bool) {
        guard !channelSettling else { return }
        let width = width > 1 ? width : channelWidth
        if DYClassicChannelDrag.opensAuthor(authorEdge: channelAuthorEdge, translation: translation,
                                            predicted: predicted, width: width, cancelled: cancelled) {
            cancelChannelDrag()
            openCurrentAuthor()
            return
        }
        if !cancelled, let dest = channelNeighbor, width > 1,
           DYClassicChannelDrag.commits(translation: translation, predicted: predicted, width: width) {
            commitChannelDrag(to: dest)
        } else {
            cancelChannelDrag()
        }
    }

    private func openCurrentAuthor() {
        guard tab == .recommend, let author = current?.author else { return }
        showComments = false
        authorTarget = author
    }

    /// 并排显示的作者主页跟随当前视频；作品全屏打开时不动，免得把作品页一起换掉
    private func followAuthorPane() {
        guard supportsSidePanel, !authorWorkOpen, let shown = authorTarget,
              let author = commentAweme?.author, author.id != shown.id else { return }
        DYLiveModel.log("DDAUTHOR pane follow from=\(shown.id.suffix(6)) to=\(author.id.suffix(6))")
        authorTarget = author
    }

    private func commitChannelDrag(to dest: DYTab, duration: TimeInterval = 0.22) {
        guard !channelSettling, dest != tab else { cancelChannelDrag(); return }
        let tabs = DYClassicChannelDrag.order
        let forward = (tabs.firstIndex(of: dest) ?? 0) > (tabs.firstIndex(of: tab) ?? 0)
        channelSettling = true
        withAnimation(.easeOut(duration: duration)) { channelFraction = forward ? -1 : 1 }
        let wait = UInt64(duration * 1000) + 30
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(wait))
            finishChannel(at: dest)
        }
    }

    private func cancelChannelDrag() {
        guard channelFraction != 0 || channelNeighbor != nil else { return }
        channelSettling = true
        withAnimation(.easeOut(duration: 0.22)) { channelFraction = 0 }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(230))
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                channelFraction = 0
                channelNeighbor = nil
                channelAuthorEdge = false
                channelSettling = false
            }
        }
    }

    private func finishChannel(at target: DYTab) {
        playbackSuspended = true
        Task { @MainActor in
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                tab = target
                channelFraction = 0
                channelNeighbor = nil
                channelAuthorEdge = false
                channelSettling = false
            }
            playbackSuspended = false
        }
    }

    @ViewBuilder
    private var feedArea: some View {
        ZStack(alignment: .top) {
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .topLeading) {
                    ForEach(shownChannels, id: \.self) { channel in
                        channelPage(channel)
                            .frame(width: width, height: geo.size.height)
                            .offset(x: channelOffset(channel, width: width))
                            .allowsHitTesting(channel == tab && !channelSettling)
                    }
                }
                .frame(width: width, height: geo.size.height, alignment: .topLeading)
                .clipped()
            }
            .ddOnGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { width in
                if width > 1 { channelWidth = width }
            }
            if let t = feed.toast {
                Text(t).font(.footnote.weight(.medium)).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(.black.opacity(0.62)))
                    .frame(maxHeight: .infinity, alignment: .center)
                    .transition(.opacity)
                    .allowsHitTesting(false)
                    .accessibilityIdentifier("douyin.toast")
            }
            #if DEBUG
            // UI 测试锚点：当前视频 id / 当前锁定倍速
            Text(currentID ?? "-").font(.caption2).opacity(0.01)
                .accessibilityIdentifier("douyin.currentID")
                .allowsHitTesting(false)
            Text(String(format: "%g", playbackRate)).font(.caption2).opacity(0.01)
                .accessibilityIdentifier("douyin.rate")
                .allowsHitTesting(false)
            DYRefreshProbeAnchor()
            #endif
        }
        .overlay(alignment: .top) {
            GeometryReader { header in
                let headerInsets = compactDuoHeader && showComments ? compactHeaderInsets : insets
                // This is a sibling of the pager, never a child of a video page.
                topBar
                    .frame(maxWidth: 440)
                    .frame(maxWidth: .infinity)
                .buttonStyle(.plain)
                .foregroundStyle(.white)
                .padding(.horizontal, 8 + (sidePanelOpen && !compactDuoHeader ? 0 : max(headerInsets.leading, headerInsets.trailing,
                    hingeClosed && !showComments ? DYDuoMetrics.trailingOcclusionInset(header,
                        pane: CGRect(x: 0, y: 0, width: header.size.width, height: 96)) : 0)))
                // The adjacent pane owns the horizontal status bar in landscape.
                .padding(.top, anchorsHeaderToWindow ? 8 : headerTopInset)
                .background {
                    LinearGradient(colors: [.black.opacity(0.42), .clear], startPoint: .top, endPoint: .bottom)
                        .ignoresSafeArea(edges: .top).allowsHitTesting(false)
                }
                .offset(y: anchorsHeaderToWindow ? -header.frame(in: .global).minY : 0)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("douyin.feed.header")
                .opacity(cleanScreen || liveRoomOpen || presentsLandscapeComments ? 0 : 1)
                .allowsHitTesting(!cleanScreen && !liveRoomOpen && !(compactDuoHeader && showComments))
                .accessibilityHidden(cleanScreen || liveRoomOpen || presentsLandscapeComments)
            }
            .ignoresSafeArea(.container, edges: anchorsHeaderToWindow ? .top : [])
        }
        // The video and bottom chrome reach the physical screen; add the actual
        // home-indicator inset once, inside each page, rather than twice.
        .ignoresSafeArea(.container)
        .ddOnChange(of: tab) { _, t in
            if t == .recommend { focusCurrent() } else { preloader.clear() }
            if t != .live { live.stop() }
        }
        .ddOnChange(of: live.entered) { _, entered in
            guard !entered, liveFromFeed else { return }
            liveFromFeed = false
            DYLiveModel.log("DDFEEDLIVE back to recommend")
            if tab == .live { selectTab(.recommend) }
        }
        .ddOnChange(of: tab) { _, t in if t != .live { liveFromFeed = false } }
        // 沉浸模式（底栏按钮或更多菜单）同时藏时间 / 信号（根视图按 DDStatusBarPolicy 藏）
        .ddOnChange(of: statusBarImmersive, initial: true) { _, on in DDStatusBarPolicy.shared.immersive = on }
        .onDisappear { DDStatusBarPolicy.shared.immersive = false }
        .navigationDestination(item: Binding(get: { supportsSidePanel ? nil : authorTarget }, set: { if !supportsSidePanel { authorTarget = $0 } })) { a in
            DYAuthorScreen(bridge: bridge, author: a, onWeb: { u in web = DYWebTarget(url: u) },
                           onWorkPresentationChange: { authorWorkOpen = $0 })
                .navigationBarBackButtonHidden()
        }

    }

    private var headerSearch: some View {
        Button {
            openSearch()
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.title2)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("搜索")
        .accessibilityIdentifier("douyin.search")
        .accessibilityValue(showSearch ? "已打开" : "未打开")
        .opacity(showSearch && searchIsSplit ? 0 : 1)
        .allowsHitTesting(!(showSearch && searchIsSplit))
        .accessibilityHidden(showSearch && searchIsSplit)
    }

    /// 保留原版频道切换；两侧操作及安全区由系统导航栏管理。
    private var topBar: some View {
        HStack(spacing: 0) {
            ForEach(DYClassicChannelDrag.order, id: \.self) { channel in
                Button { tapChannel(channel) } label: {
                    VStack(spacing: 3) {
                        Text(channel.title).font(.headline.weight(tab == channel ? .bold : .medium))
                            .foregroundStyle(.white.opacity(tab == channel ? 1 : 0.62))
                        Capsule().fill(.white).frame(width: 16, height: 3)
                            .opacity(tab == channel ? 1 : 0)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                    .accessibilityIdentifier("douyin.channel.\(channel == .follow ? "follow" : channel == .recommend ? "recommend" : "live")")
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .accessibilityValue(channel == .recommend && refreshing ? "正在刷新" : tab == channel ? "已选择" : "")
                .accessibilityHint(channel == .recommend && tab == .recommend ? "再次点击刷新推荐" : "切换频道")
            }
            headerSearch.frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity)
        .ddOnGeometryChange(for: CGRect.self) { $0.frame(in: .named("douduo.feed")) } action: { topChrome = $0 }
        .themeShadow(.mediaLabel)
    }

    @ViewBuilder
    private func channelPage(_ channel: DYTab) -> some View {
        let audible = channel == tab && !playbackSuspended
        let interactive = channel == tab
        switch channel {
        case .live:
            DYLiveFeed(bridge: bridge, model: live, onWeb: { u in web = DYWebTarget(url: u) },
                       active: audible && web == nil && !overlayOpen,
                       topChrome: topChrome, screenInsets: insets,
                       onChannelDrag: interactive ? { dx, width in applyChannelDrag(translation: dx, width: width) } : nil,
                       onChannelDragEnd: interactive ? { dx, predicted, width, cancelled in
                           endChannelDrag(translation: dx, predicted: predicted, width: width, cancelled: cancelled)
                       } : nil)
        case .follow:
            DYFollowFeed(bridge: bridge, insets: insets, active: audible && web == nil && !overlayOpen,
                         onAuthor: { a in authorTarget = a.author },
                         onLogin: { showAppLogin = true },
                         onToast: { showToast($0) },
                         onComments: { item in
                             visibleVideo = item
                             authorTarget = nil
                             showComments = true
                         },
                         onShowRecommendations: { selectTab(.recommend) },
                         retainedList: followList,
                         preservedSelection: $followCurrentID,
                         onChannelDrag: interactive ? { dx, width in applyChannelDrag(translation: dx, width: width) } : nil,
                         onChannelDragEnd: interactive ? { dx, predicted, width, cancelled in
                             endChannelDrag(translation: dx, predicted: predicted, width: width, cancelled: cancelled)
                         } : nil)
        case .recommend:
            recommendArea(audible: audible, interactive: interactive)
        }
    }

    @ViewBuilder
    private func recommendArea(audible: Bool, interactive: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            if feed.items.isEmpty {
                VStack(spacing: WuWeiDesign.Spacing.md) {
                    if let e = feed.error {
                        Text(e).font(.footnote).multilineTextAlignment(.center)
                            .foregroundStyle(Color.secondary)
                        HStack {
                            Button("重试") { Task { await feed.loadMore(bridge); currentID = feed.items.first?.id } }
                                .buttonStyle(.borderedProminent)
                            Button("打开网页版") { web = DYWebTarget(url: DouyinWeb.home) }
                                .buttonStyle(.bordered)
                        }
                        DYHashtagFilterButton(tags: []).buttonStyle(.bordered)
                    } else {
                        ProgressView().tint(.primary)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // 四种界面共用同一个分页器（含「更快」收尾），见 DYFeedPager.swift
                DYFeedPager(items: feed.items, currentID: $currentID, scrollID: $scrollID,
                            userScrolling: $userScrolling, scrollEndTask: $scrollEndTask,
                            pageAxes: [.horizontal, .vertical]) { item, isCurrentItem in
                    if let live = item.live {
                        DYFeedLivePage(item: item, live: live,
                                       isCurrent: audible && isCurrentItem && web == nil && !overlayOpen && !showSettings,
                                       insets: insets, onEnter: { enterFeedLive($0) },
                                       onEnded: { dropEndedLive(item.id) })
                    } else {
                        page(for: item, isCurrentItem: isCurrentItem, audible: audible, interactive: interactive)
                    }
                }
            }
        }
    }

    /// 推荐里刷到的直播 → 切到「直播」频道并直接进这一间（直播间页带弹幕、商品）
    private func enterFeedLive(_ room: DYLiveRoom) {
        liveFromFeed = true
        selectTab(.live)
        live.open(room)
    }

    /// 单页构造拆成独立函数：参数太多，写在 ForEach 里会让类型检查超时。
    private func page(for item: DYAweme, isCurrentItem: Bool, audible: Bool, interactive: Bool) -> some View {
        let active = audible && isCurrentItem && web == nil && !overlayOpen && !showSettings
        return DYVideoPage(item: item,
                           isCurrent: active,
                           insets: insets,
                           resume: resume[item.id],
                           liked: feed.liked.contains(item.id),
                           collected: feed.collected.contains(item.id),
                           onLike: { toggleLike(item.id, force: nil) },
                           onCollect: { toggleCollect(item.id) },
                           onDoubleTap: { toggleLike(item.id, force: true) },
                           onComments: { authorTarget = nil; showComments.toggle() },
                           onAuthor: { showComments = false; authorTarget = item.author },
                           onSavePosition: { resume[item.id] = $0; saveSession() },
                           preloader: preloader,
                           bridge: bridge,
                           onToast: { showToast($0) },
                           onDislike: { dislike(item.id) },
                           onEnded: { playNext(after: item.id) },
                           onShowFollowing: interactive ? nil : { selectTab(.follow) },
                           onChannelDrag: interactive ? { dx, width in applyChannelDrag(translation: dx, width: width) } : nil,
                           onChannelDragEnd: interactive ? { dx, predicted, width, cancelled in
                               endChannelDrag(translation: dx, predicted: predicted, width: width, cancelled: cancelled)
                           } : nil)
            .environment(\.dyOfflineVideoPlayback, offlinePlaybackContext(for: item))
    }

    /// 经典顶栏「更多」：铺满宽度 / 静音 / 听书 / 自动连播在表层，其余全在设置页（刷新推荐 / 弹幕 / 界面不在这里重复）。
    @ViewBuilder
    private var moreExtrasMenu: some View {
        Section {
            if DYVideoFit.showsLabeledControl(on: .classicMore) {
                Toggle(isOn: $autoFit) {
                    Label(DYVideoFit.title, systemImage: "arrow.up.left.and.arrow.down.right")
                }
                .accessibilityIdentifier(DYVideoFit.moreIdentifier)
            }
            Toggle(isOn: $muted) { Label("静音", systemImage: "speaker.slash") }
                .accessibilityIdentifier("douyin.quick.muted")
            Toggle(isOn: $bgPlay) { Label("听书模式（后台播放）", systemImage: "headphones") }
                .accessibilityIdentifier("douyin.quick.bgplay")
            Toggle(isOn: $autoNext) { Label("自动连播", systemImage: "play.square.stack") }
                .accessibilityIdentifier("douyin.quick.autonext")
        }
        Section { DYSettingsButton() }
    }

}
#endif

extension Double {
    func clamped(_ lo: Double, _ hi: Double) -> Double { Swift.min(Swift.max(self, lo), hi) }
}
