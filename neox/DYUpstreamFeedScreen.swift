import QuartzCore
import SwiftUI
import Combine
import WebKit
import AVFoundation
import PhotosUI
import NeoxCore


struct DYUpstreamFeedScreen: DYRecommendFeedHost {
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

    @State private var followCommentItem: DYAweme?
    // 评论排布与经典同一份（DYCommentStage）；系统铰链状态同一来源（DYHingeStateRoot）
    @Environment(\.dyStacksLandscapeComments) private var stacksLandscapeComments
    @Environment(\.dyDuoLandscapeWindow) private var duoLandscapeWindow
    @Environment(\.dyHingeClosed) private var hingeClosed
    @State private var residentComments = false
    @State private var bookFoldComments = false
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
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
    @State var showComments = false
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
    @State private var showMine = false
    /// 顶栏「我的」按钮用的账号头像
    @State private var myUser: DYUser?
    @State private var authorTarget: DYAweme.Author?
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    @State private var showMessages = false
    /// 从模块菜单「我的」打开信息页时直接停在「我的」
    @State private var messagesStartOnMine = false
    /// 信息页「已盖上」：比 showMessages 晚一点置位。
    /// 点信息时如果同一帧就把所有视频页标成 inactive，整列视频页重建 + 播放器拆停都挤在弹出前（实测 ~550ms 才开始弹）。
    /// 先弹页面、动画走完再让视频页退场；弹出时外层视频已经由 pauseAll(.cover) 暂停，不会漏声。
    @State private var messagesCovering = false
    /// 盖在视频上的页面（我的/信息/搜索/作者）打开时，所有视频和直播都停
    private var overlayOpen: Bool { hashtagFilterPresented || (showSearch && (!searchIsSplit || searchSession?.presentsVideo == true)) || showMine || messagesCovering || authorTarget != nil }
    @AppStorage(DDChromeMode.key) private var chromeModeRaw = DDChromeMode.classic.rawValue
    private var chromeMode: DDChromeMode { DDChromeMode(rawValue: chromeModeRaw) ?? .classic }
    /// 半折叠/合屏：顶栏要整体左移躲开前摄挖孔，间距也收紧（默认模式用）
    @State private var topNudge: CGFloat = 0
    /// 默认模式顶栏的垂直位置：
    /// - Duo 内屏：0，与系统时间同一行；Duo 外屏：-80，贴物理屏顶（外屏窗口内容区比物理顶端低约 80pt）
    /// - 其他 iPhone / iPad：放到顶部安全区下沿，避开状态栏和灵动岛
    private var topBarTopPadding: CGFloat {
        if DYDuoMetrics.isDuoHardware { return hSize == .regular ? 0 : -80 }
        // 紧凑宽度下顶栏自带约 80pt 的下沉（Duo 外屏用 -80 抵消贴顶）；
        // 其他手机先抵消这 80，再让到顶部安全区下沿，避开状态栏和灵动岛。
        // 这一层忽略了顶部安全区，GeometryProxy 量到的 top 是 0，直接读窗口的安全区。
        let safeTop = DYDuoMetrics.windowSafeTop
        return hSize == .regular ? safeTop : safeTop - 80
    }
    /// 顶栏可用宽度：评论栏从右侧滑出时 = 视频区宽度，顶栏跟着视频居中、自适应收紧（默认模式用）
    @State private var topBarWidth: CGFloat?
    @State private var topChrome = CGRect.zero
    /// 直播视图报上来的布局 A 下窗格，坐标在 `douduo.feed`。
    @State private var layoutAModuleAnchor = DYLiveModuleAnchor()
    /// 本视图在 `douduo.feed` 里的框，用来把窗格坐标换成 overlay 的本地坐标。
    @State private var feedHost = CGRect.zero
    @State private var railInputActive = false
    /// 极简模式：长按模块入口时显示当前视频的作者和标题，松开消失
    private let peek = DDPeekInfo.shared
    /// 播放速度（更多 → 倍速）：全局速度，长按锁定只作用于单条视频，不写这里
    @AppStorage("douyin_playback_rate_v1") private var playbackRate = 1.0
    @State var noticeUnread = 0
    /// 功能中心 sheet（播放页模块菜单的入口）
    @State private var showFeatures = false
    @State private var wideToken = UUID()

    /// 沉浸只在播放时生效：暂停后顶栏 / 状态栏 / 模块入口都回来（直播卡没有暂停态，一直沉浸）
    private var immersiveOn: Bool {
        DYImmersiveState.shared.on && tab != .live && !DYPlaybackVisibility.shared.paused
    }

    private var chrome: some View {
        let railMode = chromeMode.usesRail
        return ZStack(alignment: .top) {
            layoutRoot
                .ignoresSafeArea(edges: [.top, .horizontal])
                .environment(\.dyRootRailTab, (railMode && tab != .live) ? tab : nil)
            if !railMode, !(tab == .live && (live.clean || live.entered)), !commentsOpen, !immersiveOn {
                VStack(spacing: 6) {
                    topBar
                }
                .padding(.top, topBarTopPadding)
                // 评论栏展开：顶栏只占视频那一块，跟着视频缩到左边。直播预览仍量这块的下沿。
                .frame(width: topBarWidth)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    GeometryReader { proxy in
                        Color.clear.preference(key: DYTopChromeFrameKey.self, value: proxy.frame(in: .named("douduo.feed")))
                    }
                }
            }
        }
        .overlayPreferenceValue(DYFeedRailPreference.self) { entries in
            if railMode, !commentsOpen {
                let entry = entries.first { $0.tab == tab && (tab != .recommend || $0.id == currentID) }
                rootActionRail(entry, selector: false)
            }
        }
        .overlay {
            if railMode, !commentsOpen, tab == .recommend {
                // 首页只展示推荐：右侧功能栏只在推荐页出现（关注/直播页签已下线）。
                rootActionRail(nil, selector: true)
            }
        }
        // 放在全部菜单栏 overlay 之后，确保发送键视觉和触摸层级都在最前。
        .overlayPreferenceValue(DYFeedComposerPreference.self) { entries in
            if let composer = entries.first(where: { $0.tab == tab && (tab != .recommend || $0.id == currentID) }) {
                composer.content
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
        .onPreferenceChange(DYFeedInputActivePreference.self) { railInputActive = $0 }
        .environment(\.dyRailInputActive, railInputActive)
        .onPreferenceChange(DYTopChromeFrameKey.self) { next in
            guard abs(next.maxY - topChrome.maxY) > 0.5 || abs(next.minY - topChrome.minY) > 0.5 else { return }
            topChrome = next
        }
        .onPreferenceChange(DYLiveModuleAnchorKey.self) { next in
            let current = layoutAModuleAnchor
            guard next.active != current.active || next.compact != current.compact
                    || abs(next.safeBottom - current.safeBottom) > 0.5
                    || abs(next.safeTrailing - current.safeTrailing) > 0.5
                    || abs(next.pane.minX - current.pane.minX) > 0.5
                    || abs(next.pane.minY - current.pane.minY) > 0.5
                    || abs(next.pane.width - current.pane.width) > 0.5
                    || abs(next.pane.height - current.pane.height) > 0.5 else { return }
            layoutAModuleAnchor = next
        }
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: DYFeedHostFrameKey.self, value: proxy.frame(in: .named("douduo.feed")))
            }
            .allowsHitTesting(false)
        }
        .onPreferenceChange(DYFeedHostFrameKey.self) { next in
            guard abs(next.minX - feedHost.minX) > 0.5 || abs(next.minY - feedHost.minY) > 0.5
                    || abs(next.width - feedHost.width) > 0.5 || abs(next.height - feedHost.height) > 0.5 else { return }
            feedHost = next
        }
        // 简洁/极简模式的 ignoresSafeArea 已在 layoutRoot 上，这里不重复加，避免影响侧边栏的安全区测量。
        .modifier(DDClassicTopInset(active: !railMode))
        .coordinateSpace(name: "douduo.feed")
        .environment(\.dyCommentsOpen, commentsOpen)
        // 外屏叠放评论时状态栏让位（与经典首页同口径）
        .modifier(DYCommentBarPolicy(hidesStatus: hidesCommentStatus,
                                     usesHorizontalStatus: horizontalCommentStatus))
        // 直播间返回键只保留 DYLiveRoomPage 里那一颗画面内「返回」胶囊：
        // 主视图不挂 NavigationStack / toolbar，避免 Duo 系统侧栏再渲染一个重复的返回按钮。
    }

    private var loadedFeed: some View {
        chrome.background(DouyinBridgeHost(bridge: bridge).frame(width: 1, height: 1).allowsHitTesting(false))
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
            if ProcessInfo.processInfo.environment["DOUDUO_COMMENT_STRESS"] != nil { Task { await DDCommentStress.run(bridge) } }
            if ProcessInfo.processInfo.environment["DOUDUO_LIVEPROBE"] == "1" { Task { await DDFeatureProbe.run(bridge, live: live) } }
            #if DEBUG
            if ProcessInfo.processInfo.environment["DOUDUO_APISCAN"] == "1" { Task { await DYApiScanner.run(bridge) } }
            if ProcessInfo.processInfo.environment["DOUDUO_CPROBE"] == "1" { Task { await DYCommentApiProbe.run(bridge) } }
            if ProcessInfo.processInfo.environment["DOUDUO_WEBAPI"] == "1" { Task { await DYWebApiProbe.run(bridge) } }
            if ProcessInfo.processInfo.environment["DOUDUO_IMGUP"] == "1" { Task { await DYWebApiProbe.uploadSmoke(bridge) } }
            if ProcessInfo.processInfo.environment["DOUDUO_LOGINPROBE"] == "1" { Task { await DYLoginProbe.run(bridge) } }
            #endif
            if ProcessInfo.processInfo.environment["DOUDUO_EXPORTTEST"] == "1" { Task { await DDFeatureProbe.exportHeadProbe(bridge) } }
            // 真机流量回归：DOUDUO_AUTOSWIPE=<条数>,<每条秒数> 自动翻页，测边下边播的起播 / 卡顿 / 实际下载量
            if let spec = ProcessInfo.processInfo.environment["DOUDUO_AUTOSWIPE"] {
                let parts = spec.split(separator: ",").compactMap { Double($0) }
                let count = Int(parts.first ?? 20), dwell = parts.count > 1 ? parts[1] : 4
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(6))
                    for n in 0..<count {
                        guard let id = currentID, let i = currentIndex, i + 1 < feed.items.count else {
                            try? await Task.sleep(for: .seconds(2)); continue
                        }
                        // 交替：短停（模拟刷走）/ 长停（模拟看完一部分）
                        let wait = n % 4 == 3 ? dwell * 4 : dwell
                        try? await Task.sleep(for: .seconds(wait))
                        advance(from: id, to: feed.items[i + 1].id)
                    }
                    DYLiveModel.log("DDAUTOSWIPE done n=\(count)")
                }
            }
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
            Task { myUser = try? await bridge.selfProfile() }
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
                feed.mergeUnifiedMedia()   // 统一媒体源：瓜果那一份并进来（去重 + 去掉放不出来的）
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
        // 开 App 时推荐没拉到（签名还没好 / 网络抖一下）：签名一就绪立刻补拉，之后每 2 秒检查一次（补拉本身 3 秒节流）
        .onReceive(bridge.$signReady) { ok in if ok { refillIfStuck(reason: "sign") } }
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in refillIfStuck(reason: "timer") }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            saveSession()
        }
        .onReceive(Timer.publish(every: 30, on: .main, in: .common).autoconnect()) { _ in
            let threads = DYThreadGuard.sample()
            let vlc = VLCPlayerCensus.snapshot
            DYLiveModel.log(String(format: "DDMEM 常驻=%.0fMB 缓存条数=%d 暖机=%d 发热=%d 电量模式=%d 线程=%d vlc建=%d vlc释放中=%d", DYMemoryProbe.footprintMB, DYVideoCache.limit, DYPreloader.ahead,
                                   ProcessInfo.processInfo.thermalState.rawValue, ProcessInfo.processInfo.isLowPowerModeEnabled ? 1 : 0,
                                   threads, vlc.created, vlc.releasing))
            // 保险：线程过多时收掉预热（预热播放器 + 直播预热），只留正在看的这条，免得一路堆到卡死
            if DYThreadGuard.pressured {
                DYLiveModel.log("DDTHREADGUARD threads=\(threads) ≥ \(DYThreadGuard.limit)：收掉预热")
                preloader.clear()
                DYFeedLiveWarm.shared.release(reason: "threads")
            }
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
    }

    /// 登录页 / 网页关掉后：重开签名页重新读登录态，再刷推荐，推荐流跟着账号走
    private func reloadAfterLogin() {
        DYLikeSyncCenter.shared.reset(reason: "reloadAfterLogin")
        live.reset()
        reloadRecommendationsAfterLogin()
        if tab == .live { Task { await live.load(bridge, reset: true) } }
    }

    var body: some View {
        loadedFeed
        .modifier(DYSearchPresentation(bridge: bridge, session: $searchSession, isSplit: $searchIsSplit,
                                      onOpen: { showComments = false }))
        .environment(\.dyOpenLiveRoom, { room in
            DYSearchSession.transition { searchSession = nil }
            enterFeedLive(room)
        })
        .ddOnChange(of: showComments) { _, shown in if shown { searchSession = nil } }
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
        .sheet(isPresented: $showFeatures) { NavigationStack { DYFeatureCenterScreen() } }
        .fullScreenCover(isPresented: $showMessages, onDismiss: { DDPlayback.shared.releaseCover(); messagesStartOnMine = false }) {
            // 信息 + 我的融合：点右侧栏「我的」在信息页里原地切换，返回键回到信息（不再跳到另一个全屏页）
            DYMessagesScreen(bridge: bridge, onClose: { showMessages = false },
                             mineContent: AnyView(DYMineScreen(bridge: bridge,
                                 onLogin: { reloadAfterLogin() },
                                 onAuthor: { a in showMessages = false; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { authorTarget = a.author } },
                                 embedded: true)),
                             startsOnMine: messagesStartOnMine,
                             onWeb: { u in
                showMessages = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { web = DYWebTarget(url: u) }
            })
            // 信息页盖着时外层视频必须停，切后台再回来也不许自己恢复
            .onAppear { DDPlayback.shared.pauseAll(reason: .cover) }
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
            if open {
                DYMessageOpenProbe.tapped()
                DDPlayback.shared.pauseAll(reason: .cover)   // 立即停声，不等视频页退场
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(350))   // 弹出动画走完再让视频页退场
                    if showMessages { messagesCovering = true }
                }
            } else {
                messagesCovering = false
                Task { await refreshNoticeUnread() }
            }
        }
        .modifier(DYDMBannerModifier(messagesVisible: showMessages, openMessages: { showMessages = true }))
        // 启动查新版本 / 刚升级完显示一次本次更新内容
        .modifier(DDReleaseNotesModifier())
        .onReceive(DYLikeSyncCenter.shared.$lastChange) { feed.applyExternalLikeChange($0) }
    }

    @ViewBuilder
    private var layoutRoot: some View {
        GeometryReader { geo in
            let wide = DYFeedOrientation.playAreaIsWide(geo)
            let panelW = sidePanelWidth(geo)
            // 右侧有评论栏时前摄落在评论栏上，顶栏不用再躲（默认模式的顶栏用）
            let nudge = panelW > 0 ? 0 : DYDuoMetrics.topBarLeftShift(geo)
            let barW: CGFloat? = panelW > 0 ? geo.size.width - panelW : nil
            flatArrangement(geo)
                .onAppear { topNudge = nudge; topBarWidth = barW }
                .ddOnChange(of: nudge) { _, n in topNudge = n }
                .ddOnChange(of: barW) { _, v in withAnimation(.snappy) { topBarWidth = v } }
                .onAppear { feed.screenWide = wide }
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
    }

    /// 半折叠按真实折痕切分（同直播 Layout A/B）。
    /// 拿不到折痕几何（旧系统 / DOUDUO_FOLD 模拟）时返回 nil，调用方回退到比例切分。
    private func foldPanes(_ geo: GeometryProxy) -> (video: CGRect, panel: CGRect, book: Bool)? {
        tab == .recommend ? DYDuoMetrics.videoCommentPanes(geo) : nil
    }

    /// 一套布局通吃所有状态，且**不换容器**（换容器会重建播放器 → 黑屏 / 重播）：
    /// - 平放/外屏：视频铺满；够宽时评论从右侧滑出（视频缩窄），窄屏走底部 sheet
    /// - 半折叠：视频自动缩到一多半，另一半常驻评论（宽>高→左右分；高>宽→上下分）
    /// 右侧评论栏宽度（没有右侧栏 = 0）；布局和顶栏共用同一算法
    private var commentItem: DYAweme? { tab == .follow ? followCommentItem : (current?.live == nil ? current : nil) }

    private var horizontalCommentStatus: Bool {
        (bookFoldComments || (duoLandscapeWindow && showComments))
            && !showSearch && authorTarget == nil && tab != .live && commentItem != nil
    }
    private var hidesCommentStatus: Bool {
        (hingeClosed || stacksLandscapeComments) && showComments && !showSearch
            && authorTarget == nil && tab != .live && commentItem != nil
    }
    /// 评论打开 → 顶栏、右侧栏、模块圆钮、视频上的按钮全部收起，评论在最顶层
    /// 评论打开或半折常驻 → 菜单和视频上的按钮全部收起，评论在最顶层（与经典 hidesVideoChrome 同口径）
    private var commentsOpen: Bool {
        !showSearch && tab != .live && commentItem != nil && (showComments || residentComments)
    }

    private func sidePanelWidth(_ geo: GeometryProxy) -> CGFloat {
        let resident = DYCommentPaneMetrics(geo, isPresented: false, allowsResident: !showSearch && tab != .live)
        return resident.showsPane && resident.sideBySide ? geo.size.width - resident.videoSize.width : 0
    }

    private func flatArrangement(_ geo: GeometryProxy) -> some View {
        // 评论排布四种界面同一份：DYCommentStage（搬自经典）
        DYCommentStage(geo: geo, bridge: bridge, aweme: commentItem, showComments: $showComments,
                       showSearch: showSearch, isLive: tab == .live,
                       stacksLandscapeComments: stacksLandscapeComments,
                       hidesCommentStatus: hidesCommentStatus, horizontalCommentStatus: horizontalCommentStatus,
                       onPage: tab == .recommend ? { pageBy($0) } : nil,
                       onLiveTap: tab == .recommend ? current?.live.map { l in { enterFeedLive(l.room) } } : nil,
                       feed: { feedArea },
                       onLayout: { resident, bookFold in
                           residentComments = resident
                           bookFoldComments = bookFold
                       })
    }

    /// 点页签只切页，不再顺手刷新（点顶部会误触成「刷新视频」）。
    /// 要换一批推荐走「更多 → 刷新推荐」。
    private func selectTab(_ target: DYTab) {
        DYLiveModel.log("DDTAB select target=\(target) from=\(tab) screen=upstream")
        guard tab != target else { return }
        if target != .live {
            queuedLiveAction = nil
            liveModuleRequest = nil
        }
        tab = target
    }

    @ViewBuilder
    private var feedArea: some View {
        ZStack(alignment: .top) {
            if tab == .live {
                DYLiveFeed(bridge: bridge, model: live, onWeb: { u in web = DYWebTarget(url: u) }, active: web == nil && !overlayOpen,
                           topChrome: chromeMode.usesRail ? .zero : topChrome, screenInsets: insets,
                           moduleRequest: liveModuleRequest, classicPreviewChrome: !chromeMode.usesRail,
                           // 简洁 / 极简：直播分类还没进房时右滑回推荐。
                           // 默认模式走频道分页自己的横滑，这里不重复接管。
                           onChannelDragEnd: { dx, _, _, _ in
                               guard !live.entered, dx > 70 else { return }
                               DYLiveModel.log("DDLIVE swipe-back dx=\(Int(dx))")
                               selectTab(.recommend)
                           })
            } else if tab == .mango {
                DYMangoTab()
                    .environment(\.dyMangoActive, tab == .mango && web == nil && !overlayOpen)
            } else if tab == .follow {
                DYFollowFeed(bridge: bridge, insets: insets, active: tab == .follow && web == nil && !overlayOpen,
                             onAuthor: { a in authorTarget = a.author },
                             onLogin: { showAppLogin = true },
                             onToast: { showToast($0) }, onComments: { item in
                                 followCommentItem = item; showComments = true
                             })
            } else {
                recommendArea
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
            // INS 风格底部标签：推荐 / 信息 / 我。原先这三个入口挤在顶栏那一行，
            // 顶栏又压在系统状态栏上（用户反馈：App 顶栏和系统顶栏重叠）。
            // 挪到下面后，顶栏只剩内容本身，重叠问题从结构上消失。
            if tab != .live, !commentsOpen, !immersiveOn, web == nil, !overlayOpen {
                DYBottomTabBar(selected: .recommend, unread: DYBadges.count(noticeUnread)) { root in
                    switch root {
                    case .recommend:
                        break
                    case .messages:
                        messagesStartOnMine = false
                        showMessages = true
                    case .mine:
                        messagesStartOnMine = true
                        showMessages = true
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        // 顶栏要压在系统状态栏那一行，所以整块忽略顶部安全区；
        // 外屏左右有侧边控制区，安全区会把顶栏整行往左挤，所以水平方向也忽略（视频本来就铺满）
        .ignoresSafeArea(edges: [.top, .horizontal])
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { insets = geo.safeAreaInsets
                    }
                    .ddOnChange(of: geo.safeAreaInsets) { _, v in insets = v }
            }
        }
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
        // 沉浸模式同时藏时间 / 信号（根视图按 DDStatusBarPolicy 藏）
        .ddOnChange(of: immersiveOn, initial: true) { _, on in DDStatusBarPolicy.shared.immersive = on }
        .onDisappear { DDStatusBarPolicy.shared.immersive = false }
        .fullScreenCover(isPresented: $showMine, onDismiss: { DDPlayback.shared.releaseCover() }) {
            DYMineScreen(bridge: bridge,
                         onLogin: { reloadAfterLogin() },
                         onAuthor: { a in authorTarget = a.author })
                .onAppear { DDPlayback.shared.pauseAll(reason: .cover) }
        }
        .sheet(item: $authorTarget) { a in
            NavigationStack {
                DYAuthorScreen(bridge: bridge, author: a, onWeb: { u in web = DYWebTarget(url: u) })
            }
                .presentationDetents([.medium, .large])
                .ddPresentationBackground(Color.ddBackground)
        }

    }

    /// 顶部一排：左菜单，中间 关注/推荐/直播，右边 搜索 / 我的
    /// 顶栏：只留「关注 / 推荐 / 直播」三个纯文字页签，不用胶囊，与状态栏时间/信号同一行。
    /// 自适应仅收紧间距；消息与头像入口始终保留最小触摸区。
    private var topBar: some View {
        // 页签与「信息 / 我」已经挪到底部标签栏（见 feedArea），顶栏不再画东西。
        // 这样既解决「App 顶栏压住系统状态栏」，也给视频让出整块画面。
        // ⛔ 别把内容加回来：feat/ins-tabs 之后这里是空位，只用于量 topChrome。
        Color.clear.frame(height: 0)
    }

    private func topBarRow(spacing: CGFloat, hPad: CGFloat) -> some View {
        // 触摸区左右各扩 hPad、上下各扩 14（图标与字号不动）
        HStack(spacing: spacing) {
            ForEach(DYTab.visibleChannels, id: \.self) { t in
                Button { tapChannel(t, switchTab: selectTab) } label: {
                    VStack(spacing: 3) {
                        Text(t.title)
                            .font(.headline.weight(tab == t ? .bold : .medium))
                            .foregroundStyle(theme.media.onMedia.color(for: scheme).opacity(tab == t ? 1 : 0.62))
                            .lineLimit(1).fixedSize()
                        Capsule()
                            .fill(theme.media.onMedia.color(for: scheme))
                            .frame(width: 16, height: 3)
                            .opacity(tab == t ? 1 : 0)
                    }
                    // 文字本身小，撑开触摸区，避免点不中/误判成下拉
                    .padding(.horizontal, hPad)
                    .padding(.vertical, 14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("douyin.channel.\(t.accessibilitySlug)")
                .accessibilityValue(t == .recommend && refreshing ? "正在刷新" : tab == t ? "已选择" : "")
            }
            // 「信息」：带字的入口，跟 tab 同款字体；未读红点独立显示
            Button { showMessages = true } label: {
                // 跟左边页签同一结构（文字 + 3pt 下划线位，这里不显示）：页签文字被下划线顶高了 3pt，
                // 「信息」只有文字就会比「直播」低一截
                VStack(spacing: 3) {
                    Text("信息")
                        .font(.headline.weight(.medium))
                        .foregroundStyle(theme.media.onMedia.color(for: scheme).opacity(0.62))
                        .lineLimit(1).fixedSize()
                    Capsule().frame(width: 16, height: 3).opacity(0)
                }
                .padding(.horizontal, hPad)
                .padding(.vertical, 14)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .overlay(alignment: .topTrailing) {
                    if DYBadges.count(noticeUnread) > 0 {
                        Circle().fill(theme.status.danger.color(for: scheme))
                            .frame(width: 7, height: 7)
                            .offset(x: -(hPad - 2), y: 10)
                            .allowsHitTesting(false)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("信息")
            .accessibilityIdentifier("douyin.messages.top")

            // 「我的」：独立按钮（不属于 tab 切换）
            Button { showMine = true } label: {
                HStack(spacing: 5) {
                    CachedAsyncImage(url: myUser?.avatar.flatMap(URL.init(string:))) { img in
                        img.resizable().scaledToFill()
                    } placeholder: {
                        Image(systemName: "person.crop.circle")
                            .font(.system(size: 19))
                            .foregroundStyle(theme.media.onMedia.color(for: scheme).opacity(0.62))
                    }
                    .frame(width: 22, height: 22)
                    .clipShape(Circle())
                }
                .padding(.horizontal, max(hPad - 2, 4))
                .padding(.vertical, 12)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("我的")
            .accessibilityIdentifier("douyin.mine.top")
        }
        .fixedSize()
    }

    /// The selector and current video actions share the same outer-column geometry.
    /// Empty and live pages reserve the same slots, so changing modules never moves the selector.
    private func rootActionRail(_ entry: DYFeedRailEntry?, selector: Bool) -> some View {
        // 横屏矮屏时按钮胶囊的行高、行距已收紧（见 DYRailCapsule），占位高度跟着算
        let short = vSize == .compact
        let groupHeight = 3 * CGFloat(short ? 46 : 50) + 44 + 3 * (short ? 4 : theme.media.actionItemSpacing) + (short ? 12 : 16)
        let railHeight = 50 + theme.media.actionGroupSpacing + groupHeight + theme.media.actionGroupSpacing + 50
        return DYAdaptiveActionRail { edge in
            // Read the current container's inset before expanding into the outer column.
            // A size class does not describe the width of the system's vertical bar.
            GeometryReader { safeGeometry in
                let columnInset = edge == .leading ? safeGeometry.safeAreaInsets.leading : safeGeometry.safeAreaInsets.trailing
                // Preserve the theme's optical inset so the circles align with system status glyphs.
                let outerPadding = columnInset > 0 ? max(0, (columnInset - 54) / 2 + theme.media.expandedRailOpticalInset) : 12
                GeometryReader { geometry in
                    let railX = edge == .leading ? outerPadding : geometry.size.width - outerPadding - 54
                    let railFrame = CGRect(x: railX, y: geometry.size.height - 92 - railHeight, width: 54, height: railHeight)
                    let cameraDrop: CGFloat = {
                        guard short, #available(iOS 27.1, *) else { return 0 }
                        #if NEOX_DUO_APIS
                        return DYReservedNudge.mirroredBottomDrop(
                            geometry, rail: railFrame,
                            screenSpan: -safeGeometry.safeAreaInsets.top...(geometry.size.height + safeGeometry.safeAreaInsets.bottom),
                            maxDrop: 92)
                        #else
                        return 0
                        #endif
                    }()
                    // 长按加速时整列淡出（入口 + 按钮 + 进度环），和默认模式一致（issue #4）
                    DDBoostFade {
                        VStack(spacing: theme.media.actionGroupSpacing) {
                            if selector {
                                moduleMenu(edge: edge)
                                    .opacity(immersiveOn ? 0 : 1)
                                    .allowsHitTesting(!immersiveOn)
                                    .accessibilityHidden(immersiveOn)
                            } else {
                                Color.clear.frame(height: 50).allowsHitTesting(false)
                            }
                            if let entry {
                                entry.actions.id("\(entry.tab)-\(entry.id)")
                            }
                        }
                    }
                    .frame(width: 54, height: railHeight, alignment: .top)
                    .modifier(DYRailReservedNudge(railEdge: edge, verticalSpace: (-max(0, geometry.size.height - railHeight - 92))...92))
                    .offset(y: cameraDrop)
                    .padding(.horizontal, outerPadding)
                    .padding(.bottom, 92)
                    .frame(maxWidth: .infinity, maxHeight: .infinity,
                           alignment: edge == .leading ? .bottomLeading : .bottomTrailing)
                }
                // Only the rail extends into the system column; reserved-region avoidance remains active.
                .ignoresSafeArea(edges: .horizontal)
            }
            // 菜单栏不参与键盘避让：输入弹幕/回复评论只抬输入区，不能把整列顶上去或向左挤。
            // 仅忽略 keyboard，保留 container 安全区和分屏窗格，避免破坏信号栏对齐。
            .ignoresSafeArea(.keyboard)
        }
        .modifier(DYRailInputLock())
    }

    /// 极简模式：视频进度画成包住圆形入口的外圈。从 12 点方向顺时针走；拖动进度时变粗变亮。
    /// 进度每 0.25 秒更新一次：只让这颗小视图订阅 DDRailProgress，别挂在根视图上（否则整屏跟着重算，1.3.13 卡顿主因）。
    private var railProgressRing: some View {
        DDRailProgressRing(show: chromeMode.usesRail && tab != .live,
                           fg: theme.media.onMedia.color(for: scheme))
    }

    /// 圆形模块入口（简洁 / 极简共用）。
    /// 系统 Menu 在长按时也会弹出菜单，没法做到「长按只看作者标题、不弹菜单」，所以统一自己处理：
    /// 单击（按下不满 0.35 秒）弹菜单，长按（满 0.35 秒）显示作者标题，松手消失，不弹菜单。
    @ViewBuilder
    private func moduleMenu(edge: HorizontalEdge, opensUpward: Bool = false) -> some View {
        minimalModuleButton(edge: edge, opensUpward: opensUpward)
    }

    private var liveChannelActions: some View {
        let fg = theme.media.onMedia.color(for: scheme)
        return DYRailColumn(slots: [
            DYRailSlot(id: "douyin.live.rail.recommend", icon: DYTab.recommend.symbol, text: "推荐", tint: fg, label: "推荐") {
                tapChannel(.recommend, switchTab: selectTab)
            },
            DYRailSlot(id: "douyin.live.rail.follow", icon: "person.2", text: "关注", tint: fg, label: "关注", iconScale: 0.78) {
                queueLiveModule(.followedLive)
            },
            DYRailSlot(id: "douyin.live.rail.discover", icon: "square.grid.2x2", text: "发现", tint: fg, label: "发现") {
                queueLiveModule(.discover)
            },
            DYRailSlot.fit(fill: live.fillScreen, tint: fg, id: "douyin.live.rail.fill") {
                withAnimation(.easeInOut(duration: 0.2)) { live.fillScreen.toggle() }
            },
        ], tint: fg, moreID: "douyin.live.rail.more") {
            Button("搜索", systemImage: "magnifyingglass") { openSearch() }
            Toggle("静音", systemImage: "speaker.slash", isOn: $live.muted)
            Button("重新连接", systemImage: "arrow.clockwise") { live.retry() }
            DYSettingsButton()
        }
    }

    /// 布局 A：同一颗模块圆钮改到下窗格右下。清空层不接点击，只有圆钮自己可点。
    private var layoutAModuleButton: some View {
        let place = DYLiveLayoutToggle.layoutAModuleFrame(
            interaction: layoutAModuleAnchor.pane,
            button: CGSize(width: 54, height: DDRailMetrics.entryDiameter),
            compact: layoutAModuleAnchor.compact,
            safeBottom: layoutAModuleAnchor.safeBottom,
            safeTrailing: layoutAModuleAnchor.safeTrailing)
        return ZStack {
            Color.clear.allowsHitTesting(false)
            moduleMenu(edge: .trailing, opensUpward: true)
                .position(x: place.midX - feedHost.minX, y: place.midY - feedHost.minY)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var moduleCircleLabel: some View {
        let ringOn = chromeMode.usesRail && tab != .live
        let glass: CGFloat = ringOn ? DDRailMetrics.entryDiameter - 8 : DDRailMetrics.entryDiameter
        return ZStack {
            Image(systemName: tab.symbol)
                .font(.system(size: theme.media.moduleGlyphSize, weight: .regular, design: .rounded))
                .foregroundStyle(theme.media.onMedia.color(for: scheme))
                .frame(width: glass, height: glass)
                .contentShape(Circle())
                .ddMediaGlassCircle()
            railProgressRing
        }
        // 占位固定：入口总高 50 + 下方间距，让入口到胶囊的距离和「胶囊到更多」一致（见 DDRailMetrics）
        .frame(width: DDRailMetrics.entryDiameter, height: DDRailMetrics.entryDiameter)
        .frame(width: 54)
    }

    /// 入口按钮：
    /// - 一按下就显示作者标题（不用等），抬手后消失；
    /// - 按下不满 0.35 秒就抬手 = 单击，弹出菜单，菜单打开期间标题保持显示，菜单收起后才消失；
    /// - 按满 0.35 秒 = 长按，只看标题，不弹菜单。
    @State private var minimalMenuOpen = false
    @State private var queuedLiveAction: DYLiveModuleRequest.Action?
    @State private var liveModuleRequest: DYLiveModuleRequest?

    private func queueLiveModule(_ action: DYLiveModuleRequest.Action) {
        queuedLiveAction = action
        // 菜单行先无动画收起、下一轮才跑动作（fc4acc7）：收起时的 onChange 已经跑过了，
        if !minimalMenuOpen { publishQueuedLiveModule() }
    }

    private func publishQueuedLiveModule() {
        guard let action = queuedLiveAction else { return }
        queuedLiveAction = nil
        let token = (liveModuleRequest?.token ?? 0) + 1
        DYLiveModel.log("DDLIVEMODULE publish \(action) token=\(token) menuOpen=\(minimalMenuOpen)")
        liveModuleRequest = DYLiveModuleRequest(token: token, action: action)
    }

    private func minimalModuleButton(edge: HorizontalEdge, opensUpward: Bool = false) -> some View {
        moduleCircleLabel
            .contentShape(Circle())
            .modifier(DDPressHold(
                // 圆形入口的长按只用来看作者标题（极简模式），不加速——这是原设计，别再接加速。
                threshold: 0.35,
                onPressChanged: { pressing in
                    guard chromeMode.hidesInfo else { return }
                    // 抬手时若是单击，菜单会随后打开，标题由菜单状态接管，这里不先关
                    // 松手后作者区多留几秒，好让用户接着点作者 / 关注
                    if pressing { withAnimation(.easeOut(duration: 0.1)) { peek.show() } }
                    else if !minimalMenuOpen { peek.hide() }
                },
                onTap: {
                    DYLiveModel.log("DDTAB module-open")
                    minimalMenuOpen = true
                    if chromeMode.hidesInfo { peek.show() }
                }))
            .popover(isPresented: $minimalMenuOpen,
                     attachmentAnchor: .point(opensUpward ? .top : (edge == .trailing ? .leading : .trailing)),
                     arrowEdge: opensUpward ? .bottom : (edge == .trailing ? .trailing : .leading)) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(DYTab.visibleChannels, id: \.self) { target in
                        minimalMenuRow(target == .recommend && tab == .recommend ? "刷新推荐" : target.title,
                                       target == .recommend && tab == .recommend ? "arrow.clockwise" : target.symbol,
                                       selected: tab == target, id: "douyin.module.item.\(target)") {
                            tapChannel(target, switchTab: selectTab)
                        }
                    }
                    if tab == .live {
                        Divider().padding(.vertical, 4)
                        minimalMenuRow("我的关注", "person.2", id: "douyin.module.live.follow") {
                            queueLiveModule(.followedLive)
                        }
                        minimalMenuRow("发现更多", "square.grid.2x2", id: "douyin.module.live.discover") {
                            queueLiveModule(.discover)
                        }
                    }
                    Divider().padding(.vertical, 4)
                    minimalMenuRow("搜索", "magnifyingglass", id: "douyin.module.search") { openSearch() }
                    // 「我的」照旧进我的页（同一页的两个分栏）
                    minimalMenuRow("功能中心", "switch.2", id: "douyin.module.features") { showFeatures = true }
                    minimalMenuRow("信息", "bubble.left.and.bubble.right", badge: DYBadges.count(noticeUnread) > 0, id: "douyin.module.messages") {
                        messagesStartOnMine = false; showMessages = true
                    }
                    minimalMenuRow("我的", "person.crop.circle", id: "douyin.module.mine") {
                        messagesStartOnMine = true; showMessages = true
                    }
                }
                .padding(.vertical, 8)
                .frame(minWidth: 170)
                .ddPresentationCompactAdaptationPopover()
            }
            .ddOnChange(of: minimalMenuOpen) { _, open in
                // 菜单开着时点作者，这一下会先被系统拿去关菜单；作者区不能跟着立刻消失，
                // 否则第二下落到视频上变成暂停/播放，「要双击还不一定行」
                if !open, chromeMode.hidesInfo { peek.hide() }
                if !open { publishQueuedLiveModule() }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("切换模块，当前\(tab.title)")
            .accessibilityIdentifier("douyin.module.menu")
            .accessibilityAction { minimalMenuOpen = true }
    }

    private func minimalMenuRow(_ title: String, _ symbol: String, selected: Bool = false, badge: Bool = false, id: String, action: @escaping () -> Void) -> some View {
        Button {
            // 实测点「消息」到信息页开始弹出要 ~600ms，且主线程不卡（无 DDLONGFRAME）：
            // 是系统要等这个弹出菜单的收起动画放完，才肯弹下一个全屏页。
            // 菜单直接无动画收起，下一轮再打开目标页（目标页自己的弹出动画照常）。
            var t = Transaction()
            t.disablesAnimations = true
            peek.hideNow()   // 选了菜单项就是要去别处，作者区不用多留
            withTransaction(t) { minimalMenuOpen = false }
            DYLiveModel.log("DDTAB menu-row \(id)")
            DispatchQueue.main.async { action() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: 22)
                Text(title)
                if badge {
                    Circle().fill(theme.status.danger.color(for: scheme))
                        .frame(width: 8, height: 8)
                        .accessibilityIdentifier("douyin.module.messages.badge")
                }
                Spacer(minLength: 12)
                if selected { Image(systemName: "checkmark") }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private var recommendArea: some View {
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
                            userScrolling: $userScrolling, scrollEndTask: $scrollEndTask) { item, isCurrentItem in
                    if let live = item.live {
                        DYFeedLivePage(item: item, live: live,
                                       isCurrent: isCurrentItem && web == nil && tab == .recommend && !overlayOpen && !showSettings,
                                       insets: insets, onEnter: { enterFeedLive($0) },
                                       onEnded: { dropEndedLive(item.id) })
                    } else {
                        page(for: item, isCurrentItem: isCurrentItem)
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
    private func page(for item: DYAweme, isCurrentItem: Bool) -> some View {
        let extras = AnyView(moreExtrasMenu(item))
        let active = isCurrentItem && web == nil && tab == .recommend && !overlayOpen && !showSettings
        return DYVideoPage(item: item,
                           isCurrent: active,
                           insets: insets,
                           resume: resume[item.id],
                           liked: feed.liked.contains(item.id),
                           collected: feed.collected.contains(item.id),
                           onLike: { toggleLike(item.id, force: nil) },
                           onCollect: { toggleCollect(item.id) },
                           onDoubleTap: { toggleLike(item.id, force: true) },
                           onComments: { withAnimation(.snappy) { showComments.toggle() } },
                           onSearch: { openSearch() },
                           onAuthor: { authorTarget = item.author },
                           onSavePosition: { resume[item.id] = $0; saveSession() },
                           preloader: preloader,
                           bridge: bridge,
                           onToast: { showToast($0) },
                           onDislike: { dislike(item.id) },
                           moreExtras: extras,
                           onEnded: { playNext(after: item.id) })
            .environment(\.dyOfflineVideoPlayback, offlinePlaybackContext(for: item))
    }

    private func rateTitle(_ r: Double) -> String { r == 1 ? "正常速度" : String(format: "%g 倍速", r) }

    /// 「更多」最后一节：设置（点进完整设置页）。刷新推荐 / 弹幕 / 界面都在设置页里。
    @ViewBuilder
    private func moreExtrasMenu(_ item: DYAweme) -> some View {
        Section { DYSettingsButton() }
    }

}
