import SwiftUI
import UIKit
import Combine
import AVFoundation
import NeoxCore


struct DYLiveFeed: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var hSize
    let bridge: DouyinBridge
    @ObservedObject var model: DYLiveModel
    let onWeb: (URL) -> Void
    var active = true
    /// 顶栏在 `douduo.feed` 坐标里的框。位置仍由顶栏自己决定，这里只用来把按钮放到它下面。
    var topChrome: CGRect = .zero
    var screenInsets: EdgeInsets = .init()
    var moduleRequest: DYLiveModuleRequest? = nil
    /// 默认模式保留左上角「发现更多 / 正在直播」。简洁和极简只从模块菜单进入。
    var classicPreviewChrome: Bool = true
    var onChannelDrag: ((CGFloat, CGFloat) -> Void)? = nil
    var onChannelDragEnd: ((CGFloat, CGFloat, CGFloat, Bool) -> Void)? = nil
    @StateObject private var chat = DYLiveChat()
    @State private var draft = ""
    @State private var sending = false
    /// 输入框还没连上时先排队的文字：连通后自动发出去，不用让用户干等 15 秒再打一遍
    @State private var queuedSend: String?
    /// 表情面板（跟官网直播间输入框的「小表情」一样：点一下把 [名称] 插进输入框）
    @State private var emojiOpen = false
    @State private var sendError: String?
    @State private var showCategories = false
    @State private var showFollowLive = false
    /// 直播间里点了主播：打开原生主播主页
    @State private var liveAuthor: DYAweme.Author?
    /// 「发现更多」只放分类。关注开播走旁边的「关注直播」。
    @State private var showDiscover = false
    /// 关注主播头像条：默认收起，只显示「N 位正在直播」胶囊；点胶囊展开，选了主播或离开直播页就收起。
    @State private var followStripExpanded = false
    @State private var appliedModuleToken = 0
    @State private var selectedCategory = "featured"
    @State private var categoryHint: String?
    @State private var followPick = DYFollowSelection()
    @State private var scrollID: String?
    @State private var userScrolling = false
    @State private var gestureStartID: String?
    @State private var scrollEndTask: Task<Void, Never>?
    @FocusState private var inputFocused: Bool
    /// 键盘盖住当前视口底部的高度。分页本身忽略键盘安全区，只用这个值把评论栏抬上去。
    @State private var keyboardOverlap: CGFloat = 0
    @State private var viewportMinY: CGFloat = 0
    @State private var viewportMaxY: CGFloat = 0
    @AppStorage("douyin_danmaku_v1") private var danmakuOn = true
    @AppStorage(DYVideoAmbient.key) private var ambientLevel = DYVideoAmbient.defaultLevel
    @Environment(\.dyHingeClosed) private var hingeClosedRoot
    /// 系统只通过 onHingeChange 给出开合。没收到回调前保持不支持，继续整屏。
    @State private var hingeStatus: DYLiveHingeStatus = .unsupported
    @State private var layoutMemory = DYLiveAdaptiveMemory.empty
    /// 半折叠时仍可手动回到原来的整屏。只在同一种分屏仍然成立时保留。
    @State private var forceImmersive = false
    /// 内屏完全展开时，用户在「更多」里手动分屏（不需要半折叠）。
    @State private var manualSplit = false
    @State private var immersiveAnchor: DYLiveAdaptiveLayout = .existing
    private var foreground: Color { theme.media.onMedia.color(for: scheme) }
    private var currentRoom: DYLiveRoom? { model.rooms.first { $0.id == model.currentID } }
    private var chatRoom: String? {
        guard model.entered, danmakuOn, let rid = currentRoom?.webRid, !rid.isEmpty else { return nil }
        return rid
    }
    /// 评论网页要加载的房间。进房立刻加载；预览阶段视频出画后再预热当前这一间，进房时评论区已经连上。
    private var chatTarget: String? {
        guard active, danmakuOn, !model.browsing, let rid = currentRoom?.webRid, !rid.isEmpty else { return nil }
        if model.entered { return rid }
        return model.ready ? rid : nil
    }
    /// 键盘弹出期间锁住换台。收起后再接受竖滑。
    private var keyboardLocksPaging: Bool { inputFocused || keyboardOverlap > 1 }

    var body: some View {
        GeometryReader { geo in
            let viewport = geo.frame(in: .global)
            let layout = resolvedLayout(in: geo)
            let shown = layout.shown
            let placement = layoutTogglePlacement(stable: layout.stable.decision, in: geo)
            // 整屏仍按竖屏铺满。只有桌面模式把横屏画面放到状态栏下面，并贴住上窗格底边。
            // 铺满完全听按钮的：开着就铺满，方向不同（横屏放竖屏 / 竖屏放横屏）由 DYVideoFit.vlcScale 自己不铺
            let fillWidth = model.fillScreen
            let videoFrame = shown.layout == .layoutA
                ? DYLiveLayoutAVideo.frame(
                    in: shown.video,
                    aspect: DYLiveLayoutAVideo.aspect(of: model.playbackVideoSize),
                    safeTop: inset(geo.safeAreaInsets.top, screenInsets.top))
                : shown.video
            ZStack {
                (shown.layout == .existing && model.rooms.isEmpty ? Color.ddBackground : Color.black)
                if shown.layout == .existing, ambientLevel > 0 {
                    DYLiveAmbientBackdrop(controller: model.vlc, active: active && model.currentID != nil,
                                          dim: DYVideoAmbient.dim, fillWidth: fillWidth)
                        .frame(width: videoFrame.width, height: videoFrame.height)
                        .position(x: videoFrame.midX, y: videoFrame.midY)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("live.ambient")
                }
                DYLiveVideoHost(controller: model.vlc, view: model.videoView, fillWidth: fillWidth,
                                letterbox: shown.layout == .existing ? (ambientLevel > 0 ? .clear : .black) : .black)
                    .frame(width: videoFrame.width, height: videoFrame.height)
                    .position(x: videoFrame.midX + DYDuoMetrics.closedPortraitVideoOffset(
                                  viewport: videoFrame.size,
                                  videoAspect: model.playbackVideoSize.height > 1
                                      ? model.playbackVideoSize.width / model.playbackVideoSize.height : 0,
                                  fills: fillWidth, isDuo: DYDuoMetrics.isDuoHardware, isClosed: hingeClosedRoot),
                              y: videoFrame.midY)
                    .allowsHitTesting(false)
                    .opacity(currentRoom?.isAudioOnly == true ? 0 : 1)
                if model.rooms.isEmpty { emptyState }
                else {
                    pages(video: shown.video, interaction: shown.interaction,
                          ambientAxis: DYLiveAmbientTreatment.axis(for: shown.layout),
                          paneWidth: geo.size.width,
                          splitRole: menuSplitRole(placement.role),
                          splitAction: {
                              if canManualSplit { withAnimation(.easeInOut(duration: 0.2)) { manualSplit.toggle() } }
                              else { performSplitToggle(role: placement.role, eligible: layout.stable.decision.layout) }
                          })
                }
                if !model.entered, classicPreviewChrome || showDiscover || followStripExpanded {
                    let chrome = previewChrome(in: geo, pane: shown.interaction)
                    VStack(alignment: .leading, spacing: 0) {
                        if classicPreviewChrome {
                            discoverBar
                                .padding(.trailing, chrome.trailing)
                        } else if followStripExpanded {
                            // 关闭键只占发现按钮那一行的高度，头像条才和经典模式展开后对齐。
                            railFollowDismiss
                                .padding(.trailing, chrome.trailing)
                        }
                        if followStripExpanded, (!classicPreviewChrome || !model.followLive.isEmpty) {
                            Group {
                                if model.followLive.isEmpty {
                                    railFollowNote
                                } else {
                                    followStrip(scrollTail: chrome.stripTail)
                                }
                            }
                            .padding(.top, 10)
                            .padding(.trailing, chrome.stripTrailing)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                        if showDiscover {
                            discoverPanel
                                .padding(.trailing, chrome.trailing)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    .padding(.leading, chrome.leading)
                    .padding(.top, chrome.top)
                    .frame(width: shown.interaction.width, height: shown.interaction.height, alignment: .topLeading)
                    .position(x: shown.interaction.midX, y: shown.interaction.midY)
                    .animation(.easeInOut(duration: 0.2), value: showDiscover)
                    .animation(.easeInOut(duration: 0.2), value: followStripExpanded)
                }
                if placement.role != .hidden {
                    layoutToggle(placement, eligible: layout.stable.decision.layout)
                }
                #if DEBUG
                VStack {
                    Text(model.currentID ?? "-").accessibilityIdentifier("live.currentID")
                    Text(String(format: "%.1f", model.vlc.current)).accessibilityIdentifier("live.time")
                    Text(model.ready ? "1" : "0").accessibilityIdentifier("live.status")
                    Text("\(model.zone?.id ?? "featured")|\(model.rooms.count)|\(model.loading ? "loading" : "loaded")")
                        .accessibilityIdentifier("live.source")
                }.font(.caption2).opacity(0.01).allowsHitTesting(false)
                #endif
            }
            .preference(key: DYLiveModuleAnchorKey.self, value: liveModuleAnchor(in: geo, shown: shown))
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .onAppear { syncViewport(minY: viewport.minY, maxY: viewport.maxY) }
            .ddOnChange(of: viewport) { _, frame in syncViewport(minY: frame.minY, maxY: frame.maxY) }
            .ddOnChange(of: layout.stable) { _, memory in layoutMemory = memory }
            .ddOnChange(of: layout.stable.decision.layout) { _, kind in
                if !DYLiveLayoutToggle.manualApplies(active: forceImmersive, anchored: immersiveAnchor, eligible: kind) {
                    forceImmersive = false
                }
            }
        }
        // 进直播间：隐藏时间 / 信号（官方同款，横屏时它们会盖住右上角的在线人数）；预览时照常显示。
        // 直播页嵌在分页容器里，statusBarHidden 挂这里传不到窗口，改由根视图按 DDStatusBarPolicy 藏
        .ddOnChange(of: active && model.entered, initial: true) { _, hide in DDStatusBarPolicy.shared.liveRoom = hide }
        .onDisappear { DDStatusBarPolicy.shared.liveRoom = false }
        .onLiveHingeChange { status in
            hingeStatus = status
            if status == .closed || status == .partiallyOpen { manualSplit = false }
        }
        // 分页与 drawable 共用整屏视口。键盘安全区不能把这一屏缩短，否则上一间封面会从顶上露出来。
        .ignoresSafeArea(.container, edges: .bottom)
        .ignoresSafeArea(.keyboard)
        .background(DYLiveChatHost(chat: chat).frame(width: 1, height: 1).allowsHitTesting(false))
        .onAppear {
            guard active else { return }
            model.activate()
            if model.isFollowedCatalog, currentRoom?.liveStreams.isEmpty == true { model.playbackError = nil }
        }
        .ddOnChange(of: active) { _, value in
            if value {
                followStripExpanded = false
                model.activate()
                presentCurrentRoom()
            } else {
                dismissPreviewOverlays()
                model.deactivate()
            }
        }
        .task {
            // 列表旧了就刷新——但人还在直播间里（比如去官网送礼物回来）时不能刷，不然会被甩回第一间
            if model.rooms.isEmpty || (Date().timeIntervalSince(model.fetchedAt) > 60 && !model.entered) {
                await model.load(bridge, reset: true)
            }
            scrollID = model.currentID
            presentCurrentRoom()
            model.warmNeighbors()
            // 并发拉取关注主播，不占用首播带宽也不阻塞起播
            Task { await model.loadFollowLive(bridge) }
            // 弹幕里的 [表情] 要换成官方表情图（跟评论区同一套，已加载过不会重复拉）
            Task { await DYEmojiStore.shared.load(bridge: bridge) }
        }
        .ddOnChange(of: model.currentID) { _, id in
            if let id, scrollID != id { scrollID = id }
            draft = ""; sendError = nil; inputFocused = false; queuedSend = nil
            presentCurrentRoom()
            model.warmNeighbors()
            if !model.isFollowedVisit, !model.isFollowedCatalog, let id, let i = model.rooms.firstIndex(where: { $0.id == id }), i >= model.rooms.count - 3 {
                Task { await model.load(bridge) }
            }
        }
        .task(id: chatTarget) {
            guard let id = chatTarget else {
                // 离开直播页或关闭弹幕才断开；退出房间回到预览时保留，下次进同一间不用重连。
                if !active || !danmakuOn { chat.close() }
                return
            }
            if chat.loadedRoom == id { return }
            // 预览预热：官网页面渲染输入框要十几秒，停留 0.7 秒没翻走就先开起来，
            // 但快速上下翻台不会每间都开一次评论网页。
            if !model.entered {
                do { try await Task.sleep(for: .milliseconds(700)) } catch { return }
                guard !Task.isCancelled, id == chatTarget else { return }
            }
            chat.open(id)
        }
        .ddOnChange(of: chat.composer) { _, state in
            switch state {
            case .ready:
                // 排队的那句话：连通后自动发出，用户不用重新打字
                guard let queued = queuedSend else { return }
                queuedSend = nil
                if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft = queued }
                sendComment()
            case .loginRequired:
                if queuedSend != nil { queuedSend = nil; sendError = "直播发言需要先登录" }
            case .loading, .unavailable:
                break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            // 从网页版登录回来：隐藏页还停在登录墙，重载一次才会渲染输入框
            if chat.composer == .loginRequired { chat.refresh() }
        }
        .ddOnChange(of: model.entered) { _, entered in
            if entered { dismissPreviewOverlays() }
            else {
                inputFocused = false; draft = ""; sendError = nil
                if model.isFollowedCatalog, currentRoom?.liveStreams.isEmpty == true { presentCurrentRoom() }
            }
        }
        .ddOnChange(of: model.catalogResolveNonce) { _, _ in presentCurrentRoom() }
        .ddOnChange(of: model.isFollowedVisit) { _, followed in
            if !followed, model.rooms.isEmpty { Task { await model.load(bridge, reset: true) } }
        }
        .ddOnChange(of: showFollowLive) { _, shown in
            if shown { cancelFollowPick() }
        }
        .ddOnChange(of: moduleRequest) { _, request in
            guard let request, request.token != appliedModuleToken else { return }
            appliedModuleToken = request.token
            DYLiveModel.log("DDLIVEMODULE apply \(request.action) token=\(request.token)")
            switch request.action {
            case .followedLive:
                withAnimation(.easeInOut(duration: 0.2)) {
                    if followStripExpanded {
                        followStripExpanded = false
                    } else {
                        showDiscover = false
                        followStripExpanded = true
                    }
                }
            case .discover:
                withAnimation(.easeInOut(duration: 0.2)) {
                    followStripExpanded = false
                    showDiscover = true
                }
            }
        }
        .ddOnChange(of: classicPreviewChrome) { _, _ in
            dismissPreviewOverlays()
        }
        .ddOnChange(of: bridge.followSession) { _, _ in
            cancelFollowPick()
            model.invalidateFollowLive()
            Task { await model.loadFollowLive(bridge) }
        }
        .onDisappear { dismissPreviewOverlays(); scrollEndTask?.cancel(); cancelFollowPick(); model.deactivate(); chat.close() }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { applyKeyboard($0) }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardOverlap = 0
            userScrolling = false
            gestureStartID = nil
            pinCurrentPage()
        }
        .sheet(isPresented: $showCategories) {
            DYLiveCategories(selection: model.zone) { z in
                showCategories = false
                cancelFollowPick()
                if let z {
                    model.select(z, bridge)
                    selectedCategory = "game"
                    categoryHint = "已切到「\(z.name)」专区"
                } else {
                    model.backToFeatured(bridge)
                    selectedCategory = "featured"; categoryHint = nil
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: $liveAuthor, onDismiss: { DDPlayback.shared.releaseCover() }) { author in
            NavigationStack {
                DYAuthorScreen(bridge: bridge, author: author, onWeb: { url in
                    liveAuthor = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { onWeb(url) }
                })
            }
            // 主页里可能点开作品播放：先把直播停住，关掉主页再接上
            .onAppear { DDPlayback.shared.pauseAll(reason: .cover) }
        }
        .sheet(isPresented: $showFollowLive) {
            DYFollowLiveSheet(bridge: bridge) { room in
                showFollowLive = false
                model.open(room)
            } onLogin: {
                showFollowLive = false
                onWeb(DouyinWeb.home)
            }
            .presentationDragIndicator(.visible)
        }
    }

    /// 按钮顶边取导航下沿加 8pt，若顶部安全区更靠下则改到安全区下沿。左右各自让开安全区。
    private func resolvedLayout(in geo: GeometryProxy) -> (shown: DYLiveAdaptiveDecision, stable: DYLiveAdaptiveMemory) {
        let bounds = CGRect(origin: .zero, size: geo.size)
        let allowsFold = DYDuoMetrics.canUseFoldLayout
        let divisions = allowsFold ? liveDivisions(in: geo) : []
        let status: DYLiveHingeStatus = allowsFold ? hingeStatus : .unsupported
        let proposed = DYLiveAdaptiveLayoutEngine.decide(
            bounds: bounds,
            status: status,
            divisions: divisions,
            videoSize: DYLiveAdaptiveLayoutEngine.presentationSize(ready: model.ready, videoSize: model.playbackVideoSize))
        let stable = DYLiveAdaptiveLayoutEngine.stabilize(
            previous: layoutMemory,
            proposed: proposed,
            status: status,
            bounds: bounds,
            divisions: divisions)
        let manual = DYLiveLayoutToggle.manualApplies(
            active: forceImmersive,
            anchored: immersiveAnchor,
            eligible: stable.decision.layout)
        var shown = manual
            ? DYLiveAdaptiveDecision(layout: .existing, video: bounds, interaction: bounds)
            : stable.decision
        if canManualSplit, manualSplit {
            shown = DYLiveAdaptiveLayoutEngine.manualSplit(
                bounds: bounds,
                videoSize: DYLiveAdaptiveLayoutEngine.presentationSize(ready: model.ready, videoSize: model.playbackVideoSize))
        }
        return (shown, stable)
    }

    /// `shown.interaction` 在直播 GeometryReader 里。换成 `douduo.feed` 后父级才能和自己的坐标相减。
    private func liveModuleAnchor(in geo: GeometryProxy, shown: DYLiveAdaptiveDecision) -> DYLiveModuleAnchor {
        let origin = geo.frame(in: .named("douduo.feed")).origin
        return DYLiveModuleAnchor(
            active: shown.layout == .layoutA,
            pane: shown.interaction.offsetBy(dx: origin.x, dy: origin.y),
            compact: hSize == .compact,
            safeBottom: inset(geo.safeAreaInsets.bottom, screenInsets.bottom),
            safeTrailing: inset(geo.safeAreaInsets.trailing, screenInsets.trailing))
    }

    private func layoutTogglePlacement(stable: DYLiveAdaptiveDecision, in geo: GeometryProxy) -> DYLiveLayoutTogglePlacement {
        DYLiveLayoutToggle.place(
            eligible: stable.layout,
            manual: DYLiveLayoutToggle.manualApplies(active: forceImmersive, anchored: immersiveAnchor, eligible: stable.layout),
            bounds: CGRect(origin: .zero, size: geo.size),
            interaction: stable.interaction,
            compact: hSize == .compact,
            safeBottom: geo.safeAreaInsets.bottom,
            safeTrailing: geo.safeAreaInsets.trailing,
            keyboardOverlap: keyboardOverlap,
            entered: model.entered)
    }

    private func liveDivisions(in geo: GeometryProxy) -> [DYLiveDivision] {
        #if NEOX_DUO_APIS
        guard #available(iOS 27.1, *) else { return [] }
        #else
        return []
        #endif
        return DYLiveCompat.divisions(geo)
    }

    /// 「更多」里的分屏/整屏：内屏完全展开时随时可点；半折叠沿用原来的资格判断；其余（外屏/普通手机）灰掉。
    /// restoreSplit = 当前是整屏，点了去分屏；enterImmersive = 当前是分屏，点了去整屏。
    /// 内屏完全展开。系统若没回调铰链状态（unsupported），宽屏（regular）也按展开处理，免得按钮永远灰掉。
    private var canManualSplit: Bool {
        hingeStatus == .fullyOpen || (hingeStatus == .unsupported && hSize == .regular)
    }

    private func menuSplitRole(_ placed: DYLiveLayoutToggleRole) -> DYLiveLayoutToggleRole {
        if canManualSplit { return manualSplit ? .enterImmersive : .restoreSplit }
        return placed
    }

    private func performSplitToggle(role: DYLiveLayoutToggleRole, eligible: DYLiveAdaptiveLayout) {
        if role == .restoreSplit {
            forceImmersive = false
        } else if role == .enterImmersive, eligible != .existing {
            immersiveAnchor = eligible
            forceImmersive = true
        }
    }

    private func layoutToggle(_ placement: DYLiveLayoutTogglePlacement, eligible: DYLiveAdaptiveLayout) -> some View {
        let restoring = placement.role == .restoreSplit
        return Button {
            performSplitToggle(role: placement.role, eligible: eligible)
        } label: {
            Text(restoring ? "分屏" : "整屏")
                .font(.subheadline.weight(.semibold))
                .frame(width: placement.frame.width, height: placement.frame.height)
                .ddMediaGlassCapsule()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(restoring ? "live.layout.adaptive" : "live.layout.immersive")
        .position(x: placement.frame.midX, y: placement.frame.midY)
    }

    /// 按钮顶边取导航下沿加 8pt，若顶部安全区更靠下则改到安全区下沿。
    /// 遮挡区和折痕改成窗格内的内边距：整段平移会把左侧按钮和第一颗头像推出外屏。
    private func previewChrome(in geo: GeometryProxy, pane: CGRect) -> (top: CGFloat, leading: CGFloat, trailing: CGFloat, stripTrailing: CGFloat, stripTail: CGFloat) {
        let paneAtTop = pane.minY < 24
        let feedTop = geo.frame(in: .named("douduo.feed")).minY
        let top = paneAtTop
            ? DYLivePreviewChrome.buttonOriginY(
                feedMinY: feedTop,
                navMaxY: topChrome.maxY,
                safeTop: inset(geo.safeAreaInsets.top, screenInsets.top))
            : 12
        let leading = DYLivePreviewChrome.horizontalInset(inset(geo.safeAreaInsets.leading, screenInsets.leading))
        let trailing = DYLivePreviewChrome.horizontalInset(inset(geo.safeAreaInsets.trailing, screenInsets.trailing))
        let divisions = previewDivisions(in: geo)
        var regions = divisions
        #if NEOX_DUO_APIS   // 只有 Xcode 27（iOS 27.1 SDK）能编译，CI 的 Xcode 26 编译不过
        if #available(iOS 27.1, *) {
            for region in geo.reservedRegions(kind: .occlusion) where region.isActive {
                regions.append(region.frame)
            }
        }
        #endif
        let fitted = DYLivePreviewChrome.containedInsets(
            pane: pane, top: top, leading: leading, trailing: trailing, regions: regions)
        let strip = DYLivePreviewChrome.avatarStripInsets(
            conservativeTrailing: fitted.trailing, pane: pane, top: fitted.top,
            leading: fitted.leading, divisions: divisions)
        return (fitted.top, fitted.leading, fitted.trailing, strip.trailing, strip.scrollTail)
    }

    private func previewDivisions(in geo: GeometryProxy) -> [CGRect] {
        #if NEOX_DUO_APIS
        guard #available(iOS 27.1, *) else { return [] }
        #else
        return []
        #endif
        var frames: [CGRect] = []
        frames = DYLiveCompat.activeFrames(geo)
        return frames
    }

    private func inset(_ local: CGFloat, _ passed: CGFloat) -> CGFloat {
        local > 0.5 ? local : passed
    }

    /// 顶部第一行：发现更多、关注直播选择器。位置由导航下沿和安全区决定。
    /// 关注在播 = 叠起来的红圈头像，不写字。
    private var discoverBar: some View {
        HStack(spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showDiscover.toggle() }
            } label: {
                Image(systemName: showDiscover ? "xmark" : "square.grid.2x2")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 36)
                    .ddMediaGlassCircle()
                    .frame(width: DYLivePreviewChrome.minTapHeight, height: DYLivePreviewChrome.minTapHeight)
                    .contentShape(Rectangle())
            }
            .foregroundStyle(.primary).buttonStyle(.plain)
            .accessibilityLabel(showDiscover ? "收起" : "发现更多")
            .accessibilityIdentifier("live.discover")
            if !model.followLive.isEmpty { followLiveButton }
            Spacer(minLength: 0)
        }
    }

    private var discoverPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !classicPreviewChrome {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showDiscover = false }
                } label: {
                    Text("关闭")
                        .font(.subheadline.weight(.medium))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(foreground)
                .accessibilityIdentifier("live.discover.close")
            }
            categoryStrip
            if let categoryHint {
                Text(categoryHint).font(.caption)
                    .foregroundStyle(theme.media.onMediaSecondary.color(for: scheme))
            }
        }
        .padding(.top, classicPreviewChrome ? 14 : 0)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 一级分类条：只显示有真实列表接口的入口，横向滚动容纳窄屏。
    private var categoryStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("全部分类").font(.subheadline.weight(.semibold))
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(ddLiveCategories) { c in
                        Button { pickCategory(c) } label: {
                            Text(c.name)
                                .font(.subheadline.weight(selectedCategory == c.id ? .semibold : .regular))
                                .foregroundStyle(foreground)
                                .padding(.horizontal, 14).frame(height: 34)
                                .background(Capsule().fill(selectedCategory == c.id
                                    ? foreground.opacity(0.22)
                                    : theme.media.chromeFill.color(for: scheme)))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("live.category.\(c.id)")
                        .accessibilityValue(selectedCategory == c.id ? "已选择" : "未选择")
                    }
                }
            }
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("live.categoryStrip")
        }
        .foregroundStyle(foreground)
    }

    private func pickCategory(_ c: DYLiveCategory) {
        cancelFollowPick()
        switch c.kind {
        case .featured:
            selectedCategory = c.id; categoryHint = nil
            model.backToFeatured(bridge)
        case .gameZones:
            selectedCategory = c.id
            model.select(DYLiveZone(id: "103", type: "4", name: "游戏"), bridge)
            categoryHint = "「游戏」下可选具体专区"
            showCategories = true
        case .partition(let zone):
            selectedCategory = c.id; categoryHint = nil
            model.select(zone, bridge)
        }
        if !classicPreviewChrome {
            withAnimation(.easeInOut(duration: 0.2)) { showDiscover = false }
        }
    }

    private func dismissPreviewOverlays() {
        showDiscover = false
        showFollowLive = false
        followStripExpanded = false
    }

    /// 有播放地址就直接播。关注分类里还没有地址的当前房间，只解析这一间。
    private func presentCurrentRoom() {
        if model.isFollowedCatalog, let room = currentRoom, room.liveStreams.isEmpty {
            model.playbackError = nil
            model.stop()
            resolveListedFollow(room, enter: false)
        } else {
            model.play(currentRoom)
        }
    }

    /// 列表里的关注直播只有展示信息。点某一间，或滑到分类里的一间时，才补这一间的播放地址。
    private func resolveListedFollow(_ room: DYLiveRoom, enter: Bool) {
        var pick = followPick
        let ticket = pick.begin(roomID: room.id, webRid: room.webRid, hasStream: !room.liveStreams.isEmpty)
        followPick = pick
        guard room.liveStreams.isEmpty else {
            if enter { model.open(room) } else { model.adoptFollowPlayback(room) }
            return
        }
        guard !room.webRid.isEmpty else {
            if !enter { model.playbackError = DYFollowSelectionFailure.unavailable.message }
            return
        }
        Task {
            let result = await bridge.resolveFollowRoom(webRid: room.webRid)
            guard followPick.isCurrent(roomID: room.id, token: ticket), !result.stale else { return }
            if result.kind == .notLoggedIn {
                model.followLive = []
                if !enter { model.playbackError = "抖音未登录" }
                return
            }
            if result.kind == .rooms, let resolved = result.items.first, !resolved.liveStreams.isEmpty {
                let ready = DYLiveRoom(playback: resolved, fallback: room)
                if enter { model.open(ready) } else { model.adoptFollowPlayback(ready) }
                return
            }
            if !enter {
                let failure = DYFollowSelectionFailure.from(kind: result.kind, hasPlayableRoom: false) ?? .unavailable
                model.playbackError = failure.message
            }
        }
    }

    private func cancelFollowPick() {
        var pick = followPick
        pick.cancel()
        followPick = pick
    }


    /// 替换原「我的关注」入口：有关注主播在播才出现。不再写「N 位正在直播」，只叠 3 个红圈头像 + 「+N」角标，
    /// 点开是一排头像，点头像直接进直播间。
    private var followLiveButton: some View {
        let count = model.followLive.count
        let shown = Array(model.followLive.prefix(3))
        return Button { followStripExpanded.toggle() } label: {
            HStack(spacing: 4) {
                HStack(spacing: -10) {
                    ForEach(shown) { r in
                        CachedAsyncImage(url: r.avatar.flatMap(URL.init(string:))) { $0.resizable().scaledToFill() }
                            placeholder: { theme.media.chromeFill.color(for: scheme) }
                            .frame(width: 26, height: 26).clipShape(Circle())
                            .overlay(Circle().stroke(theme.status.danger.color(for: scheme), lineWidth: 1.5))
                    }
                }
                if count > shown.count {
                    Text("+\(count - shown.count)").font(.caption2.weight(.semibold)).monospacedDigit()
                }
                Image(systemName: followStripExpanded ? "chevron.up" : "chevron.down").font(.caption2.weight(.semibold))
            }
            .padding(.leading, 5).padding(.trailing, 8)
            .frame(height: 36)
            .ddMediaGlassCapsule()
            .frame(minHeight: DYLivePreviewChrome.minTapHeight)
            .contentShape(Rectangle())
        }
        .foregroundStyle(.primary).buttonStyle(.plain)
        .accessibilityIdentifier("live.follow")
        .accessibilityLabel("\(count) 位正在直播（关注的主播）")
    }

    private func followStrip(scrollTail: CGFloat) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 14) {
                ForEach(model.followLive) { r in
                    Button {
                        followStripExpanded = false
                        resolveListedFollow(r, enter: true)
                    } label: {
                        VStack(spacing: 4) {
                            CachedAsyncImage(url: r.avatar.flatMap(URL.init(string:))) { img in img.resizable().scaledToFill() }
                                placeholder: { theme.media.chromeFill.color(for: scheme) }
                                .frame(width: 54, height: 54).clipShape(Circle())
                                .padding(3)
                                .overlay(Circle().stroke(theme.status.danger.color(for: scheme), lineWidth: 2.5))
                                .overlay(alignment: .bottom) {
                                    Text("直播中").font(.caption2.weight(.bold)).foregroundStyle(foreground)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Capsule().fill(theme.status.danger.color(for: scheme)))
                                        .offset(y: 6)
                                }
                            Text(r.owner).font(.caption2).foregroundStyle(foreground).lineLimit(1).frame(width: 68)
                                .padding(.top, 4)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(r.owner)，直播中")
                    .accessibilityIdentifier("live.strip.\(r.id)")
                }
            }
            .padding(.leading, 2)
            .padding(.trailing, 2 + scrollTail)
        }
        .scrollIndicators(.hidden)
        .themeShadow(.mediaLabel)
        .accessibilityIdentifier("live.follow.strip")
    }

    /// 简洁 / 极简没有发现和人数按钮。关闭键单独占这一行，高度与那两个按钮相同。
    private var railFollowDismiss: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { followStripExpanded = false }
        } label: {
            Image(systemName: "xmark")
                .font(.subheadline.weight(.semibold))
                .frame(width: DYLivePreviewChrome.minTapHeight, height: DYLivePreviewChrome.minTapHeight)
        }
        .buttonStyle(.plain)
        .foregroundStyle(foreground)
        .accessibilityLabel("关闭我的关注")
        .accessibilityIdentifier("live.follow.strip.close")
    }

    /// 没有可展示的主播时，说明落在头像条同一条上，不开整页列表。
    private var railFollowNote: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(followStripNote)
                .font(.caption)
                .foregroundStyle(foreground)
                .accessibilityIdentifier("live.follow.strip.empty")
            if model.followLiveKind == .notLoggedIn {
                Button("登录") { onWeb(DouyinWeb.home) }
                    .font(.caption.weight(.semibold))
                    .accessibilityIdentifier("live.follow.strip.login")
            } else if model.followLiveKind == .requestFailed || model.followLiveKind == .decodeFailed || model.followLiveKind == .unexpectedShape {
                Button("重试") { Task { await model.loadFollowLive(bridge, refresh: true) } }
                    .font(.caption.weight(.semibold))
                    .accessibilityIdentifier("live.follow.strip.retry")
            }
        }
        .padding(.leading, 2)
    }

    private var followStripNote: String {
        switch model.followLiveKind {
        case .notLoggedIn: "登录后才能看到关注的直播"
        case .filtered: "暂时没有可播放的线路"
        case .requestFailed: "关注直播加载失败"
        case .decodeFailed, .unexpectedShape: "直播数据无法解析"
        case .nobodyLive, .rooms: "关注的人现在没有在直播"
        case nil: "正在查看关注的直播"
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            if let error = model.error {
                Text(error).font(.footnote)
                Button("重试") { Task { await model.load(bridge, reset: true) } }
                Button("网页版 / 登录") { onWeb(URL(string: "https://live.douyin.com/")!) }
            } else {
                ProgressView().tint(foreground)
                Text("连接直播…").font(.footnote)
            }
        }.foregroundStyle(foreground).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func pages(video: CGRect, interaction: CGRect, ambientAxis: DYLiveAmbientAxis?,
                       paneWidth: CGFloat, splitRole: DYLiveLayoutToggleRole, splitAction: @escaping () -> Void) -> some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(model.rooms) { room in
                    DYLiveRoomPage(room: room, model: model, isCurrent: model.currentID == room.id,
                                   messages: model.currentID == room.id && chat.loadedRoom == room.webRid ? chat.messages : [],
                                   ticker: model.currentID == room.id && chat.loadedRoom == room.webRid ? chat.ticker : nil,
                                   stats: model.currentID == room.id && chat.loadedRoom == room.webRid ? chat.stats : DYLiveRoomStats(),
                                   keyboardOverlap: model.currentID == room.id ? keyboardOverlap : 0,
                                   input: AnyView(commentInput), onWeb: onWeb,
                                   videoPane: video, interactionPane: interaction,
                                   ambientAxis: model.currentID == room.id ? ambientAxis : nil,
                                   splitRole: splitRole, splitAction: splitAction,
                                   isolationID: "\(bridge.followSession):\(room.id)",
                                   bridge: bridge, onAuthor: { liveAuthor = $0 },
                                   showsPreviewFill: classicPreviewChrome)
                        .ddContainerRelativeFrame([.horizontal, .vertical])
                        .contentShape(Rectangle())
                        .accessibilityHidden(model.currentID != room.id)
                        .id(room.id)
                }
            }.ddScrollTargetLayout()
        }
        .ddScrollTargetBehaviorPaging()
        .ddScrollPosition(id: $scrollID)
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
        .ignoresSafeArea(.container, edges: .bottom)
        .ignoresSafeArea(.keyboard)
        .background(DYLivePagingKeyboardLock(locked: keyboardLocksPaging))
        .simultaneousGesture(DragGesture(minimumDistance: 12)
            .onChanged { value in
                let horizontal = abs(value.translation.width) > abs(value.translation.height) * 1.2
                if horizontal, !model.entered, !model.clean, onChannelDrag != nil {
                    onChannelDrag?(value.translation.width, paneWidth)
                    return
                }
                guard abs(value.translation.height) > abs(value.translation.width) else { return }
                if !userScrolling {
                    gestureStartID = model.currentID
                    #if DEBUG
                    DYLiveModel.log("DDLIVE_SCROLL start=\(model.currentID ?? "-") count=\(model.rooms.count)")
                    #endif
                }
                scrollEndTask?.cancel(); userScrolling = true
            }
            .onEnded { value in
                let horizontal = abs(value.translation.width) > abs(value.translation.height) * 1.2
                if horizontal, !model.entered, !model.clean, onChannelDragEnd != nil {
                    onChannelDragEnd?(value.translation.width, value.predictedEndTranslation.width, paneWidth, false)
                    return
                }
                // 进房后横滑（官方同款）：右滑一次把界面上的信息全划走（清屏），清屏后再右滑一次退出直播间；左滑恢复。
                // 刻意复用分页这一个手势，不再叠第二层 simultaneousGesture，避免影响上滑换台。
                if model.entered, DYLiveRoomSwipe.isHorizontal(width: value.translation.width, height: value.translation.height) {
                    switch DYLiveRoomSwipe.action(width: value.translation.width, clean: model.clean) {
                    case .clean: withAnimation(.easeInOut(duration: 0.2)) { model.clean = true }
                    case .leave: model.leaveRoom()
                    case .restore: withAnimation(.easeInOut(duration: 0.2)) { model.clean = false }
                    case .none: break
                    }
                    scrollEndTask?.cancel(); userScrolling = false; gestureStartID = nil
                    return
                }
                scrollEndTask = Task {
                    try? await Task.sleep(for: .milliseconds(600))
                    guard !Task.isCancelled else { return }
                    userScrolling = false; gestureStartID = nil
                }
            })
        .ddOnChange(of: scrollID) { _, id in
            // 键盘把分页视口顶偏时，把位置钉回当前房间，不接受这次换台。
            if keyboardLocksPaging {
                if id != model.currentID { pinCurrentPage() }
                return
            }
            guard let id, id != model.currentID else { return }
            // 仅接受真实竖滑引起的相邻页变化，布局/追加列表不得偷偷切台。
            let start = gestureStartID ?? model.currentID
            if userScrolling, let a = model.rooms.firstIndex(where: { $0.id == id }),
               let b = model.rooms.firstIndex(where: { $0.id == start }), abs(a - b) <= 1 {
                model.noteVisibleRoom(id)
            } else { scrollID = model.currentID }
        }
    }

    private func syncViewport(minY: CGFloat, maxY: CGFloat) {
        viewportMinY = minY
        viewportMaxY = maxY
    }

    private func applyKeyboard(_ note: Notification) {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let overlap = DYLiveKeyboardLayout.overlap(
            viewportMinY: viewportMinY,
            viewportMaxY: viewportMaxY,
            keyboardMinY: frame.minY,
            keyboardMaxY: frame.maxY)
        if abs(keyboardOverlap - overlap) > 0.5 {
            let duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
            withAnimation(.easeOut(duration: min(duration, 0.35))) { keyboardOverlap = overlap }
        }
        if overlap > 1 { pinCurrentPage() }
    }

    private func pinCurrentPage() {
        guard let id = model.currentID, scrollID != id else { return }
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { scrollID = id }
    }

    private var commentInput: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let sendError { Text(sendError).font(.caption).foregroundStyle(theme.status.warning.color(for: scheme)) }
            if emojiOpen { DYLiveEmojiPanel { draft += $0 } }
            HStack(spacing: 8) {
                // 官方同款：表情按钮在输入框里面右侧
                HStack(spacing: 4) {
                    TextField(composerHint, text: $draft)
                        .font(.subheadline).foregroundStyle(.primary).focused($inputFocused)
                        .submitLabel(.send).onSubmit(sendComment)
                        .accessibilityIdentifier("live.chat.input")
                        .ddOnChange(of: inputFocused) { _, focused in if focused { emojiOpen = false } }
                        .ddOnChange(of: draft) { _, text in if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { queuedSend = nil } }
                    Button {
                        inputFocused = false
                        withAnimation(.easeOut(duration: 0.2)) { emojiOpen.toggle() }
                    } label: {
                        Image(systemName: emojiOpen ? "keyboard" : "face.smiling").font(.system(size: 20, weight: .regular))
                            .frame(width: 36, height: 40).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(emojiOpen ? "收起表情" : "表情")
                    .accessibilityIdentifier("live.chat.emoji")
                }
                .padding(.leading, 14).padding(.trailing, 4).frame(height: 44).ddMediaGlassCapsule()
                if !draft.isEmpty {
                    Button(action: sendComment) {
                        if sending { ProgressView() } else { Text(sendLabel).font(.subheadline.weight(.semibold)) }
                    }.disabled(sending || isSendBlocked).accessibilityIdentifier("live.chat.send")
                }
            }
        }
    }

    /// 输入框提示：登录墙 / 禁言 / 加载中要分开说，不能一律显示「连接中」
    private var composerHint: String {
        if chat.canSendNatively { return "说点什么…" }
        switch chat.composer {
        case .ready: return "说点什么…"
        case .loading: return "评论区连接中…（可以先把话打完）"
        case .loginRequired: return "登录后才能发言"
        case .unavailable: return "当前直播间不能发言"
        }
    }

    /// 登录墙和发言限制时按钮置灰；只是还在加载时允许点，点了排队自动发
    private var isSendBlocked: Bool {
        if chat.canSendNatively { return false }
        switch chat.composer {
        case .loginRequired, .unavailable: return true
        case .loading, .ready: return false
        }
    }

    private var sendLabel: String { queuedSend != nil ? "待发送" : "发送" }

    private func sendComment() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending else { return }
        guard chatRoom != nil else { sendError = "评论区连接中，稍后再试"; return }
        if !chat.canSendNatively {
            switch chat.composer {
            case .loginRequired:
                sendError = "直播发言需要先登录"
                onWeb(DouyinWeb.home)
                return
            case .unavailable(let note):
                sendError = note
                return
            case .loading:
                queuedSend = text
                sendError = nil
                return
            case .ready:
                break
            }
        }
        queuedSend = nil
        sending = true
        let target = chatRoom, submittedDraft = draft
        Task {
            let error = await chat.send(text)
            guard chatRoom == target else { sending = false; return }
            if let error { sendError = error }
            else if draft == submittedDraft { draft = ""; sendError = nil; inputFocused = false; emojiOpen = false }
            sending = false
        }
    }
}

/// 直播间「小表情」面板：官方表情（跟评论区同一套），点一下把 [名称] 插进输入框，发出去跟官网一样是表情代码
private struct DYLiveEmojiPanel: View {
    @ObservedObject private var store = DYEmojiStore.shared
    let insert: (String) -> Void
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 8)

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(store.names, id: \.self) { name in
                    Button { insert(name) } label: {
                        if let img = store.images[name] {
                            Image(uiImage: img).resizable().scaledToFit().frame(width: 28, height: 28)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name)
                }
            }
            .padding(10)
        }
        .frame(height: 168)
        .overlay { if store.names.isEmpty { ProgressView() } }
        .background(RoundedRectangle(cornerRadius: 16).fill(.black.opacity(0.55)))
        .accessibilityIdentifier("live.chat.emojiPanel")
    }
}
