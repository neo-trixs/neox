import QuartzCore
import SwiftUI
import Combine
import WebKit
import AVFoundation
import PhotosUI
import NeoxCore


struct DYVideoPage: View {
    @AppStorage(DDChromeMode.key) private var chromeModeRaw = DDChromeMode.classic.rawValue
    @Environment(\.dySearchCoversVideo) private var searchCoversVideo
    @Environment(\.dyHashtagFilterPresented) private var filterPresented
    @Environment(\.dyStandaloneBack) private var standaloneBack
    let onSearch: () -> Void
    var moreExtras: AnyView
    var onBack: (() -> Void)?
    let item: DYAweme
    let isCurrent: Bool
    let insets: EdgeInsets
    let resume: Double?
    let liked: Bool
    let collected: Bool
    let onLike: () -> Void
    let onCollect: () -> Void
    let onDoubleTap: () -> Void
    let onComments: () -> Void
    let onAuthor: () -> Void
    let onSavePosition: (Double) -> Void
    let preloader: DYPreloader
    let bridge: DouyinBridge?
    let onToast: ((String) -> Void)?
    /// 只有推荐流传：关注 / 搜索 / 我的 里不显示「不感兴趣」
    let onDislike: (() -> Void)?
    /// 播完切下一条（「自动连播」打开才生效）
    var onEnded: (() -> Void)? = nil
    var onShowFollowing: (() -> Void)? = nil
    var onNavigateLeft: (() -> Void)? = nil
    var onChannelDrag: ((CGFloat, CGFloat) -> Void)? = nil
    var onChannelDragEnd: ((CGFloat, CGFloat, CGFloat, Bool) -> Void)? = nil
    init(item: DYAweme, isCurrent: Bool, insets: EdgeInsets, resume: Double?, liked: Bool, collected: Bool,
         onLike: @escaping () -> Void, onCollect: @escaping () -> Void, onDoubleTap: @escaping () -> Void,
         onComments: @escaping () -> Void, onSearch: @escaping () -> Void = {}, onAuthor: @escaping () -> Void, onSavePosition: @escaping (Double) -> Void,
         preloader: DYPreloader, bridge: DouyinBridge? = nil, onToast: ((String) -> Void)? = nil,
         onDislike: (() -> Void)? = nil, moreExtras: AnyView = AnyView(EmptyView()),
         onEnded: (() -> Void)? = nil,
         onShowFollowing: (() -> Void)? = nil, onNavigateLeft: (() -> Void)? = nil, onBack: (() -> Void)? = nil,
         onChannelDrag: ((CGFloat, CGFloat) -> Void)? = nil,
         onChannelDragEnd: ((CGFloat, CGFloat, CGFloat, Bool) -> Void)? = nil) {
        self.item = item; self.isCurrent = isCurrent; self.insets = insets; self.resume = resume
        self.liked = liked; self.collected = collected
        self.onLike = onLike; self.onCollect = onCollect; self.onDoubleTap = onDoubleTap
        self.onComments = onComments; self.onAuthor = onAuthor; self.onSavePosition = onSavePosition
        self.preloader = preloader; self.bridge = bridge; self.onToast = onToast
        self.onDislike = onDislike
        self.onEnded = onEnded
        self.onShowFollowing = onShowFollowing
        self.onNavigateLeft = onNavigateLeft
        self.onSearch = onSearch; self.moreExtras = moreExtras; self.onBack = onBack
        self.onChannelDrag = onChannelDrag
        self.onChannelDragEnd = onChannelDragEnd
    }

    var body: some View {
        Group {
            #if NEOX_DUO_APIS   // 只有 Xcode 27（iOS 27.1 SDK）能编译，CI 的 Xcode 26 编译不过
            if #available(iOS 27.1, *), chromeModeRaw == DDChromeMode.duoClassic.rawValue {
                DYClassicVideoPage(item: item, isCurrent: isCurrent && !searchCoversVideo && !filterPresented, insets: insets, resume: resume,
                    liked: liked, collected: collected, onLike: onLike, onCollect: onCollect,
                    onDoubleTap: onDoubleTap, onComments: onComments, onAuthor: onAuthor,
                    onSavePosition: onSavePosition, preloader: preloader, bridge: bridge, onToast: onToast,
                    onDislike: onDislike, onEnded: onEnded, onShowFollowing: onShowFollowing, onNavigateLeft: onNavigateLeft,
                    onChannelDrag: onChannelDrag, onChannelDragEnd: onChannelDragEnd)
            } else {
                DYUpstreamVideoPage(item: item, isCurrent: isCurrent && !searchCoversVideo && !filterPresented, insets: insets, resume: resume,
                    liked: liked, collected: collected, onLike: onLike, onCollect: onCollect,
                    onDoubleTap: onDoubleTap, onComments: onComments, onSearch: onSearch, onAuthor: onAuthor,
                    onSavePosition: onSavePosition, preloader: preloader, bridge: bridge, onToast: onToast,
                    onDislike: onDislike, moreExtras: moreExtras, onEnded: onEnded, onBack: onBack ?? standaloneBack)
            }
            #else
            // 未定义 NEOX_DUO_APIS：DYClassicVideoPage 不参与编译，必须落到上游视频页。
            // ⛔ 少了这个 #else 整个视频页是空视图（白屏 + 没有播放器）。
            DYUpstreamVideoPage(item: item, isCurrent: isCurrent && !searchCoversVideo && !filterPresented, insets: insets, resume: resume,
                liked: liked, collected: collected, onLike: onLike, onCollect: onCollect,
                onDoubleTap: onDoubleTap, onComments: onComments, onSearch: onSearch, onAuthor: onAuthor,
                onSavePosition: onSavePosition, preloader: preloader, bridge: bridge, onToast: onToast,
                onDislike: onDislike, moreExtras: moreExtras, onEnded: onEnded, onBack: onBack ?? standaloneBack)
            #endif
        }
        .modifier(DYForwardFeedbackPresentation(bottomInset: insets.bottom, isCurrent: isCurrent))
    }
}

struct DYUpstreamVideoPage: View {
    @Environment(\.dyStandaloneBackIdentifier) private var backIdentifier
    @Environment(\.dyOfflineVideoPlayback) private var offlinePlayback
    private var usesOfflineFile: Bool { offlinePlayback?.inLibrary == true }
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    private var railWidth: CGFloat { hSize == .compact ? 50 : 54 }
    private var actionColumnWidth: CGFloat { 54 }
    /// 右侧按钮列离底部的额外抬高：横屏矮屏只留一点，否则整列顶出屏幕上沿
    private var actionsLift: CGFloat {
        guard item.images.isEmpty else { return 0 }
        return vSize == .compact ? 8 : 56
    }
    private var chromeSidePadding: CGFloat { 12 }
    // Full-bleed ancestors may report zero safe-area insets. Read the app's
    // foreground key window as a fallback, never a guessed device/rail width.
    private var systemColumnInset: CGFloat {
        let windowInset = DYDuoMetrics.windowRightInset   // 缓存值，body 里别同步问窗口（AttributeGraph 环）
        return max(insets.trailing, windowInset)
    }
    @Environment(\.dyCommentsOpen) private var commentsOpen
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    let item: DYAweme
    let isCurrent: Bool
    let insets: EdgeInsets
    let resume: Double?
    let liked: Bool
    let collected: Bool
    let onLike: () -> Void
    let onCollect: () -> Void
    let onDoubleTap: () -> Void
    let onComments: () -> Void
    let onSearch: () -> Void
    let onAuthor: () -> Void
    let onSavePosition: (Double) -> Void
    let preloader: DYPreloader
    let bridge: DouyinBridge?
    let onToast: ((String) -> Void)?
    /// 只有推荐流传：关注 / 搜索 / 我的 里不显示「不感兴趣」
    let onDislike: (() -> Void)?
    /// 「更多」菜单末尾追加的条目（消息 / 我的 / 设置），由推荐流注入
    var moreExtras: AnyView = AnyView(EmptyView())
    /// 播完切下一条（「自动连播」打开才生效）
    var onEnded: (() -> Void)? = nil
    var onBack: (() -> Void)? = nil
    @AppStorage("douyin_autoplay_v1") private var autoNext = false
    @AppStorage("douyin_muted_v1") private var muted = false
    @AppStorage("douyin_bg_play_v1") private var bgPlay = false
    @State private var heart = false
    @State private var shareCoversOfflineVideo = false
    @State private var saving = false
    @FocusState private var danmakuFocused: Bool
    @StateObject private var dm = DYDanmakuModel()
    @AppStorage(DYVideoFit.preferenceKey) private var autoFit = true
    @AppStorage("douyin_danmaku_v1") private var danmakuOn = true
    @AppStorage("douyin_playback_rate_v1") private var playbackRate = 1.0
    @AppStorage(DDChromeMode.key) private var chromeModeRaw = DDChromeMode.classic.rawValue
    private var chromeMode: DDChromeMode { DDChromeMode(rawValue: chromeModeRaw) ?? .classic }
    @ObservedObject private var peek = DDPeekInfo.shared
    /// 长按加速时右侧按钮/作者区淡出；这些控件按住也能触发加速（见 DYHoldBoost）。
    @StateObject private var boost = DYBoostControl()
    private var immersive: DYImmersiveState { DYImmersiveState.shared }
    private var immersed: Bool { immersive.on && onBack == nil }
    /// 沉浸只在播放时藏界面：暂停后侧栏 / 信息都回来，「更多」位仍是退出沉浸。
    /// 播放器自身的干净画面（duoCleanScreen）仍按 immersed，切暂停不重绑画中画音频。
    private var chromeHidden: Bool { immersed && !DYPlaybackVisibility.shared.paused }

    init(item: DYAweme, isCurrent: Bool, insets: EdgeInsets, resume: Double?, liked: Bool, collected: Bool,
         onLike: @escaping () -> Void, onCollect: @escaping () -> Void, onDoubleTap: @escaping () -> Void,
         onComments: @escaping () -> Void, onSearch: @escaping () -> Void, onAuthor: @escaping () -> Void, onSavePosition: @escaping (Double) -> Void,
         preloader: DYPreloader, bridge: DouyinBridge? = nil, onToast: ((String) -> Void)? = nil,
         onDislike: (() -> Void)? = nil, moreExtras: AnyView = AnyView(EmptyView()),
         onEnded: (() -> Void)? = nil, onBack: (() -> Void)? = nil) {
        self.item = item; self.isCurrent = isCurrent; self.insets = insets; self.resume = resume
        self.liked = liked; self.collected = collected
        self.onLike = onLike; self.onCollect = onCollect; self.onDoubleTap = onDoubleTap
        self.onComments = onComments; self.onSearch = onSearch; self.onAuthor = onAuthor; self.onSavePosition = onSavePosition
        self.preloader = preloader; self.bridge = bridge; self.onToast = onToast
        self.onDislike = onDislike
        self.moreExtras = moreExtras
        self.onEnded = onEnded
        self.onBack = onBack
    }

    var body: some View {
        let fg = theme.media.onMedia.color(for: scheme)
        ZStack(alignment: .bottomLeading) {
            if item.images.isEmpty,
               let source = usesOfflineFile ? offlinePlayback?.localURL() : item.play.flatMap(URL.init(string:)) {
                // 只用「整条缓存」或「在线流」：不再走头部缓存 + 接续（那一下切换必然闪/卡）
                // 注意：不要拿「预存的第一段」起播——半截 MP4 的样本表指向文件尾，
                // AVFoundation 会直接报 -11828（实测长横屏视频因此黑屏 14–28 秒）。
                // 长视频：整条缓存好了本地播，没缓存好就走重定向地址流播（1–2 秒起播）。
                let url = usesOfflineFile ? source : (DYVideoCache.localURL(item.id) ?? source)
                // 复用影库播放器：横滑快进（带预览缩略图）、双击、长按 2 倍速、竖滑切视频、底部可拖进度条、VLC 兜底
                PlayerPage.external(id: item.id, title: item.desc, url: url, durationSec: item.duration,
                                    isActive: isCurrent && !shareCoversOfflineVideo, topInset: insets.top, bottomInset: insets.bottom,
                                    resumePosition: resume, compactChrome: true,
                                    preparedPlayer: usesOfflineFile ? nil : { preloader.take(item.id) },
                                    returnPlayer: usesOfflineFile ? nil : { preloader.giveBack(item.id, $0) },
                                    onEnded: autoNext ? onEnded : nil,
                                    onDoubleTap: {
                                        onDoubleTap()
                                        heart = true
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { heart = false }
                                    },
                                    onSavePosition: onSavePosition, onClose: {}, fillWidth: autoFit,
                                    onFillWidthChange: { autoFit = $0 },
                                    danmaku: danmakuOn ? dm.items : [],
                                    altURL: usesOfflineFile ? nil : source,
                                    quality: item.q,
                                    fastURL: usesOfflineFile ? nil : item.playFast.flatMap(URL.init(string:)),
                                    posterURL: usesOfflineFile ? nil : item.cover.flatMap(URL.init(string:)),
                                    videoAspect: item.height > 0 ? item.width / item.height : 0,
                                    headEndSeconds: nil,
                                    continuationURL: nil,
                                    boost: boost)
                    .environment(\.duoCleanScreen, immersed)
            } else if usesOfflineFile {
                DDContentUnavailable("这个离线视频已移除", systemImage: "airplane")
            } else {
                // 图集也要有背景音乐（原来只翻图、没声音）
                DYImageGallery(images: item.images,
                               musicURL: item.musicURL.flatMap(URL.init(string:)),
                               isActive: isCurrent,
                               muted: muted,
                               onDoubleTap: {
                                   onDoubleTap()
                                   heart = true
                                   DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { heart = false }
                               })
            }

            if heart {
                Image(systemName: "heart.fill")
                    .font(.system(size: theme.typography.pointSize(.splash)))
                    .scaleEffect(1.7)
                    .foregroundStyle(theme.status.danger.color(for: scheme))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.scale.combined(with: .opacity))
                    .allowsHitTesting(false)
            }

            if commentsOpen {
                // 评论打开：视频上的按钮 / 信息全部收起，评论在最顶层
            } else if chromeMode.usesRail {
                // 简洁 / 极简：整组按钮跟着系统侧栏边缘走
                DYAdaptiveActionRail { edge in
                    HStack(alignment: .bottom, spacing: 12) {
                        if edge == .leading { actionRail(fg, edge: edge) }
                        if !chromeHidden, !chromeMode.hidesInfo || (isCurrent && peek.on) { info(fg).transition(.opacity) }
                        Spacer(minLength: 0)
                        if edge == .trailing { actionRail(fg, edge: edge) }
                    }
                    .padding(.horizontal, chromeSidePadding)
                    // 简洁/极简没有底部进度条（进度画在入口外圈），底部不用再给它留 36pt（issue #4）
                    .padding(.bottom, max(insets.bottom, 18) + (item.images.isEmpty ? 8 : 24))
                }
                // 长按加速时淡出按钮和信息，画面干净；不禁用点击区，手指按在按钮上也能继续加速。
                .opacity(boost.boosting ? 0 : 1)
                .animation(.easeOut(duration: 0.15), value: boost.boosting)
            } else {
                HStack(alignment: .bottom, spacing: 12) {
                    info(fg).opacity(chromeHidden ? 0 : 1).allowsHitTesting(!chromeHidden)
                    Spacer(minLength: 0)
                    actions(fg)
                        .offset(x: DYDuoMetrics.actionRailHorizontalOffset(
                            isRegular: hSize == .regular, trailingInset: systemColumnInset,
                            columnWidth: actionColumnWidth, outerPadding: chromeSidePadding,
                            opticalLeadingInset: theme.media.expandedRailOpticalInset))
                        .modifier(DYRailReservedNudge())
                        .offset(x: hSize == .compact ? -9 : 0)
                        .padding(.bottom, actionsLift)
                }
                .padding(.horizontal, chromeSidePadding)
                .padding(.bottom, max(insets.bottom, 18) + (item.images.isEmpty ? 36 : 24))
                .opacity(boost.boosting ? 0 : 1)
                .animation(.easeOut(duration: 0.15), value: boost.boosting)
            }
        }
        .overlay(alignment: .bottom) {
            if dm.showInput, rootRailTab == nil || onBack != nil {
                DYDanmakuBar(model: dm, focused: $danmakuFocused, onSend: sendDanmaku).padding(.bottom, max(insets.bottom, 12) + 6)
            }
        }
        .ddSensoryFeedback(.impact(weight: .light), trigger: liked) { old, new in !old && new }
        .preference(key: DYFeedInputActivePreference.self, value: isCurrent && dm.showInput)
        .preference(key: DYFeedComposerPreference.self, value: composerEntry)
        .preference(key: DYFeedRailPreference.self, value: railEntry(fg))
        .preference(key: DYTouchpadActionsKey.self, value: isCurrent && onBack == nil ? DYTouchpadActions(id: item.id, view: AnyView(actions(fg))) : nil)
        .animation(.snappy, value: heart)
        .ddOnChange(of: isCurrent) { _, c in
            if !c { dm.showInput = false }
            if c, onBack == nil { DYBoostRouter.shared.adopt(boost) }
        }
        .onAppear { if isCurrent, onBack == nil { DYBoostRouter.shared.adopt(boost) } }
        // 弹幕：轮到这条时才拉（一次拉整条视频的）——共用 DYDanmakuModel
        .task(id: isCurrent) { await dm.load(item, isCurrent: isCurrent, bridge: bridge) }
    }

    private func sendDanmaku() {
        Task { if await dm.send(item, bridge: bridge, onToast: onToast) { danmakuFocused = false } }
    }

    private var composerEntry: [DYFeedComposerEntry] {
        guard isCurrent, dm.showInput, onBack == nil, let rootRailTab else { return [] }
        return [DYFeedComposerEntry(id: item.id, tab: rootRailTab,
                                   content: AnyView(DYDanmakuBar(model: dm, focused: $danmakuFocused, onSend: sendDanmaku).padding(.bottom, 8)))]
    }

    private func railEntry(_ fg: Color) -> [DYFeedRailEntry] {
        guard isCurrent, onBack == nil, let rootRailTab else { return [] }
        return [DYFeedRailEntry(id: item.id, tab: rootRailTab, actions: AnyView(actions(fg)))]
    }

    /// 加入稍后再看。抖音确认了才提示成功。
    private func addWatchLater() {
        guard let bridge else { return }
        Task {
            do {
                switch try await bridge.addWatchLater(item.id) {
                case .ok: onToast?("已加入稍后再看")
                case .notLoggedIn: onToast?("抖音未登录")
                case .failed(let why): onToast?("没加进去：" + why)
                }
            } catch { onToast?("没加进去：" + error.localizedDescription) }
        }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        onToast?("正在保存…")
        Task {
            do {
                try await DYSaver.save(item, fromOfflineLibrary: usesOfflineFile)
                onToast?(item.images.isEmpty ? "视频已保存到相册" : "图集已保存到相册")
            } catch {
                onToast?("保存失败：\(error.localizedDescription)")
            }
            saving = false
        }
    }

    /// 小红书式左下信息区：头像 + 昵称 + 红色「关注」胶囊，下面文案 / 音乐
    private func info(_ fg: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            // 小黄车放在博主名上面
            if let product = item.product { DYProductPill(product: product, foreground: fg) }
            HStack(spacing: 8) {
                Button(action: { if !boost.blocksTap { onAuthor() } }) {
                    HStack(spacing: 8) {
                        CachedAsyncImage(url: item.author.avatar.flatMap(URL.init(string:))) { img in
                            img.resizable().scaledToFill()
                        } placeholder: { theme.media.chromeFill.color(for: scheme) }
                        .frame(width: 34, height: 34)
                        .clipShape(Circle())
                        .overlay(Circle().stroke(fg.opacity(0.9), lineWidth: 1))
                        .overlay(alignment: .bottomTrailing) {
                            // 已关注：绿色对勾；未关注：红色加号。follow_status > 0 即已关注（互关为 2）。
                            let followed = (item.author.follow ?? 0) > 0
                            DYAuthorFollowMark(followed: followed)
                                .offset(x: 3, y: 3)
                                .accessibilityIdentifier(followed ? "douyin.author.followed" : "douyin.author.notfollowed")
                        }
                        Text(item.author.name).font(.subheadline.weight(.semibold)).foregroundStyle(fg).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
                .modifier(DYHoldBoost(control: boost))
                .accessibilityIdentifier("douyin.author")
            }
            DYWorkMetadataText(item: item, active: isCurrent)
                .font(.subheadline)
                .foregroundStyle(theme.media.onMediaSecondary.color(for: scheme))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if !item.desc.isEmpty {
                DYExpandableTitle(text: item.desc, foreground: fg,
                                  secondary: theme.media.onMediaSecondary.color(for: scheme),
                                  hashtagNames: item.hashtagNames ?? [])
            }
            if !item.music.isEmpty {
                Label(item.music, systemImage: "music.note")
                    .font(.caption).lineLimit(1)
                    .foregroundStyle(theme.media.onMediaSecondary.color(for: scheme))
            }
        }
        .themeShadow(.mediaLabel)
    }

    /// 小红书式右侧栏：一根竖向液态玻璃胶囊（赞 / 评论 / 收藏 / 搜索，数字在图标下），下方单独一颗「更多」圆按钮
    @Environment(\.dyRootRailTab) private var rootRailTab

    private func actionRail(_ fg: Color, edge: HorizontalEdge) -> some View {
        Group {
            if rootRailTab != nil && onBack == nil {
                Color.clear.frame(width: actionColumnWidth, height: 0).allowsHitTesting(false)
            } else {
                actions(fg)
                    .fixedSize()
                    .modifier(DYRailReservedNudge(railEdge: edge))
                    .padding(.bottom, actionsLift)
            }
        }
        .padding(.horizontal, hSize == .compact ? 9 : 0)
    }

    private func actions(_ fg: Color) -> some View {
        VStack(spacing: theme.media.actionGroupSpacing) {
            if let onBack {
                // 简洁 / 极简：点开的视频（搜索、博主主页、我的、消息）没有底部进度条，
                // 进度画在返回键外圈——跟首页模块入口同一颗进度环（同尺寸、同线宽、同颜色）。
                ZStack {
                    Button(action: onBack) {
                        Image(systemName: "chevron.backward")
                            .font(.title2.weight(.medium))
                            .foregroundStyle(fg)
                            .frame(width: DDRailMetrics.entryDiameter, height: DDRailMetrics.entryDiameter)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .ddMediaGlassCircle()   // 亮色模式下视频上的玻璃控件仍保持暗色
                    if chromeMode.usesRail && !usesOfflineFile {
                        DDRailProgressRing(show: isCurrent, fg: fg)
                    }
                }
                .frame(width: DDRailMetrics.entryDiameter, height: DDRailMetrics.entryDiameter)
                .accessibilityElement(children: .combine)
                .accessibilityLabel("返回上一层")
                .accessibilityIdentifier(backIdentifier)
            }
            DYRailCapsule(slots: railSlots(fg), blocksTap: { boost.blocksTap }, boost: boost)
                .opacity(chromeHidden ? 0 : 1)
                .allowsHitTesting(!chromeHidden)
                .accessibilityHidden(chromeHidden)
            if immersed {
                DYImmersiveExitButton(tint: fg) { withAnimation(.easeOut(duration: 0.2)) { immersive.on = false } }
            } else {
                moreMenu(fg)
            }
        }
        .themeShadow(.mediaLabel)
    }

    private func railSlots(_ fg: Color) -> [DYRailSlot] {
        var out = [
            DYRailSlot(id: "douyin.like", icon: liked ? "heart.fill" : "heart", text: DYFormat.count(item.stats.digg + (liked ? 1 : 0)),
                       tint: liked ? theme.status.danger.color(for: scheme) : fg, action: onLike),
            DYRailSlot(id: "douyin.comments", icon: "ellipsis.bubble", text: DYFormat.count(item.stats.comment), tint: fg, action: onComments),
            DYRailSlot(id: "douyin.collect", icon: collected ? "star.fill" : "star", text: DYFormat.count(item.stats.collect + (collected ? 1 : 0)),
                       tint: collected ? theme.status.warning.color(for: scheme) : fg, action: onCollect),
        ]
        if !chromeMode.usesRail { out.append(DYRailSlot(id: "douyin.search", icon: "magnifyingglass", tint: fg, action: onSearch)) }
        if item.images.isEmpty {
            out.append(DYRailSlot.fit(fill: autoFit, tint: fg) { autoFit.toggle(); onToast?(autoFit ? "铺满：开" : "完整画面") })
        }
        return out
    }

    private func rateTitle(_ r: Double) -> String { r == 1 ? "正常速度" : String(format: "%g 倍速", r) }

    /// 「更多」：转发 / 不感兴趣 / 下载 → 铺满宽度 / 倍速 / 静音 / 听书 / 自动连播 → 发弹幕 → 设置。
    @ViewBuilder
    private func moreMenu(_ fg: Color) -> some View {
        Menu {
            ControlGroup {
                if offlinePlayback?.onlineActionsAllowed == false {
                    Button("复制链接", systemImage: "link") {
                        DYCopyVideoLink.copy(item)
                        onToast?("链接已复制")
                    }
                } else {
                    DYForwardMenu(item: item, bridge: bridge, foreground: fg)
                }
                if let onDislike {
                    Button("不感兴趣", systemImage: "hand.thumbsdown") { onDislike() }
                        .accessibilityIdentifier("douyin.dislike")
                }
                Button {
                    save()
                } label: {
                    Label(saving ? "保存中…" : "下载", systemImage: "arrow.down.to.line")
                }
                .disabled(saving)
                .accessibilityIdentifier("douyin.save")
            }
            // 表层：铺满宽度 / 倍速 / 静音 / 听书 / 自动连播。其余全局偏好都在设置页，不重复。
            Section {
                if item.images.isEmpty, DYVideoFit.showsLabeledControl(on: .upstreamMore) {
                    Toggle(isOn: $autoFit) {
                        Label(DYVideoFit.title, systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .accessibilityIdentifier(DYVideoFit.moreIdentifier)
                }
                Menu {
                    Picker("倍速", selection: Binding(
                        get: { playbackRate },
                        set: { r in playbackRate = r; onToast?(rateTitle(r)) })) {
                        ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { r in Text(rateTitle(r)).tag(r) }
                    }
                } label: {
                    Label("倍速 · \(playbackRate == playbackRate.rounded() ? String(format: "%.0f", playbackRate) : String(format: "%g", playbackRate))×", systemImage: "speedometer")
                }
                .accessibilityIdentifier("douyin.quick.speed")
                Toggle(isOn: $muted) { Label("静音", systemImage: "speaker.slash") }
                    .accessibilityIdentifier("douyin.quick.muted")
                Toggle(isOn: $bgPlay) { Label("听书模式（后台播放）", systemImage: "headphones") }
                    .accessibilityIdentifier("douyin.quick.bgplay")
                Toggle(isOn: $autoNext) { Label("自动连播", systemImage: "play.square.stack") }
                    .accessibilityIdentifier("douyin.quick.autonext")
            }
            if bridge != nil {
                Button("稍后再看", systemImage: "clock") { addWatchLater() }
                    .accessibilityIdentifier("douyin.watchlater.add")
            }
            if onBack == nil {
                Button("沉浸模式", systemImage: "arrow.up.left.and.arrow.down.right") {
                    withAnimation(.easeOut(duration: 0.2)) { immersive.on = true }
                }
                .accessibilityIdentifier("douyin.immersive")
            }

            if item.images.isEmpty, bridge != nil {
                Button("发弹幕", systemImage: "text.bubble") {
                    dm.showInput = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { danmakuFocused = true }
                }
                .accessibilityIdentifier("douyin.danmaku.open")
            }
            moreExtras
        } label: {
            DYRailMoreLabel(tint: fg)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityIdentifier("douyin.more")
        .modifier(DYForwardPresentation(item: item, fromOfflineLibrary: usesOfflineFile,
                                        onVisibilityChanged: { shareCoversOfflineVideo = usesOfflineFile && $0 }))
    }

}

#if NEOX_DUO_APIS   // 只有 Xcode 27（iOS 27.1 SDK）能编译，CI 的 Xcode 26 编译不过
@available(iOS 27.1, *)
struct DYClassicVideoPage: View {
    @Environment(\.dyOfflineVideoPlayback) private var offlinePlayback
    private var usesOfflineFile: Bool { offlinePlayback?.inLibrary == true }
    @Environment(\.duoCleanScreen) private var cleanScreen
    @Environment(\.duoSystemBars) private var systemBars
    @Environment(\.toolbarVerticalEdge) private var verticalBarEdge
    @Environment(\.dyClassicBottomBar) private var bottomBar
    @Environment(\.duoInlineVideoNavigation) private var inlineNavigation
    @Environment(\.dyStacksLandscapeComments) private var stacksLandscapeComments
    @Environment(\.dyHingeClosed) private var hingeClosed
    @Environment(\.displayScale) private var displayScale
    @Environment(\.duoVisibleVideo) private var visibleVideo
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    private var lowersActionRail: Bool {
        bottomBar > 0 || systemBars && ((stacksLandscapeComments && !hingeClosed)
            || (!DYDuoMetrics.isDuoHardware && vSize == .regular))
    }
    private var railWidth: CGFloat { hSize == .compact ? 50 : 54 }
    private var chromeSidePadding: CGFloat { 12 }
    private var videoWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
    }

    // Full-bleed ancestors can report zero insets; use the containing window as a fallback.
    private var systemColumnInset: CGFloat {
        max(insets.trailing, videoWindow?.safeAreaInsets.right ?? 0)
    }
    private var actionRailTrailingPadding: CGFloat {
        guard !inlineNavigation, bottomBar == 0 else { return chromeSidePadding }
        // Follow the runtime system column, including the existing optical inset
        // used by Duo chrome. The column midpoint includes the outer side margin.
        return max(chromeSidePadding, systemColumnInset / 2 - railWidth / 2
                   + theme.media.expandedRailOpticalInset)
    }
    private var mediaBottomInset: CGFloat {
        // A vertical system toolbar already occupies the side column. After
        // rotation NavigationStack can retain its previous bottom-bar inset;
        // only the physical home-indicator inset belongs below this video.
        bottomBar > 0 ? bottomBar + 4
            : systemBars && verticalBarEdge != nil ? DYDuoMetrics.windowBottomInset : insets.bottom
    }
    private var contentInsets: EdgeInsets {
        guard systemBars else { return EdgeInsets() }
        let left = DYDuoMetrics.windowLeftInset   // 缓存值，body 里别同步问窗口（AttributeGraph 环）
        // The 24 pt edge tuck is for the trailing Duo column. Restore the
        // complete system bottom inset when tabs become horizontal in portrait.
        let bottom = bottomBar > 0 ? 0 : verticalBarEdge == nil && !inlineNavigation ? min(insets.bottom, 24) : 0
        if bottomBar > 0 { return EdgeInsets(top: 0, leading: max(insets.leading, left), bottom: 0, trailing: 0) }
        return EdgeInsets(top: 0, leading: max(insets.leading, left),
                          bottom: bottom, trailing: inlineNavigation ? 0 : max(systemColumnInset, railWidth + chromeSidePadding))
    }
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dyExpandVideoCaption) private var expandVideoCaption
    @Environment(\.dyInlineCommentVisible) private var inlineCommentVisible
    let item: DYAweme
    let isCurrent: Bool
    let insets: EdgeInsets
    let resume: Double?
    let liked: Bool
    let collected: Bool
    let onLike: () -> Void
    let onCollect: () -> Void
    let onDoubleTap: () -> Void
    let onComments: () -> Void
    let onAuthor: () -> Void
    let onSavePosition: (Double) -> Void
    let preloader: DYPreloader
    let bridge: DouyinBridge?
    let onToast: ((String) -> Void)?
    /// 只有推荐流传：关注 / 搜索 / 我的 里不显示「不感兴趣」
    let onDislike: (() -> Void)?
    /// 播完切下一条（「自动连播」打开才生效）
    var onEnded: (() -> Void)? = nil
    var onShowFollowing: (() -> Void)? = nil
    var onNavigateLeft: (() -> Void)? = nil
    var onChannelDrag: ((CGFloat, CGFloat) -> Void)? = nil
    var onChannelDragEnd: ((CGFloat, CGFloat, CGFloat, Bool) -> Void)? = nil
    /// 已裁成圆形的头像（只在头像加载完时画一次；以前每次 body 重算都重画两遍，滑动时主线程掉帧）
    @State private var authorImage: UIImage?
    @State private var followedOverride: Bool?
    @State private var followBusy = false
    private var authorFollowed: Bool { followedOverride ?? ((item.author.follow ?? 0) > 0) }
    private var followStates: AnyPublisher<[String: Bool], Never> {
        bridge?.$authorFollowStates.eraseToAnyPublisher() ?? Just([:]).eraseToAnyPublisher()
    }
    @Environment(\.ddScale) private var ui
    @AppStorage("douyin_autoplay_v1") private var autoNext = false
    @State private var heart = false
    @State private var showShare = false
    @State private var showOptions = false
    /// 从「视频设置 → 全部开关」进来时的功能中心
    @State private var showFeatures = false
    @FocusState private var danmakuFocused: Bool
    @StateObject private var dm = DYDanmakuModel()
    @AppStorage(DYVideoFit.preferenceKey) private var autoFit = true
    @AppStorage("douyin_danmaku_v1") private var danmakuOn = true
    /// 右侧控制区按住任何位置都加速（对齐抖音）：它们盖在手势层之上或在系统栏里，由这个对象转给播放器。
    @StateObject private var boost = DYBoostControl()

    init(item: DYAweme, isCurrent: Bool, insets: EdgeInsets, resume: Double?, liked: Bool, collected: Bool,
         onLike: @escaping () -> Void, onCollect: @escaping () -> Void, onDoubleTap: @escaping () -> Void,
         onComments: @escaping () -> Void, onAuthor: @escaping () -> Void, onSavePosition: @escaping (Double) -> Void,
         preloader: DYPreloader, bridge: DouyinBridge? = nil, onToast: ((String) -> Void)? = nil,
         onDislike: (() -> Void)? = nil,
         onEnded: (() -> Void)? = nil,
         onShowFollowing: (() -> Void)? = nil, onNavigateLeft: (() -> Void)? = nil,
         onChannelDrag: ((CGFloat, CGFloat) -> Void)? = nil,
         onChannelDragEnd: ((CGFloat, CGFloat, CGFloat, Bool) -> Void)? = nil) {
        self.item = item; self.isCurrent = isCurrent; self.insets = insets; self.resume = resume
        self.liked = liked; self.collected = collected
        self.onLike = onLike; self.onCollect = onCollect; self.onDoubleTap = onDoubleTap
        self.onComments = onComments; self.onAuthor = onAuthor; self.onSavePosition = onSavePosition
        self.preloader = preloader; self.bridge = bridge; self.onToast = onToast
        self.onDislike = onDislike
        self.onEnded = onEnded
        self.onShowFollowing = onShowFollowing
        self.onNavigateLeft = onNavigateLeft
        self.onChannelDrag = onChannelDrag
        self.onChannelDragEnd = onChannelDragEnd
    }

    var body: some View {
        let fg = theme.media.onMedia.color(for: scheme)
        ZStack(alignment: .bottomLeading) {
            if item.images.isEmpty,
               let source = usesOfflineFile ? offlinePlayback?.localURL() : item.play.flatMap(URL.init(string:)) {
                // 只用「整条缓存」或「在线流」：不再走头部缓存 + 接续（那一下切换必然闪/卡）
                // 注意：不要拿「预存的第一段」起播——半截 MP4 的样本表指向文件尾，
                // AVFoundation 会直接报 -11828（实测长横屏视频因此黑屏 14–28 秒）。
                // 长视频：整条缓存好了本地播，没缓存好就走重定向地址流播（1–2 秒起播）。
                let url = usesOfflineFile ? source : (DYVideoCache.localURL(item.id) ?? source)
                // 复用播放器：左右切换作者/关注、双击点赞、分区长按、竖滑切视频、底部拖动进度及 VLC 兜底
                PlayerPage.external(id: item.id, title: item.desc, url: url, durationSec: item.duration,
                                    isActive: isCurrent, topInset: insets.top, bottomInset: mediaBottomInset + (bottomBar > 0 ? 14 : 0),
                                    resumePosition: resume, compactChrome: true,
                                    preparedPlayer: usesOfflineFile ? nil : { preloader.take(item.id) },
                                    returnPlayer: usesOfflineFile ? nil : { preloader.giveBack(item.id, $0) },
                                    onEnded: autoNext ? onEnded : nil,
                                    onDoubleTap: {
                                        onDoubleTap()
                                        heart = true
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { heart = false }
                                    },
                                    onSavePosition: onSavePosition, onClose: {}, fillWidth: autoFit,
                                    onFillWidthChange: { autoFit = $0 },
                                    danmaku: danmakuOn ? dm.items : [],
                                    altURL: usesOfflineFile ? nil : source,
                                    quality: item.q,
                                    fastURL: usesOfflineFile ? nil : item.playFast.flatMap(URL.init(string:)),
                                    posterURL: usesOfflineFile ? nil : item.cover.flatMap(URL.init(string:)),
                                    videoAspect: item.videoAspect,
                                    headEndSeconds: nil,
                                    continuationURL: nil,
                                    onSwipeLeft: onChannelDrag == nil && !cleanScreen ? { (onNavigateLeft ?? onAuthor)() } : nil,
                                    onSwipeRight: onChannelDrag == nil && !cleanScreen ? { onShowFollowing?() } : nil,
                                    onContextMenu: { if !cleanScreen { showOptions = true } },
                                    boost: boost,
                                    onHorizontalDrag: cleanScreen ? nil : onChannelDrag,
                                    onHorizontalDragEnd: cleanScreen ? nil : onChannelDragEnd)
                    .environment(\.duoContentInsets, contentInsets)
                    .environment(\.dyUsesClassicVideoLayout, true)
            } else if usesOfflineFile {
                DDContentUnavailable("这个离线视频已移除", systemImage: "airplane")
            } else {
                // 图集也要有背景音乐（原来只翻图、没声音）
                DYImageGallery(images: item.images,
                               musicURL: item.musicURL.flatMap(URL.init(string:)),
                               isActive: isCurrent,
                               muted: DYGalleryAudio.globalMuted,
                               hidesIndex: cleanScreen,
                               onDoubleTap: {
                                   onDoubleTap()
                                   heart = true
                                   DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { heart = false }
                               })
            }

            if heart && !cleanScreen {
                Image(systemName: "heart.fill")
                    .font(.system(size: theme.typography.pointSize(.splash)))
                    .scaleEffect(1.7)
                    .foregroundStyle(theme.status.danger.color(for: scheme))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.scale.combined(with: .opacity))
                    .allowsHitTesting(false)
            }

            if !cleanScreen && !inlineCommentVisible {
                info(fg)
                    .frame(maxWidth: bottomBar > 0 ? 560 : .infinity, alignment: .leading)
                    .padding(.trailing, bottomBar > 0 ? railWidth + chromeSidePadding * 2 : 0)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, chromeSidePadding)
                    .padding(contentInsets)
                    .padding(.bottom, DYDuoMetrics.mediaBottomPadding(mediaBottomInset) + (item.images.isEmpty ? 16 * ui : 16) + (bottomBar > 0 ? 14 : 0))
            }
        }
        .overlay(alignment: .trailing) {
            if !cleanScreen && !inlineCommentVisible && !inlineNavigation && (!systemBars || verticalBarEdge == nil || bottomBar > 0) {
                let rail = actionCapsule(fg)
                    .modifier(DYRailReservedNudge())
                    .padding(.trailing, actionRailTrailingPadding)
                if lowersActionRail {
                    GeometryReader { viewport in
                        let viewportBottom = viewport.frame(in: .global).maxY
                        let windowBottom = videoWindow?.bounds.maxY ?? viewportBottom
                        // Keep the rail beside the description and clear of the home dock.
                        let bottomPadding = max(0, viewportBottom - windowBottom + 96) + bottomBar
                        rail.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            .padding(.bottom, bottomPadding)
                    }
                } else {
                    rail
                }
            }
        }
        .preference(key: DYActiveVideoActionsKey.self,
                    value: systemBars && isCurrent && !inlineNavigation ? toolbarActions(fg) : nil)
        .preference(key: DYTouchpadActionsKey.self,
                    value: isCurrent && !inlineNavigation ? DYTouchpadActions(id: item.id, view: AnyView(actions(fg).padding(.vertical, 8).ddMediaGlassCapsule())) : nil)
        .overlay(alignment: .bottom) {
            if dm.showInput { DYDanmakuBar(model: dm, focused: $danmakuFocused, onSend: sendDanmaku).padding(.bottom, max(insets.bottom, 0) + 4) }
        }
        .ddSensoryFeedback(.impact(weight: .light), trigger: liked) { old, new in !old && new }
        .dyBottomSheet(isPresented: $showShare, kind: .share) {
            DYForwardScreen(item: item, fromOfflineLibrary: usesOfflineFile,
                            onlineActionsAllowed: offlinePlayback?.onlineActionsAllowed != false)
        }
        .dyBottomSheet(isPresented: $showOptions, kind: .options) {
            DYVideoOptionsPanel(onDislike: onDislike, onSendDanmaku: bridge == nil ? nil : {
                dm.showInput = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { danmakuFocused = true }
            }, onWatchLater: bridge == nil ? nil : { addWatchLater() },
               onOpenFeatures: { showFeatures = true })
        }
        .sheet(isPresented: $showFeatures) { NavigationStack { DYFeatureCenterScreen() } }
        .onAppear { if isCurrent { publishVisible() } }
        .ddOnChange(of: isCurrent) { _, active in if active { publishVisible() } }
        .onReceive(followStates) { states in
            followedOverride = states[item.author.secUid ?? ""] ?? states[item.author.uid ?? ""]
        }
        .task(id: item.author.avatar) {
            guard let url = item.author.avatar.flatMap(URL.init(string:)) else { authorImage = nil; return }
            let image = await ImageCache.shared.load(url)
            guard !Task.isCancelled else { return }
            authorImage = image.map(circularAvatar)
        }
        .animation(.snappy, value: heart)
        .ddOnChange(of: isCurrent) { _, c in if !c { dm.showInput = false } }
        // 弹幕：轮到这条时才拉（一次拉整条视频的）——共用 DYDanmakuModel
        .task(id: isCurrent) { await dm.load(item, isCurrent: isCurrent, bridge: bridge) }
    }

    private func sendDanmaku() {
        Task { if await dm.send(item, bridge: bridge, onToast: onToast) { danmakuFocused = false } }
    }

    /// 只有关注流需要把「当前可见视频」报给根视图（评论/标签用）；推荐流根视图自己有 currentID。
    /// 同一条不重复写，避免翻页时根视图多重算一轮。
    /// 加入稍后再看。抖音确认了才提示成功。
    private func addWatchLater() {
        guard let bridge else { return }
        Task {
            do {
                switch try await bridge.addWatchLater(item.id) {
                case .ok: onToast?("已加入稍后再看")
                case .notLoggedIn: onToast?("抖音未登录")
                case .failed(let why): onToast?("没加进去：" + why)
                }
            } catch { onToast?("没加进去：" + error.localizedDescription) }
        }
    }

    private func publishVisible() {
        guard visibleVideo.wrappedValue?.id != item.id else { return }
        visibleVideo.wrappedValue = item
    }

    /// 作者、文案、元数据、音乐；音乐贴近进度条，作者头像归入互动栏。
    private func info(_ fg: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if let product = item.product { DYProductPill(product: product, foreground: fg) }
            Button(action: onAuthor) {
                Text("@" + item.author.name).font(.headline.weight(.bold))
                    .foregroundStyle(fg).lineLimit(1)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("douyin.author")
            if !item.desc.isEmpty {
                DYClassicExpandableTitle(text: item.desc, foreground: fg.opacity(0.9),
                                  secondary: fg.opacity(0.7), hashtagNames: item.hashtagNames ?? [],
                                  onExpand: expandVideoCaption.map { open in { open(item) } })
            }
            DYWorkMetadataText(item: item, active: isCurrent)
                .font(.caption2.weight(.regular))
                .foregroundStyle(fg.opacity(0.62))
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if !item.music.isEmpty {
                Label(item.music, systemImage: "music.note")
                    .font(.caption2).lineLimit(1)
                    .foregroundStyle(fg.opacity(0.54))
                    .accessibilityIdentifier("douyin.video.music")
            }
        }
        .themeShadow(.mediaLabel)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("douyin.video.info")
    }

    private var authorButton: some View {
        DYAuthorAvatarControl(image: authorImage, name: item.author.name,
                              onAuthor: guardedAuthor, follow: followBadge)
            .frame(width: DYRailCapsule.width)
    }

    private var followBadge: AnyView? {
        guard bridge != nil, !authorFollowed,
              item.author.uid?.isEmpty == false || item.author.secUid?.isEmpty == false else { return nil }
        return AnyView(Button {
            guard !boost.blocksTap else { return }
            Task { await followAuthor() }
        } label: {
            DYAuthorFollowMark(followed: false, busy: followBusy)
            .frame(width: 28, height: 28).contentShape(Circle())
        }
        .buttonStyle(.plain).disabled(followBusy)
        .accessibilityLabel("关注 " + item.author.name)
        .accessibilityIdentifier("douyin.author.followBadge"))
    }

    private func followAuthor() async {
        guard let bridge, !followBusy, !authorFollowed else { return }
        followBusy = true
        defer { followBusy = false }
        do {
            if let failure = try await bridge.followVideoAuthor(item.author) { onToast?(failure) }
        } catch { onToast?("关注失败：" + error.localizedDescription) }
    }

    private func actionCapsule(_ foreground: Color) -> some View {
        actions(foreground)
            .padding(.vertical, 8)
            .frame(width: DYRailCapsule.width)
            .ddMediaGlassCapsule()
            .frame(width: DYRailCapsule.columnWidth)
            .modifier(DYHoldBoostArea(control: item.images.isEmpty ? boost : nil))
    }

    private func toolbarActions(_ fg: Color) -> DYVideoToolbarActions {
        DYVideoToolbarActions(
            avatarImage: authorImage, authorName: item.author.name,
            onAuthor: guardedAuthor, follow: followBadge,
            like: AnyView(railItem(liked ? "heart.fill" : "heart", DYFormat.count(item.stats.digg + (liked ? 1 : 0)),
                                  tint: liked ? theme.status.danger.color(for: scheme) : fg, "douyin.like", onLike)),
            comments: AnyView(railItem("ellipsis.bubble", DYFormat.count(item.stats.comment), tint: fg, "douyin.comments", onComments)),
            collect: AnyView(railItem(collected ? "star.fill" : "star", DYFormat.count(item.stats.collect + (collected ? 1 : 0)),
                                     tint: collected ? theme.status.warning.color(for: scheme) : fg, "douyin.collect", onCollect)),
            share: AnyView(railItem("arrowshape.turn.up.right", DYFormat.count(item.stats.share), tint: fg, "douyin.share") { showShare = true }),
            boost: item.images.isEmpty ? boost : nil
        )
    }

    private func circularAvatar(_ image: UIImage) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = displayScale
        return UIGraphicsImageRenderer(size: CGSize(width: 36, height: 36), format: format).image { _ in
            let rect = CGRect(x: 1, y: 1, width: 34, height: 34)
            UIBezierPath(ovalIn: rect).addClip()
            let ratio = max(rect.width / max(image.size.width, 1), rect.height / max(image.size.height, 1))
            let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
            image.draw(in: CGRect(x: 18 - size.width / 2, y: 18 - size.height / 2, width: size.width, height: size.height))
            UIColor.white.setStroke()
            UIBezierPath(ovalIn: rect).stroke()
        }.withRenderingMode(.alwaysOriginal)
    }

    /// One set of actions for the current work. Home hosts it above the native
    /// tab selector; standalone work players retain their per-page controls.
    private func actions(_ fg: Color) -> some View {
        VStack(spacing: theme.media.actionItemSpacing) {
            authorButton
            railItem(liked ? "heart.fill" : "heart", DYFormat.count(item.stats.digg + (liked ? 1 : 0)),
                     tint: liked ? theme.status.danger.color(for: scheme) : fg, "douyin.like", onLike)
            railItem("ellipsis.bubble", DYFormat.count(item.stats.comment), tint: fg, "douyin.comments", onComments)
            railItem(collected ? "star.fill" : "star", DYFormat.count(item.stats.collect + (collected ? 1 : 0)),
                     tint: collected ? theme.status.warning.color(for: scheme) : fg, "douyin.collect", onCollect)
            railItem("arrowshape.turn.up.right", DYFormat.count(item.stats.share), tint: fg, "douyin.share") { showShare = true }
        }
        .foregroundStyle(fg)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("douyin.video.actions")
    }

    /// 长按加速后松手不进作者页。
    private func guardedAuthor() { if !boost.blocksTap { onAuthor() } }

    private func railItem(_ icon: String, _ text: String, tint: Color, _ id: String, _ act: @escaping () -> Void) -> some View {
        Button(action: { if !boost.blocksTap { act() } }) {
            VStack(spacing: 2) {
                Image(systemName: icon)
                    .font(.system(size: theme.media.actionGlyphSize, weight: .regular, design: .rounded))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 34)
                if !text.isEmpty {
                    Text(text).font(.caption2.weight(.medium)).monospacedDigit()
                        .foregroundStyle(theme.media.onMediaSecondary.color(for: scheme))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            .frame(width: DYRailCapsule.width, height: text.isEmpty ? 36 : 50, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((id == "douyin.like" ? "点赞" : id == "douyin.comments" ? "评论" : id == "douyin.collect" ? "收藏" : "分享") + "，" + text)
        .accessibilityIdentifier(id)
    }

}
#endif
