import SwiftUI
import WebKit
import CryptoKit
import NeoxCore


struct DYMessagesScreen: View {
    @Environment(\.dismiss) private var dismissRoot
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(DDChromeMode.key) private var chromeModeRaw = DDChromeMode.classic.rawValue
    let bridge: DouyinBridge
    var onClose: (() -> Void)? = nil
    /// 右侧栏底部「我的」：给了 mineContent 就在信息页里原地切换（不跳页）；只给 onMine 则交外层处理
    var onMine: (() -> Void)? = nil
    /// 「我的」页内容（简洁/极简模式：跟信息页融合，共用右侧栏，点返回回到信息）
    var mineContent: AnyView? = nil
    /// 打开时先显示哪一页：点「我的」进来就是「我的」，点「信息」进来就是信息
    var startsOnMine = false
    @State private var showingMine = false
    /// 「我的」第一次切过去后就常驻（隐藏而不销毁），之后信息 ⇄ 我的来回切不再重建、不重拉资料和作品
    @State private var mineMounted = false
    let onWeb: (URL) -> Void
    var forwardedShare: DYForwardReceipt? = nil

    @State private var navigation = DYMessageNavigation()
    @State private var visitedRoutes: Set<DYMsgRoute> = []
    @State private var openingChat: String?
    /// 网页 DOM 真的切到这条会话了没有：没切之前用原生遮罩盖住，避免闪一下会话列表
    @State private var chatDOMReady = true
    /// 上次离开这条会话时截的聊天画面：网页切会话期间先铺这张，像微信一样点进去立刻有内容
    @State private var chatPlaceholder: UIImage?
    /// 最近一次打开会话有没有用上快照（给 UI 测试读；转场很快，测试抓不到那一下的遮罩）
    @State private var lastOpenUsedSnapshot = false
    @State private var chatSurfaceActive = false
    @State private var sidebarVisible = false
    @AppStorage("douyin_message_sidebar_fraction_v1") private var sidebarFraction = 0.36
    @State private var sidebarWidth: CGFloat = 320
    @State private var messageSize: CGSize = .zero
    @State private var messageTopInset: CGFloat = 0
    @State private var isHalfFolded = false
    @StateObject private var composer = DYChatComposerModel()
    /// 原生聊天记录（DYNativeChat.enabled 时代替网页显示）
    @StateObject private var nativeChat = DYNativeChatModel()
    /// 原生输入框实际高度（多行时会长高）：原生消息列表底部留白跟着它
    @State private var composerBarHeight: CGFloat = 56
    /// 原生聊天：后台接输入框的任务（离开会话即取消，不挡界面）
    @State private var composerAttach: Task<Void, Never>?
    /// 后台私信网页没接上输入框（会话 id）：显示「重试」而不是一直转圈
    @State private var composerAttachFailed: String?
    /// 键盘在屏幕上的位置（没弹出时为 nil）与聊天窗格的位置：算键盘盖住聊天窗格多少。
    /// 系统自带的键盘避让在这里只让出一小截（真机 / 模拟器都是输入框和最后几条消息被键盘盖住），
    /// 所以按键盘的真实位置把没让够的部分补上。
    @State private var keyboardFrame: CGRect?
    @State private var chatPaneFrame = CGRect.zero
    /// 右侧栏所在容器的高度：键盘弹出会被缩掉一截，贴底排的栏就跟着上移。
    /// 记下没键盘时的高度，缩掉多少补回多少，栏就待在原地。
    /// 底部安全区高度（home 条那段）
    private var keyboardBottomInset: CGFloat {
        chatModel.web?.window?.safeAreaInsets.bottom ?? 0
    }

    private var chatKeyboardOverlap: CGFloat {
        guard navigation.isChat, let keyboardFrame else { return 0 }
        return DYLiveKeyboardLayout.overlap(viewportMinY: chatPaneFrame.minY, viewportMaxY: chatPaneFrame.maxY,
                                            keyboardMinY: keyboardFrame.minY, keyboardMaxY: keyboardFrame.maxY)
    }
    private func noteKeyboard(_ note: Notification, hidden: Bool = false) {
        var frame = hidden ? nil : (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect)
        // 通知里是屏幕坐标，聊天窗格量的是窗口坐标：iPad 分屏 / 台前调度时窗口不在屏幕原点，要换算
        if let screenFrame = frame, let window = chatModel.web?.window {
            frame = window.convert(screenFrame, from: window.screen.coordinateSpace)
        }
        let next = frame.flatMap { $0.height > 1 ? $0 : nil }
        guard next != keyboardFrame else { return }
        let duration = (note.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? Double) ?? 0.25
        withAnimation(.easeOut(duration: min(max(duration, 0.12), 0.35))) { keyboardFrame = next }
        DYLiveModel.log("DDCHATKB keyboard=\(next.map { "\(Int($0.minY))-\(Int($0.maxY))" } ?? "none") pane=\(Int(chatPaneFrame.minY))-\(Int(chatPaneFrame.maxY)) lift=\(Int(chatKeyboardOverlap))")
    }
    @State private var chatAuthor: DYAweme.Author?
    @State private var showChatOptions = false
    @State private var changingConversation: String?
    @State private var deletingConversation: DYConversationRow?
    /// 长按聊天里某条消息后，网页脚本给它打的记号
    @State private var deletingMessageToken: String?
    @State private var actionError: String?
    @State private var openedFromShare = false
    @State private var shareOpenFailed = false
    @State private var shareOpenAttempt = 0
    @State private var handledShareRequest = ""
    private var keepsSharedChatDock: Bool { openedFromShare && chromeModeRaw == DDChromeMode.duoClassic.rawValue }
    private var compactSidebar: Bool { sidebarVisible && sidebarWidth < 250 }
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @StateObject private var chatModel = DYMessageCache.shared.chatModel
    @State private var viewedGroups: [DYMsgRoute: Set<Int>] = [:]
    @State private var conversations: [DYConversationRow] = []
    @ObservedObject private var cache = DYMessageCache.shared
    private var selectedChat: DYConversationRow? { cache.selectedChat }
    @State private var chatStatus = "正在加载私信…"
    /// 「加载更多会话」进行中 / 网页列表已翻到底
    @State private var loadingMoreConversations = false
    @State private var conversationsExhausted = false
    @State private var autoLoadedMore = false
    /// 聊天里点朋友分享的视频 → 原生播放器（网页 ddMsg 通道触发）
    @State private var videoPlay: DYMessagePlay?
    /// 私信里点开的图片（原生看大图）
    @State private var photo: DYPhotoViewerTarget?
    /// 顶部头像栏 = 朋友（互相关注），来自 familiar/atlist，不是粉丝
    @State private var friends: [DYFriend] = []
    @State private var counts: [Int: Int] = [:]
    @State private var recent: [DYNotice] = []
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        let _ = DYMessageOpenProbe.built()
        NavigationStack {
            GeometryReader { safeGeometry in
                messageContent
                    .ddOnChange(of: safeGeometry.safeAreaInsets.top, initial: true) { _, value in messageTopInset = value }
                    .onAppear { if startsOnMine, mineContent != nil { showingMine = true } }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("douyin.messages.root")
                    .modifier(DYSystemTabBar(hidden: !sidebarVisible && navigation.hasDetail && !keepsSharedChatDock,
                                             owner: onClose == nil ? .messages : nil))
                    .ignoresSafeArea(.container, edges: keepsSharedChatDock ? [.top] : [.top, .bottom])
                    .navigationTitle("")
                    .navigationBarTitleDisplayMode(.inline)
                    .backgroundPreferenceValue(DYMessageRowBoundsKey.self) { bounds in
                        GeometryReader { geo in
                            if !sidebarVisible && !navigation.hasDetail, let viewport = bounds["viewport"] {
                                let visible = geo[viewport]
                                ForEach(friendConversations.filter { $0.isPinned == true }) { row in
                                    if let anchor = bounds[row.id] {
                                        let rect = geo[anchor].intersection(visible)
                                        if !rect.isNull, rect.height > 0 {
                                            theme.messages.pinnedRow
                                                .frame(width: geo.size.width, height: rect.height)
                                                .position(x: geo.size.width / 2, y: rect.midY)
                                        }
                                    }
                                }
                            }
                        }
                        .ignoresSafeArea(.container, edges: .horizontal)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    .background {
                        GeometryReader { _ in
                            if sidebarVisible {
                                Rectangle().fill(.ultraThinMaterial).overlay(theme.messages.sidebarTint)
                                    .frame(width: sidebarWidth)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .ignoresSafeArea(.all, edges: [.top, .bottom])
                            } else if !navigation.hasDetail {
                                theme.messages.sidebarTint.ignoresSafeArea()
                            }
                        }
                    }
                    .ddToolbarBackgroundVisibilityHidden()
                    .ddScrollEdgeEffectHidden(true, for: .all)
                    .toolbar {
                        // iOS 27.1+ 简洁/极简：返回 / 分类 / 更多 / 我的 全在自绘右侧栏（messageRail），样式和位置跟视频页右侧栏一致。
                        // 经典模式：系统竖栏本身有 我的/消息/首页 Tab，再画一根栏会叠在同一列 →
                        // 返回、分类、更多改成系统竖栏里的项，由系统跟 Tab 一起排（同视频页经典模式），「我的」用系统 Tab 那个。
                        #if NEOX_DUO_APIS   // 只有 Xcode 27（iOS 27.1 SDK）能编译，CI 的 Xcode 26 编译不过
                        if #available(iOS 27.1, *), isClassicChrome {
                            if navigation.hasDetail {
                                ToolbarItem(placement: .primaryAction) { detailBackButton }
                                    .axisBehavior(.verticalPreferred)
                                    .visibilityPriority(.high)
                            }
                            ToolbarItem(placement: .bottomBar) { DYVerticalBarOnly { classicCategoryCapsule } }
                                .sharedBackgroundVisibility(.hidden)
                                .axisBehavior(.verticalPreferred)
                                .visibilityPriority(.high)
                        }
                        #endif
                        if #unavailable(iOS 27.1) {
                            if !navigation.hasDetail && (chromeModeRaw != DDChromeMode.duoClassic.rawValue || onClose != nil) {
                                ToolbarItem(placement: .cancellationAction) { rootBackButton }
                            }
                            if navigation.hasDetail {
                                ToolbarItem(placement: .cancellationAction) { detailBackButton }
                            }
                        }
                        if navigation.isChat {
                            if #unavailable(iOS 27.1) {
                                ToolbarItem(placement: .primaryAction) { chatOptionsButton }
                            }
                        }
                    }
            }
            .ignoresSafeArea(.keyboard)   // 键盘不给这一层减高度：右侧栏是贴底排的，减高度就整列上移

        }
        .overlay {
            if openingChat == "forwarded-share", let forwardedShare {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("正在打开“\(forwardedShare.contact.name)”")
                }
                .padding(24).ddGlassEffect(.regular, in: RoundedRectangle(cornerRadius: 20))
            }
        }
        .alert("暂未打开会话", isPresented: $shareOpenFailed) {
            Button("重试") { shareOpenAttempt += 1 }
            Button("返回", role: .cancel) { onClose?() }
        } message: { Text("会话可能还在同步，请稍后重试。重试只打开聊天，不会再次发送。") }
        .task(id: "\(forwardedShare?.id.uuidString ?? "")-\(shareOpenAttempt)") {
            guard let forwardedShare else { return }
            let request = "\(forwardedShare.id.uuidString)-\(shareOpenAttempt)"
            guard handledShareRequest != request else { return }
            await openSharedConversation(forwardedShare)
            if !Task.isCancelled { handledShareRequest = request }
        }
        .alert("操作未完成", isPresented: Binding(get: { actionError != nil }, set: { if !$0 { actionError = nil } })) {
            Button("好", role: .cancel) { actionError = nil }
        } message: { Text(actionError ?? "请稍后重试") }
        .alert("删除这条会话？", isPresented: Binding(get: { deletingConversation != nil }, set: { if !$0 { deletingConversation = nil } })) {
            Button("删除", role: .destructive) {
                if let row = deletingConversation { Task { await changeConversation(row, action: .delete) } }
                deletingConversation = nil
            }
            Button("取消", role: .cancel) { deletingConversation = nil }
        } message: { Text("会话将从消息列表移除。") }
        .alert("删除这条消息？", isPresented: Binding(get: { deletingMessageToken != nil }, set: { if !$0 { deletingMessageToken = nil } })) {
            Button("删除", role: .destructive) {
                if let token = deletingMessageToken { Task { await deleteChatMessage(token) } }
                deletingMessageToken = nil
            }
            Button("取消", role: .cancel) { deletingMessageToken = nil }
        }
        .task(id: navigation.chatID) {
            guard let id = navigation.chatID else { return }
            while !Task.isCancelled, navigation.chatID == id {
                if let web = chatModel.web, let snapshot = await DYChatWebBridge.snapshot(web, headerInset: messageTopInset + 72),
                   !Task.isCancelled, snapshot.id == id, navigation.chatID == id {
                    composer.setAccountScope(cache.accountScope)
                    await composer.refresh(web: web, id: id)
                    if !DYNativeChat.enabled { await DYChatWebBridge.keepBottomAnchored(web) }
                    if var row = cache.selectedChat, row.id == id, row.streak != snapshot.streak {
                        row.streak = snapshot.streak
                        cache.selectedChat = row
                        updateConversation(row)
                    }
                }
                do { try await Task.sleep(for: .seconds(composer.isEditing ? 2 : 1)) } catch { return }
            }
        }
        .ddOnChange(of: navigation.chatID) { _, id in
            if id == nil { composer.disconnect(); nativeChat.close(); composerAttach?.cancel(); composerAttach = nil; composerAttachFailed = nil }
        }
        .onAppear {
            composer.onSent = { [weak nativeChat] text in
                guard DYNativeChat.enabled, let nativeChat else { return }
                nativeChat.appendLocal(text)
                nativeChat.bumpPolling()
                Task { try? await Task.sleep(for: .milliseconds(600)); await nativeChat.refreshLatest() }
            }
            composer.onImageSent = { [weak nativeChat] in
                guard DYNativeChat.enabled, let nativeChat else { return }
                nativeChat.bumpPolling()
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    await nativeChat.refreshLatest()
                    try? await Task.sleep(for: .seconds(2))
                    await nativeChat.refreshLatest()
                }
            }
        }
        .ddOnChange(of: cache.accountScope) { _, scope in composer.setAccountScope(scope) }
        .onAppear {
            if let row = selectedChat { navigation.openChat(row.id, from: navigation.category) }
            else if navigation.isChat { _ = navigation.back() }
        }
        .ddOnChange(of: cache.directRouteID) { _, id in
            if let id {
                navigation.openChat(id, from: nil)
            } else if navigation.isChat, cache.selectedChat == nil {
                _ = navigation.back()
            }
        }
        .onAppear { DYMessageOpenProbe.appeared() }
        .task { await loadRoot() }
        .task {
            // 网页聊天页 → App：点分享视频卡片跳原生播放（DouyinWebView 的 ddMsg 通道）
            if #available(iOS 27.1, *) { DYLiveModel.log("DDMSG layout=resizable") } else { DYLiveModel.log("DDMSG layout=legacy") }
            // 聊天里点对方头像/昵称：网页会整页跳 /user/<sec>（网页版主页）→ 拦下改开原生作者主页
            chatModel.onUserLink = { sec in
                Task { @MainActor in self.openUser(sec: sec) }
            }
            chatModel.onAppMessage = { json in
                guard let data = json.data(using: .utf8),
                      let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
                switch obj["type"] as? String {
                case "user":
                    guard let sec = obj["sec"] as? String, !sec.isEmpty else { return }
                    DYLiveModel.log("DDMSGUSER intercept click sec=\(sec.prefix(12))")
                    Task { @MainActor in self.openUser(sec: sec) }
                case "photo":
                    // 网络原图优先；拿不到原图时网页给的是内嵌 base64 缩略图（data:），也照样能看
                    let urls = ((obj["urls"] as? [String]) ?? []).compactMap(URL.init(string:))
                        .filter { ["https", "http", "data"].contains($0.scheme ?? "") }
                    let i = (obj["index"] as? NSNumber)?.intValue ?? 0
                    let shown: [Data?] = ((obj["shown"] as? [Any]) ?? []).map { v in
                        guard let s = v as? String, let comma = s.firstIndex(of: ",") else { return nil }
                        return Data(base64Encoded: String(s[s.index(after: comma)...]), options: .ignoreUnknownCharacters)
                    }
                    DYLiveModel.log("DDPHOTO open n=\(urls.count) i=\(i) src=\(obj["src"] as? String ?? "-") shown=\(shown.compactMap { $0?.count }.map(String.init).joined(separator: ",")) sizes=\(obj["sizes"] as? String ?? "-")")
                    guard !urls.isEmpty || shown.contains(where: { $0 != nil }) else { return }
                    let pics = urls.isEmpty ? shown.map { _ in URL(string: "data:,")! } : urls
                    Task { @MainActor in self.photo = DYPhotoViewerTarget(urls: pics, start: i, fallbacks: shown) }
                case "photo-miss":
                    DYLiveModel.log("DDPHOTO miss cls=\(obj["cls"] as? String ?? "-") box=\(obj["box"] as? String ?? "-")")
                case "preview-open", "preview-close":
                    DYLiveModel.log("DDCHATPREVIEW \(obj["type"] as? String ?? "-") why=\(obj["why"] as? String ?? "-") closed=\(obj["closed"] as? Bool ?? false)")
                case "msg-menu":
                    guard let token = obj["token"] as? String, !token.isEmpty else { return }
                    Task { @MainActor in self.deletingMessageToken = token }
                case "video":
                    guard let id = obj["id"] as? String, !id.isEmpty else { return }
                    Task { @MainActor in
                        do {
                            let item = try await self.bridge.awemeDetail(id)
                            self.videoPlay = DYMessagePlay(item: item)
                            DYLiveModel.log("DDMSGVIDEO jump \(id) kind=\(item.images.isEmpty ? "video" : "gallery\(item.images.count)")")
                        } catch {
                            DYLiveModel.log("DDMSGVIDEO detail fail \(id): \(error.localizedDescription)")
                        }
                    }
                case "video-miss":
                    // 抽不到 aweme_id 时回传卡片线索（类名 / 图片数 / 链接 / payload 类型 / HTML 片段），用来迭代选择器
                    let cls = obj["classes"] as? String ?? "-"
                    let imgs = (obj["images"] as? NSNumber)?.intValue ?? -1
                    let hrefs = (obj["hrefs"] as? [String])?.joined(separator: " ") ?? "-"
                    let awe = obj["aweType"] as? String ?? "-"
                    let keys = obj["keys"] as? String ?? "-"
                    let iid = obj["itemId"] as? String ?? "-"
                    DYLiveModel.log("DDVIDEOTAP miss cls=\(cls) img=\(imgs) awe=\(awe) id=\(iid) hrefs=\(hrefs) keys=\(keys)")
                    let chain = obj["chain"] as? String ?? "-"
                    let err = obj["err"] as? String ?? "-"
                    DYLiveModel.log("DDVIDEOTAP chain=\(chain) err=\(err)")
                    DYLiveModel.log("DDVIDEOTAP html " + String((obj["html"] as? String ?? "").prefix(400)))
                case "video-probe":
                    let classes = (obj["classes"] as? [String]) ?? []
                    DYLiveModel.log("DDVIDEOPROBE " + classes.joined(separator: " | "))
                default:
                    break
                }
            }
        }
        .dyPhotoViewer($photo)
        .fullScreenCover(item: $videoPlay) { p in
            // 信息里点开的分享视频：一关掉就把它的声音彻底收掉（见 DYListPlayer.hardStopOnDismiss）
            if p.items.isEmpty {
                DYListPlayer(bridge: bridge, title: p.item.desc.isEmpty ? "视频" : p.item.desc,
                             items: [p.item], start: 0, onAuthor: { _ in }, hardStopOnDismiss: true,
                             presentsAuthor: true)
            } else {
                DYChatWorkPlayer(bridge: bridge, play: p, chat: nativeChat)
            }
        }
        .sheet(item: $chatAuthor) { author in
            NavigationStack {
                DYAuthorScreen(bridge: bridge, author: author, onWeb: onWeb)
            }
        }
        .task {
            while !Task.isCancelled {
                if !navigation.isChat && openingChat == nil && changingConversation == nil && !loadingMoreConversations {
                    await readConversations()
                    // 主列表被陌生人挤空（粉丝私信多时前几十条全归陌生人）：进页自动往下翻一次，把好友会话翻出来
                    if !autoLoadedMore, !conversations.isEmpty, friendConversations.count < 8, !conversationsExhausted {
                        autoLoadedMore = true
                        await loadMoreConversations(minNewFriends: 8)
                    }
                }
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
            }
        }
        .ddOnChange(of: navigation.detail) { old, current in
            // 只有真正退出分类才标已读；打开视频/作者弹层不算退出分类。
            guard old != current, case .category(let route) = old else { return }
            let seen = viewedGroups.removeValue(forKey: route) ?? []
            // 返回时角标立即清零，不等网络
            DYMessageCache.shared.clearCountsLocally(seen)
            counts = DYMessageCache.shared.snapshot.counts
            Task {
                await DYMessageCache.shared.markReadAfterExit(seen, bridge: bridge)
                counts = DYMessageCache.shared.snapshot.counts
                recent = DYMessageCache.shared.page(700)?.items ?? recent
            }
        }
        .onAppear { chatSurfaceActive = true }
        .onDisappear {
            chatSurfaceActive = false
            // 聊天网页关掉后还常驻（下次秒开）：里面正在放的视频/语音必须停，否则退出信息页还在出声
            DYChatMedia.silence(chatModel.web, reason: "messages-close")
            DYMessageCache.shared.retainChat()
        }
    }

    /// Both panes keep their identity while resizing. Explicit widths make the
    /// divider authoritative; ArrangementView treats layout ratios as preferences.
    @ViewBuilder
    private var messageContent: some View {
        #if NEOX_DUO_APIS   // 只有 Xcode 27（iOS 27.1 SDK）能编译，CI 的 Xcode 26 编译不过
        if #available(iOS 27.1, *) {
            // 右侧栏跟视频页一样用 DYAdaptiveActionRail：读系统竖栏那一列的宽度，伸进去居中对齐，
            // 内容区只让出栏本身占的宽度（不再被安全区 + 栏宽挤两次）。
            // 横屏时系统竖栏会被放到左边（toolbarVerticalEdge =.leading）
            if isClassicChrome {
                messagePanes
            } else {
            DYAdaptiveActionRail { systemEdge in
                GeometryReader { safe in
                    // 全屏时一律放右边。分屏且系统竖栏在左（DouDuo 在左半屏）时跟视频页一样进左边那一列
                    // 否则左边那一列空着成黑边、侧栏挤在中间
                    let edge: HorizontalEdge = systemEdge == .leading && DYWindowSplit.isSplit ? .leading : .trailing
                    // 系统竖栏和侧栏同一边时，栏居中到那一列；不同边时离边 12
                    let column = systemEdge == edge ? (edge == .leading ? safe.safeAreaInsets.leading : safe.safeAreaInsets.trailing) : 0
                    // 跟视频页同一公式：有系统竖栏时栏居中在那一列（+光学微调）；没有时离边 12
                    let outer = column > 0 ? max(0, (column - Self.railWidth) / 2 + theme.media.expandedRailOpticalInset) : 12
                    // 内容区右侧要让出：栏宽 + 栏外留白 − 系统竖栏本身（那一列内容区本来就不占）
                    let reserve = max(0, Self.railWidth + outer * 2 - column)
                    ZStack(alignment: edge == .leading ? .leading : .trailing) {
                        messagePanes
                            .padding(edge == .leading ? .leading : .trailing, reserve)
                            .opacity(showingMine ? 0 : 1)
                            .allowsHitTesting(!showingMine)
                        if showingMine || mineMounted, let mineContent {
                            // 外层整页忽略了顶部安全区；「我的」自带导航栏，内容要让开状态栏 + 导航栏，
                            // 否则页头（含「去登录」）被导航栏盖住、点不到。
                            mineContent
                                .environment(\.dyMineVisible, showingMine)
                                .ddSafeAreaPadding(.top, messageTopInset)
                                .padding(edge == .leading ? .leading : .trailing, reserve)
                                .opacity(showingMine ? 1 : 0)
                                .allowsHitTesting(showingMine)
                                .accessibilityHidden(!showingMine)
                                .onAppear { mineMounted = true }
                        }
                        messageRail
                            .padding(.horizontal, outer)
                            .frame(maxWidth: .infinity, alignment: edge == .leading ? .leading : .trailing)
                            .ignoresSafeArea(edges: .horizontal)
                    }
                }
            }
            }
        } else {
            legacyMessageContent
        }
        #else
        // 未定义 NEOX_DUO_APIS：系统竖栏分栏（iOS 27.1）那套不参与编译 ⇒ 回到全屏覆盖的
        // legacyMessageContent。⛔ 少了这个 #else，信息页 messageContent 是空视图。
        legacyMessageContent
        #endif
    }

    #if NEOX_DUO_APIS   // 只有 Xcode 27（iOS 27.1 SDK）能编译，CI 的 Xcode 26 编译不过
    @available(iOS 27.1, *)
    private var messagePanes: some View {
        Group {
            GeometryReader { geo in
                let split = horizontalSizeClass == .regular && DYMessageSidebarLayout.showsSplit(in: geo.size, window: chatModel.windowSize)
                let folded = isHalfFolded || DYDuoMetrics.foldIsActive(geo)
                let hinge = DYDuoMetrics.hingeSplit(geo)
                let foldCenter = hinge.flatMap { $0.book ? ($0.video.maxX + $0.panel.minX) / 2 : nil }
                    ?? (geo.size.width + geo.safeAreaInsets.trailing - geo.safeAreaInsets.leading) / 2
                let listWidth = split ? (folded ? foldCenter : DYMessageSidebarLayout.listWidth(fraction: sidebarFraction, in: geo.size.width)) : geo.size.width
                let detailWidth = split ? geo.size.width - listWidth : geo.size.width
                let rtl = layoutDirection == .rightToLeft
                let direction: CGFloat = rtl ? -1 : 1
                let routeAnimation: Animation? = split ? nil : .easeInOut(duration: reduceMotion ? 0.12 : 0.26)
                ZStack(alignment: .topLeading) {
                    root
                        .frame(width: listWidth, height: geo.size.height)
                        .clipped()
                        // 分栏时联系人和聊天之间画一条明显的竖线
                        .overlay(alignment: rtl ? .leading : .trailing) {
                            if split {
                                theme.messages.splitDivider
                                    .frame(width: theme.messages.splitDividerWidth)
                                    .ignoresSafeArea()
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.trailing, split ? detailWidth : 0)
                        .offset(x: !split && navigation.hasDetail && !reduceMotion ? -direction * geo.size.width * 0.18 : 0)
                        .opacity(!navigation.hasDetail || split ? 1 : 0)
                        .animation(routeAnimation, value: navigation.hasDetail)
                        .allowsHitTesting(!navigation.hasDetail || split)
                        .accessibilityHidden(navigation.hasDetail && !split)
                    if split && !navigation.hasDetail {
                        DDContentUnavailable("选择一条消息", systemImage: "bubble.left.and.bubble.right",
                            description: Text("在左侧选择会话，继续聊天。"))
                            .frame(width: detailWidth, height: geo.size.height)
                            .padding(.leading, listWidth)
                    }
                    detailPane
                        .frame(width: detailWidth, height: geo.size.height)
                        .clipped()
                        // Place the pane in layout coordinates. A visual offset
                        // leaves Duo's half-fold clipping on the original pane.
                        .padding(.leading, split ? listWidth : 0)
                        .offset(x: !split && !navigation.hasDetail && !reduceMotion ? direction * geo.size.width : 0)
                        .opacity(navigation.hasDetail ? 1 : 0.001)
                        .animation(routeAnimation, value: navigation.hasDetail)
                        .allowsHitTesting(navigation.hasDetail)
                        .accessibilityHidden(!navigation.hasDetail)
                    if split && !folded {
                        let dragTop = messageTopInset + 72
                        let dragHeight = max(44, geo.size.height - dragTop - 88)
                        DYMessageDivider(fraction: $sidebarFraction, width: geo.size.width)
                            .frame(height: dragHeight)
                            // Keep the hit target on the chat side so swiping a
                            // conversation works. Leave the avatar and composer
                            // clear so the transparent target never swallows taps.
                            .position(x: rtl ? detailWidth - 22 : listWidth + 22, y: dragTop + dragHeight / 2)
                    }
                }
                .clipped()
                .ddOnChange(of: split, initial: true) { _, value in sidebarVisible = value }
                .ddOnChange(of: listWidth, initial: true) { _, value in sidebarWidth = value }
                .ddOnChange(of: geo.size, initial: true) { _, size in
                    messageSize = size
                }
                .onHingeChange { _, context in isHalfFolded = context.hinge?.status == .partiallyOpen }
            }
            .modifier(DYEdgeSwipeBack(action: backFromMessage))
        }
    }
    #endif

    // MARK: 右侧栏（样式、宽度、底部位置照搬视频页右侧栏：54pt 玻璃胶囊、27pt 线框图标、下方小字）

    private static let railWidth: CGFloat = 54

    private var messageRail: some View {
        VStack(spacing: theme.media.actionGroupSpacing) {
            // 返回：单独一颗圆（跟视频页从搜索进入时的返回圆钮一致）
            if (!showingMine && navigation.hasDetail) || chromeModeRaw != DDChromeMode.duoClassic.rawValue || onClose != nil {
                Button {
                    // 信息、我的是并列两页：返回只退当前页里的上一层，到顶就关掉整页回视频（不再「我的 → 返回 → 信息」）
                    if !showingMine && navigation.hasDetail { backFromMessage() }
                    else if let onClose { onClose() } else { dismissRoot() }
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Color.primary)
                        .frame(width: 50, height: 50)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .ddGlassEffect(.regular.interactive(), in: Circle())
                .disabled(openingChat != nil)
                .accessibilityLabel("返回")
                .accessibilityIdentifier(!showingMine && navigation.hasDetail ? "douyin.messages.back" : "douyin.messages.close")
            }
            // 四个分类 + 聊天时的「更多」只属于信息页；「我的」页把这组隐藏着占位、「账号」放在同一位置，
            // 两页栏高一样，返回键不会上下跳
            if !showingMine {
                VStack(spacing: theme.media.actionItemSpacing) {
                    railItem(.interactive, icon: "heart", title: "互动",
                             badge: (counts[DYNoticeGroup.comment.rawValue] ?? 0) + (counts[DYNoticeGroup.digg.rawValue] ?? 0))
                    railItem(.fans, icon: "person", title: "粉丝", badge: counts[DYNoticeGroup.fans.rawValue] ?? 0)
                    railItem(.system, icon: "bell", title: "系统", badge: counts[DYNoticeGroup.system.rawValue] ?? 0)
                    railItem(.stranger, icon: "person.crop.circle.badge.questionmark", title: "陌生人", badge: strangerBadge)
                    if navigation.isChat { chatMoreRailButton }
                }
                .padding(.vertical, 8)
                .frame(width: Self.railWidth)
                .ddGlassEffect(.regular, in: Capsule())
            } else {
                // 「我的」页：「账号」放在分类组的位置，整组高度跟信息页四个分类一样（空着占位），
                // 两页栏高一致，返回键不上下跳
                VStack(spacing: theme.media.actionItemSpacing) {
                    railButton(icon: "person.2.circle", title: "账号", selected: false, badge: 0,
                               id: "douyin.mine.accounts") { NotificationCenter.default.post(name: .dyOpenAccounts, object: nil) }
                    .ddGlassEffect(.regular, in: Capsule())
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8)
                .frame(width: Self.railWidth, height: 48 * 4 + theme.media.actionItemSpacing * 3 + 16)
            }
            // 我的：直接进「我的」
            if mineContent != nil || (onMine != nil && chromeModeRaw != DDChromeMode.duoClassic.rawValue) {
                VStack(spacing: theme.media.actionItemSpacing) {
                    railButton(icon: "bubble.left.and.bubble.right", title: "信息", selected: !showingMine, badge: 0,
                               dot: showingMine && unreadTotal > 0,
                               id: "douyin.messages.tab.messages") {
                        if showingMine { withAnimation(.easeOut(duration: 0.18)) { showingMine = false } }
                    }
                    railButton(icon: "person.crop.circle", title: "我的", selected: showingMine, badge: 0,
                               id: "douyin.messages.mine") {
                        if mineContent != nil {
                            if !showingMine { withAnimation(.easeOut(duration: 0.18)) { showingMine = true } }
                        } else { onMine?() }
                    }
                }
                    .padding(.vertical, 6)
                    .frame(width: Self.railWidth)
                    .ddGlassEffect(.regular, in: Capsule())
            }
        }
        // 跟视频页右侧栏同一套避让：状态栏（时间/信号环）显示时是系统遮挡区，
        // 聊天页多一颗「更多」栏变高，返回键会顶进去被盖住。只量栏本身（不含 Spacer），
        // 被挡住就整列往下让，最多让进底部 92pt 留白；状态栏隐藏时不动。
        .modifier(DYRailReservedNudge(railEdge: DYWindowSplit.isSplit ? .leading : .trailing, verticalSpace: 0...92, disabled: keyboardFrame != nil))
        // 底部位置跟视频页一致：离底 92pt。
        // 键盘弹出时底部安全区（home 条那一段）消失，贴底排的栏会被顶上去一截 —— 补回来，栏就不动。
        .padding(.bottom, keyboardFrame == nil ? 92 : 92 - keyboardBottomInset)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .themeShadow(.floatingPanel)
        .ignoresSafeArea(.keyboard)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("douyin.messages.rail")
    }

    private func railItem(_ route: DYMsgRoute, icon: String, title: String, badge: Int) -> some View {
        railButton(icon: icon, title: title, selected: !showingMine && navigation.category == route, badge: badge,
                   id: "douyin.messages.rail.\(route)") {
            if showingMine { showingMine = false }
            selectCategory(route)
        }
    }

    /// 信息页所有未读：互动 + 粉丝 + 系统 + 陌生人 + 聊天会话
    private var unreadTotal: Int {
        let notices = [DYNoticeGroup.comment, .digg, .fans, .system].reduce(0) { $0 + (counts[$1.rawValue] ?? 0) }
        let chats = conversations.reduce(0) { $0 + (Int($1.badge) ?? ($1.badge.isEmpty ? 0 : 1)) }
        return notices + chats + strangerBadge
    }

    private func railButton(icon: String, title: String, selected: Bool, badge: Int, dot: Bool = false, id: String,
                            action: @escaping () -> Void) -> some View {
        let tint = selected ? theme.accent.color(for: scheme) : Color.primary
        return Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: selected ? icon + ".fill" : icon)
                    .font(.system(size: 23, weight: .regular, design: .rounded))
                    .foregroundStyle(tint)
                    .frame(width: 34, height: 30)
                    .overlay(alignment: .topTrailing) {
                        if badge > 0 {
                            Text(badge > 99 ? "99+" : String(badge))
                                .font(.system(size: 9, weight: .bold)).monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4).padding(.vertical, 1.5)
                                .background(theme.status.danger.color(for: scheme), in: Capsule())
                                .offset(x: 8, y: -3)
                        } else if dot {
                            Circle().fill(theme.status.danger.color(for: scheme))
                                .frame(width: 8, height: 8)
                                .offset(x: 2, y: 1)
                                .accessibilityIdentifier(id + ".dot")
                        }
                    }
                Text(title).font(.caption2.weight(.medium))
                    .foregroundStyle(selected ? tint : Color.secondary)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(width: Self.railWidth, height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(badge > 0 ? "\(badge) 条未读" : (dot ? "有未读" : ""))
        .accessibilityIdentifier(id)
    }

    /// iOS 27.1 以下回退：全屏覆盖（原行为）
    private var legacyMessageContent: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                root
                    .frame(width: geo.size.width, height: geo.size.height)
                    .opacity(navigation.hasDetail ? 0 : 1)
                    .allowsHitTesting(!navigation.hasDetail)
                    .accessibilityHidden(navigation.hasDetail)
                detailPane
                    .frame(width: geo.size.width, height: geo.size.height)
                    .opacity(navigation.hasDetail ? 1 : 0.001)
                    .allowsHitTesting(navigation.hasDetail)
                    .accessibilityHidden(!navigation.hasDetail)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .ddOnChange(of: geo.size, initial: true) { _, value in
                messageSize = value
                // 记住真实尺寸：下次关闭信息页时网页按这个尺寸留在后台，回来不用整页重排
                DYChatWebSession.shared.noteMessagesSize(value)
            }
        }
        .clipped()
        .modifier(DYEdgeSwipeBack(action: backFromMessage))
    }

    private var strangerBadge: Int {
        let panel = cache.strangerUnread ?? strangerConversations.reduce(0) { $0 + (Int($1.badge) ?? 0) }
        return panel + unfollowedConversations.reduce(0) { $0 + (Int($1.badge) ?? ($1.badge.isEmpty ? 0 : 1)) }
    }
    private var strangerSummary: String {
        if let first = unfollowedConversations.first ?? cache.strangerRows.first {
            return first.preview.isEmpty ? first.name : "\(first.name)：\(first.preview)"
        }
        guard let box = strangerConversations.first else { return "非好友发来的私信" }
        return box.preview.isEmpty ? "非好友发来的私信" : box.preview
    }
    private var friendConversations: [DYConversationRow] { conversations.filter { !$0.stranger && !cache.isUnfollowed($0) && cache.hiddenConversations[$0.id] == nil } }
    private var unfollowedConversations: [DYConversationRow] { conversations.filter { cache.isUnfollowed($0) } }
    private var strangerConversations: [DYConversationRow] { conversations.filter(\.stranger) }

    private var conversationRows: some View {
        Group {
            if conversations.isEmpty {
                Text(chatStatus).font(.footnote).foregroundStyle(.secondary).padding(20)
            }
            ForEach(friendConversations) { row in
                Button { Task { await openConversation(row) } } label: {
                    DYConversationCell(row: row, compact: compactSidebar, relation: cache.relationLabel(row), followsMe: cache.followsMe(row))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("douyin.conversation.row")
                .listRowBackground(navigation.chatID == row.id ? theme.messages.selectedRow : row.isPinned == true ? theme.messages.pinnedRow : .clear)
                .accessibilityAddTraits(navigation.chatID == row.id ? .isSelected : [])
                // 不再.disabled：点会话时整列表变「禁用」→ 所有行一起变暗，打开完再变亮。
                // 防连点由 openConversation / 改会话流程开头的 guard 负责，视觉上不动列表。
                .accessibilityValue(row.isPinned == true ? "已置顶" : "")
                .anchorPreference(key: DYMessageRowBoundsKey.self, value: .bounds) {
                    row.isPinned == true ? [row.id: $0] : [:]
                }
                // 只保留左滑：右滑会跟左缘右滑返回上一层冲突，置顶并入左滑菜单
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button("删除", systemImage: "trash", role: .destructive) { deletingConversation = row }
                    Button("不显示", systemImage: "eye.slash") {
                        Task { await hideConversation(row) }
                    }
                    .tint(.gray)
                    .accessibilityHint("仅从此账号的本机列表隐藏，收到新消息时恢复，聊天记录保留")
                    Button(row.isPinned == true ? "取消置顶" : "置顶", systemImage: row.isPinned == true ? "pin.slash" : "pin.fill") {
                        Task { await changeConversation(row, action: row.isPinned == true ? .unpin : .pin) }
                    }
                    .tint(.orange)
                }
            }
            // Hidden rows still belong to the official list; keep pagination available
            // even when every loaded friend conversation is hidden locally.
            if !conversations.isEmpty, !DYNativeChat.enabled {
                Group {
                    if loadingMoreConversations {
                        HStack(spacing: 8) { ProgressView(); Text("正在加载更早的会话…") }
                    } else if conversationsExhausted {
                        Text("没有更多会话了").foregroundStyle(.secondary)
                    } else {
                        Button("加载更多会话") { Task { await loadMoreConversations(minNewFriends: 10) } }
                    }
                }
                .font(.footnote).padding(16)
                .accessibilityIdentifier("douyin.conversation.more")
            }
        }
    }

    private func hideConversation(_ row: DYConversationRow) async {
        guard changingConversation == nil, openingChat == nil else { return }
        let account = cache.accountScope
        changingConversation = row.id
        defer { changingConversation = nil }
        if navigation.chatID == row.id {
            guard !composer.working else { return }
            guard cache.accountScope == account else { return }
            openedFromShare = false
            _ = navigation.back()
            restoreConversationList()
        }
        cache.hide(row)
    }

    private func updateConversation(_ row: DYConversationRow) {
        if let index = conversations.firstIndex(where: { $0.id == row.id }) { conversations[index] = row }
        conversations.sort(by: DYConversationRow.byTimeDesc)
        cache.snapshot.conversations = conversations
        cache.save()
    }

    /// 删除聊天里的一条消息：交给抖音网页自己的「删除」，没确认删掉就报出来。
    private func deleteChatMessage(_ token: String) async {
        guard let web = chatModel.web else { actionError = "聊天页还没准备好"; return }
        let result = await DYChatWebBridge.deleteMessage(token: token, web: web)
        if let failure = result?.failure ?? (result == nil ? "删除没有完成，请稍后重试" : nil) { actionError = failure }
    }

    private func changeConversation(_ row: DYConversationRow, action: DYChatWebBridge.Action) async {
        guard changingConversation == nil, openingChat == nil, let web = chatModel.web else { return }
        changingConversation = row.id
        let scope = cache.accountScope
        defer { changingConversation = nil }
        do {
            try await DYChatOpener.change(row, action: action, web: web)
            guard cache.accountScope == scope else { return }
            if action == .delete {
                cache.unhide(row.id)
                conversations.removeAll { $0.id == row.id }
                cache.snapshot.conversations = conversations
                cache.save()
                if navigation.chatID == row.id { backFromMessage() }
            } else {
                var updated = row
                updated.isPinned = action == .pin
                updateConversation(updated)
                if cache.selectedChat?.id == row.id { cache.selectedChat = updated }
            }
            await readConversations()
        } catch {
            guard cache.accountScope == scope else { return }
            actionError = "操作未完成，请刷新会话后重试。"
        }
    }

    private var chatOptionsButton: some View {
        Button("更多", systemImage: "ellipsis") { showChatOptions = true }
            .tint(.primary)
            .accessibilityIdentifier("douyin.messages.more")
            .popover(isPresented: $showChatOptions) {
                if let web = chatModel.web, let id = navigation.chatID {
                    DYChatOptionsPopover(web: web, conversationID: id) {
                        Task { await readConversations() }
                    }
                    .ddPresentationCompactAdaptationPopover()
                }
            }
            .ddOnChange(of: showChatOptions) { _, showing in
                if !showing, let web = chatModel.web, let id = navigation.chatID {
                    Task { await DYChatWebBridge.closeOptions(web, id: id) }
                }
            }
    }

    /// 往下翻网页的私信列表，直到多读到 minNewFriends 条主列表会话（好友/群）或翻到底。
    /// 网页会话列表是虚拟列表，只渲染可视区：必须边滚边读，一次滚 0.8 屏只能读到下一屏。
    /// 粉丝私信多的账号，前面一大段全被归进「陌生人消息」，好友会话排在后面——以前按钮只滚一屏，看着像加载不出来。
    private func loadMoreConversations(minNewFriends: Int, maxSteps: Int = 60) async {
        if DYNativeChat.enabled { conversationsExhausted = true; return }
        guard !loadingMoreConversations, openingChat == nil, changingConversation == nil,
              !navigation.isChat, let web = chatModel.web else { return }
        let account = cache.accountScope
        loadingMoreConversations = true
        defer { loadingMoreConversations = false }
        let startTotal = conversations.count
        let startFriends = friendConversations.count
        var steps = 0, stalls = 0
        var bottom = false
        while steps < maxSteps, !Task.isCancelled, cache.accountScope == account, !navigation.isChat {
            steps += 1
            let r = (try? await web.callAsyncJavaScript(Self.scrollConversationsJS, arguments: [:], contentWorld: .page)) as? String ?? "none"
            try? await Task.sleep(for: .milliseconds(450))
            let before = conversations.count
            await readConversations()
            if r == "none" { break }
            if r == "bottom" {
                // 到底先等懒加载：抖音网页滚到底才去拉下一页会话
                if conversations.count == before { stalls += 1 } else { stalls = 0 }
                if stalls >= 4 { bottom = true; break }
                try? await Task.sleep(for: .milliseconds(600))
            } else { stalls = 0 }
            if friendConversations.count - startFriends >= minNewFriends { break }
        }
        conversationsExhausted = bottom
        DYLiveModel.log("DDCONVMORE steps=\(steps) total=\(startTotal)->\(conversations.count) friends=\(startFriends)->\(friendConversations.count) bottom=\(bottom)")
        // 滚回顶部：轮询只读已渲染的行，停在底部就看不到最新消息了
        _ = try? await web.callAsyncJavaScript(Self.scrollConversationsTopJS, arguments: [:], contentWorld: .page)
    }

    private func readConversations() async {
        let account = DYMessageCache.shared.accountScope
        guard !account.isEmpty else { return }
        let outcome: DYConversationSync.Outcome
        if DYNativeChat.enabled {
            // 原生：imapi 直接拉全部会话 + 头像昵称，不等私信网页、不用往下翻
            // 一次完整同步 1~2 秒（会话多时要翻 4 页），列表页 15 秒刷一次足够；新消息由聊天页自己 2~5 秒轮询
            outcome = await DYNativeConversationSync.read(account: account, bridge: bridge, minInterval: 15)
        } else {
            guard let web = chatModel.web else { return }
            // 读取与合并都交给 DYConversationSync：后台预热和消息页用的是同一套逻辑
            outcome = await DYConversationSync.read(web: web, account: account)
        }
        guard DYMessageCache.shared.accountScope == account else { return }
        if let status = outcome.status { chatStatus = status }
        if !outcome.rows.isEmpty {
            if conversations != outcome.rows { conversations = outcome.rows }
            if let selected = cache.selectedChat,
               let row = outcome.rows.first(where: { $0.id == selected.id }), row != selected {
                cache.selectedChat = row
            }
            chatStatus = ""
            let unfollowed = unfollowedConversations
            if unfollowed != cache.unfollowedRows { cache.unfollowedRows = unfollowed }
        }
    }

    #if DEBUG
    private static var debugSent = false
    #endif

    /// 聊天里点分享的视频 → 原生播放器
    private func openSharedVideo(_ id: String) {
        Task { @MainActor in
            do {
                let item = try await bridge.awemeDetail(id)
                var items = nativeChat.sharedWorkCards
                if let i = items.firstIndex(where: { $0.id == id }) {
                    items[i] = item
                    videoPlay = DYMessagePlay(item: item, items: items, start: i)
                } else {
                    videoPlay = DYMessagePlay(item: item)
                }
                DYLiveModel.log("DDMSGVIDEO jump \(id) via=native kind=\(item.images.isEmpty ? "video" : "gallery\(item.images.count)") list=\(items.count)")
            } catch {
                DYLiveModel.log("DDMSGVIDEO detail fail \(id): \(error.localizedDescription)")
            }
        }
    }

    /// 原生聊天：点下立刻进聊天、先铺本地缓存的消息再拉最新。
    /// 私信网页在后台切到这条会话（只为接上输入框发送），完全不挡界面：返回、切分类随时可点，离开就取消。
    private func openConversationNative(_ row: DYConversationRow) async {
        composerAttach?.cancel()
        cache.selectedChat = row
        chatDOMReady = true
        chatPlaceholder = nil
        navigation.openChat(row.id, from: nil)
        composerAttachFailed = nil
        composerAttach = Task { await attachComposer(row) }
        await nativeChat.open(row.id)
    }

    /// 后台把私信网页切到这条会话并接上原生输入框；页面没准备好就重载一次私信页再试
    private func attachComposer(_ row: DYConversationRow) async {
        guard let web = chatModel.web, !row.stranger else { return }
        let started = Date()
        var result = await DYChatOpener.open(row, web: web)
        if case .notReady = result, !Task.isCancelled, navigation.chatID == row.id {
            let diag = (try? await web.evaluateJavaScript(#"location.pathname + ' items=' + document.querySelectorAll('[data-e2e="conversation-item"]').length + ' store=' + (window.conversationStore ? (window.conversationStore.conversationMap?.size ?? -1) : 'none') + ' ready=' + document.readyState + ' title=' + document.title.slice(0,20) + ' txt=' + JSON.stringify((document.body?.innerText || '').slice(0,60)) + ' scripts=' + document.scripts.length + ' vmok=' + !!window.__VMOK__ + ' pcim=' + Object.keys(window).some(k => k.startsWith('@pc-im')) + ' frozen=' + !!window.__ddFrozen + ' w=' + innerWidth + 'x' + innerHeight"#)) as? String ?? "-"
            // 私信程序为什么没起来：只记资源加载结果（地址路径、状态、大小）、cookie 名字（不含值）、页面报错
            let res = (try? await web.evaluateJavaScript(#"""
            JSON.stringify({
              res: performance.getEntriesByType('resource').filter(e => /pcim|vmok|imapi|im\/|social/.test(e.name)).slice(-25).map(e => {
                const u = new URL(e.name); return u.host.split('.')[0] + u.pathname.slice(-48) + ' s=' + (e.responseStatus ?? '?') + ' b=' + e.transferSize + ' ms=' + Math.round(e.duration);
              }),
              ck: document.cookie.split(';').map(c => c.split('=')[0].trim()).filter(Boolean).sort().join(','),
              err: (window.__ddErrs || []).slice(-8),
              ls: Object.keys(localStorage).filter(k => /im|chat|login|user/i.test(k)).slice(0, 20).join(',')
            })
            """#)) as? String ?? "-"
            DYLiveModel.log("DDNATIVECHAT webdiag \(res)")
            // 后台私信网页长什么样：截一张存到本机 Documents（只在本机，供排查）
            if let img = try? await web.takeSnapshot(configuration: nil), let png = img.pngData() {
                try? png.write(to: FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ddchatweb.png"))
            }
            DYLiveModel.log("DDNATIVECHAT attach notReady \(diag) → reload chat page")
            web.load(URLRequest(url: URL(string: "https://www.douyin.com/chat")!))
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, navigation.chatID == row.id else { return }
            result = await DYChatOpener.open(row, web: web)
        }
        guard !Task.isCancelled, navigation.chatID == row.id else { return }
        if case .opened = result {
            composer.setAccountScope(cache.accountScope)
            await composer.refresh(web: web, id: row.id)
            #if DEBUG
            // 回归：DOUDUO_CHATSEND=<文字> → 进会话后填进原生输入框并走正常发送（同手点「发送」）
            if let t = ProcessInfo.processInfo.environment["DOUDUO_CHATSEND"], !t.isEmpty, !Self.debugSent {
                Self.debugSent = true
                try? await Task.sleep(for: .seconds(2))
                composer.edit(text: t, selection: NSRange(location: (t as NSString).length, length: 0))
                try? await Task.sleep(for: .milliseconds(300))
                await composer.perform(.send)
                DYLiveModel.log("DDNATIVECHAT debug-send done err=\(composer.error ?? "-")")
            }
            #endif
        }
        if !composer.isConnected(to: row.id) { composerAttachFailed = row.id }
        DYLiveModel.log("DDNATIVECHAT attach composer=\(composer.isConnected(to: row.id)) web=\(result) ms=\(Int(Date().timeIntervalSince(started) * 1000))")
    }

    private func openConversation(_ row: DYConversationRow) async {
        if DYNativeChat.enabled, row.id.hasPrefix("conversation:") {
            guard openingChat == nil, changingConversation == nil, !composer.working else { return }
            await openConversationNative(row)
            return
        }
        guard openingChat == nil, changingConversation == nil else {
            DYLiveModel.log("DDCHAT open skip busy opening=\(openingChat ?? "-") changing=\(changingConversation ?? "-")"); return
        }
        let started = Date()
        openingChat = row.id
        defer { openingChat = nil }
        guard !composer.working else { DYLiveModel.log("DDCHAT open skip composer-working"); return }
        guard let web = chatModel.web else {
            chatStatus = "私信页面还没准备好，请稍后再试"
            DYLiveModel.log("DDCHAT open miss no-web")
            return
        }
        // 乐观跳转：点下就进聊天界面（原生表头 + 转圈），DOM 切换在后台完成。
        chatDOMReady = false
        chatPlaceholder = snapshotKey(for: row.id, web: web).flatMap { DYChatSnapshotCache.shared.image(for: $0) }
        lastOpenUsedSnapshot = chatPlaceholder != nil
        DYLiveModel.log("DDCHAT_SNAP open id=\(row.id.suffix(6)) hit=\(chatPlaceholder != nil)")
        cache.selectedChat = row
        navigation.openChat(row.id, from: nil)
        var result = await DYChatOpener.open(row, web: web)
        if case .notReady = result {
            try? await Task.sleep(for: .milliseconds(1200))
            result = await DYChatOpener.open(row, web: web)
        }
        switch result {
        case .opened:
            openedFromShare = false
            // 揭开前把所有「之后才会定」的布局一次定好（仍在黑底转圈后面做）：
            //   ① 原生输入框接管：隐藏网页输入框、定高度和底部留白（以前要等 1s 轮询才做 → 输入框跳）
            //   ② 顶部留白（原生表头高度）（以前默认 72，轮询后改成真实值 → 消息整体下移）
            //   ③ 等列表和输入框位置不再变
            let t1 = Date()
            composer.setAccountScope(cache.accountScope)
            await composer.refresh(web: web, id: row.id)
            _ = await DYChatWebBridge.snapshot(web, headerInset: messageTopInset + 72)
            let settled = await DYChatOpener.settle(web)
            guard navigation.chatID == row.id else { return }
            chatDOMReady = true
            chatPlaceholder = nil
            // 第一次进这条会话（没有快照）：停稳一会儿（等头像/图片加载）就截一张，下次进来直接有画面
            Task { [weak web] in
                try? await Task.sleep(for: .milliseconds(900))
                guard let web, navigation.chatID == row.id, chatDOMReady else { return }
                await captureChatSnapshot(row.id, web: web)
            }
            DYLiveModel.log("DDCHAT open stranger=\(row.stranger) ms=\(Int(Date().timeIntervalSince(started) * 1000)) prep_ms=\(Int(Date().timeIntervalSince(t1) * 1000)) settle=\(settled.frames)f/\(settled.ms)ms composer=\(composer.isConnected(to: row.id))")
            Task { [weak web] in
                guard let web else { return }
                let shifts = await DYChatOpener.measureShifts(web)
                DYLiveModel.log("DDCHAT_SHIFT id=\(row.id.suffix(6)) after_reveal=\(shifts)")
            }
        case .notReady:
            chatStatus = "私信页面还没加载好，请稍后重试"
            DYLiveModel.log("DDCHAT open miss dom-not-ready")
            rollbackOpen()
        case .notFound:
            chatStatus = "会话位置已变化，正在刷新，请再点一次"
            DYLiveModel.log("DDCHAT open miss not-found")
            rollbackOpen()
            await readConversations()
        }
    }

    /// 打开失败退回列表（乐观跳转的反向操作），别把人留在空白的聊天页
    private func rollbackOpen() {
        chatDOMReady = true
        chatPlaceholder = nil
        _ = navigation.back()
        cache.selectedChat = nil
        restoreConversationList()
    }

    private func openSharedConversation(_ receipt: DYForwardReceipt) async {
        guard openingChat == nil else { return }
        openingChat = "forwarded-share"
        defer { openingChat = nil }
        await cache.prepare()
        guard cache.accountScope == receipt.accountScope else {
            actionError = "登录账号已变化，请在消息列表中重新选择会话。"
            return
        }
        guard !composer.working else { return }
        navigation = DYMessageNavigation()
        cache.selectedChat = nil
        for _ in 0..<80 {
            guard !Task.isCancelled, cache.accountScope == receipt.accountScope else { return }
            if let web = chatModel.web, !web.isLoading {
                await DYChatOpener.restoreList(web)
                if let row = await DYChatOpener.openForwarded(receipt.contact, web: web),
                   cache.accountScope == receipt.accountScope {
                    cache.unhide(row.id)
                    cache.selectedChat = row
                    updateConversation(row)
                    openedFromShare = true
                    navigation.openChat(row.id, from: nil)
                    return
                }
                break
            }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        }
        shareOpenFailed = true
    }

    private func backFromMessage() {
        DYLiveModel.log("DDCHAT back tap detail=\(navigation.hasDetail) opening=\(openingChat ?? "-") working=\(composer.working)")
        guard navigation.hasDetail, openingChat == nil else { return }
        #if DEBUG
        let started = Date()
        #endif
        Task {
            guard !composer.working else { return }
            openedFromShare = false
            let wasChat = navigation.isChat
            if navigation.back() { return }
            #if DEBUG
            DYLiveModel.log("DDCHAT_TIMING back_native_ms=\(Int(Date().timeIntervalSince(started) * 1000))")
            #endif
            guard wasChat else { return }
            restoreConversationList()
        }
    }

    private func restoreConversationList() {
        // Native cached rows are available immediately; web cleanup is serialized below.
        let leaving = chatDOMReady ? cache.selectedChat?.id : nil
        chatDOMReady = true
        chatPlaceholder = nil
        let wasStranger = cache.selectedChat?.stranger == true
        cache.selectedChat = nil
        chatModel.web?.endEditing(true)
        DYChatMedia.silence(chatModel.web, reason: "chat-back")
        Task {
            if let web = chatModel.web {
                // 网页切回列表之前，把刚看的聊天画面（含最新消息）截下来，下次进这条会话直接铺
                if let leaving { await captureChatSnapshot(leaving, web: web) }
                await DYChatOpener.restoreList(web, collapseStrangerPanel: wasStranger)
            }
            await readConversations()
        }
    }

    private func snapshotKey(for chatID: String, web: WKWebView) -> DYChatSnapshotCache.Key? {
        DYChatSnapshotCache.shared.key(scope: cache.accountScope, chatID: chatID, size: web.bounds.size, dark: scheme == .dark)
    }

    private func captureChatSnapshot(_ chatID: String, web: WKWebView) async {
        guard let key = snapshotKey(for: chatID, web: web) else { return }
        await DYChatSnapshotCache.shared.capture(web, key: key)
    }

    private func selectCategory(_ route: DYMsgRoute) {
        guard openingChat == nil, !composer.working else { return }
        openedFromShare = false
        visitedRoutes.insert(route)
        let wasChat = navigation.isChat
        navigation.select(route)
        if wasChat { restoreConversationList() }
    }

    /// Lists retain identity/scroll position, while the chat WKWebView stays mounted.
    private var detailPane: some View {
        ZStack {
            ForEach([DYMsgRoute.interactive, .fans, .system, .stranger], id: \.self) { route in
                if visitedRoutes.contains(route) {
                    let visible = !navigation.isChat && navigation.category == route
                    let active = visible
                    Group {
                        if route == .stranger {
                            DYStrangerListScreen(isActive: active, embedded: true, topInset: messageTopInset,
                                onOpen: { row in
                                    navigation.openChat(row.id, from: .stranger)
                                    if DYNativeChat.enabled, row.id.hasPrefix("conversation:") { Task { await nativeChat.open(row.id) } }
                                },
                                onOpeningChanged: { openingChat = $0 ? "stranger" : nil })
                        } else {
                            DYNoticeListScreen(bridge: bridge, route: route, onWeb: onWeb,
                                onViewedGroup: { group in viewedGroups[route, default: []].insert(group) },
                                isActive: active, embedded: true, topInset: messageTopInset)
                        }
                    }
                    .offset(x: !sidebarVisible && !reduceMotion && navigation.isChat && navigation.category == route
                        ? (layoutDirection == .rightToLeft ? 1 : -1) * messageSize.width * 0.18 : 0)
                    .opacity(visible ? 1 : 0)
                    .animation(sidebarVisible ? nil : .easeInOut(duration: reduceMotion ? 0.12 : 0.26), value: navigation.isChat)
                    .allowsHitTesting(active)
                    .accessibilityElement(children: .contain)
                    .accessibilityHidden(!active)
                }
            }
            chatPane
                .offset(x: !sidebarVisible && !reduceMotion && navigation.category != nil && !navigation.isChat
                    ? (layoutDirection == .rightToLeft ? -1 : 1) * messageSize.width : 0)
                .opacity(navigation.isChat ? 1 : 0.001)
                .animation(sidebarVisible ? nil : .easeInOut(duration: reduceMotion ? 0.12 : 0.26), value: navigation.isChat)
                .allowsHitTesting(navigation.isChat)
                .accessibilityHidden(!navigation.isChat)
        }
    }

    private var showsNativeChat: Bool {
        guard DYNativeChat.enabled else { return false }
        guard let row = selectedChat else { return true }
        return row.id.hasPrefix("conversation:")
    }

    private var chatPane: some View {
        ZStack(alignment: .topLeading) {
            Color.ddMessageChatBackground
            DYChatWebSurface(model: chatModel, active: chatSurfaceActive)
                .padding(.bottom, chatKeyboardOverlap)
                // 网页是 UIView，跟着键盘动画逐帧改高度会逐帧重排（输入/收起发卡）。这里直接改，不参与动画。
                .animation(nil, value: chatKeyboardOverlap)
                // 原生聊天：网页只在后台承载输入框（发送用），不显示、不接触摸
                .opacity(showsNativeChat ? 0.001 : (chatDOMReady ? 1 : 0))
                .allowsHitTesting(!showsNativeChat)
                .accessibilityHidden(showsNativeChat)
                .accessibilityIdentifier("douyin.messages.chat.detail")
                .accessibilityValue(lastOpenUsedSnapshot ? "snapshot" : "fresh")
            if showsNativeChat, navigation.isChat, let row = selectedChat {
                Color.ddMessageChatBackground
                DYNativeChatView(model: nativeChat, row: row,
                    topInset: messageTopInset + 72,
                    bottomInset: max(composerBarHeight, composer.height) + composer.bottomInset + 12 + chatKeyboardOverlap,
                    onVideo: { id in openSharedVideo(id) },
                    onPhoto: { urls, i in photo = DYPhotoViewerTarget(urls: urls, start: i) },
                    onPhotoData: { img in
                        if let d = img.jpegData(compressionQuality: 0.95) {
                            photo = DYPhotoViewerTarget(urls: [URL(string: "about:blank")!], start: 0, fallbacks: [d])
                        }
                    },
                    onProfile: row.kind == 1 && !(row.sec ?? "").isEmpty
                        ? { chatAuthor = .init(name: row.name, avatar: row.avatar, secUid: row.sec) } : nil)
                    .task { await DYEmojiStore.shared.load(bridge: bridge) }
            }
            if !DYNativeChat.enabled, !chatDOMReady, navigation.isChat {
                // 打开会话期间：有上次的聊天画面就直接铺上（像微信，点进去立刻有内容），
                // 没有才用聊天室底色 + 转圈；都不露网页的会话列表
                ZStack(alignment: .topLeading) {
                    Color.ddMessageChatBackground
                    if let chatPlaceholder {
                        Image(uiImage: chatPlaceholder)
                            .resizable()
                            .frame(width: chatPlaceholder.size.width, height: chatPlaceholder.size.height)
                            .accessibilityIdentifier("douyin.messages.chat.snapshot")
                    } else {
                        ProgressView().tint(.primary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .transition(.opacity)
                .allowsHitTesting(true)
            }
            if navigation.isChat, let row = selectedChat {
                let author: DYAweme.Author? = row.kind == 1 && !(row.sec ?? "").isEmpty
                    ? .init(name: row.name, avatar: row.avatar, secUid: row.sec) : nil
                DYChatHeader(row: row, maximumWidth: max(160, messageSize.width - (sidebarVisible ? sidebarWidth : 0) - 24),
                    onProfile: author.map { target in { chatAuthor = target } })
                .padding(12)
                .padding(.top, messageTopInset)
            }
        }
        .overlay(alignment: .bottom) {
            if DYNativeChat.enabled, navigation.isChat, !composer.isConnected(to: navigation.chatID) {
                Group {
                    if let id = navigation.chatID, composerAttachFailed == id, let row = cache.selectedChat, row.id == id {
                        Button {
                            composerAttachFailed = nil
                            composerAttach?.cancel()
                            composerAttach = Task { await attachComposer(row) }
                        } label: {
                            Label("输入框没连上，点此重试", systemImage: "arrow.clockwise").font(.footnote)
                        }
                        .accessibilityIdentifier("douyin.messages.composer.retry")
                    } else {
                        HStack(spacing: 8) { ProgressView(); Text("输入框连接中…").font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .ddGlassEffect(.regular, in: Capsule())
                    .padding(.bottom, composer.bottomInset + chatKeyboardOverlap)
                    .accessibilityIdentifier("douyin.messages.composer.connecting")
            }
            if composer.isConnected(to: navigation.chatID) {
                DYChatComposer(model: composer, active: navigation.isChat && openingChat == nil, bridge: bridge)
                    .ddOnGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerBarHeight = $0 }
                    .padding(.horizontal, 16).padding(.bottom, composer.bottomInset + chatKeyboardOverlap)
            }
        }
        .ddOnGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { chatPaneFrame = $0 }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { noteKeyboard($0) }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { noteKeyboard($0, hidden: true) }
        .accessibilityElement(children: .contain)
    }

    /// 陌生人聚合项展开后，进第一屏里第一个真实会话（没有则停在陌生人列表，也能返回）
    /// 主列表：普通会话 + 陌生人聚合项。陌生人二级面板（StrangerConversationList）里的行不算主列表
    static let conversationsJS = #"""
    (() => {
      const accountScope = window.__ddAccountScope || '';
      const inStranger = e => !!e.closest('[class*="StrangerConversationList"]');
      const badgeOf = e => {
        const b = e.querySelector('[class*="UnReadCount"].semi-badge, [class*="digitsNumber"], [class*="badge-count"]');
        if (b && b.textContent.trim()) return b.textContent.trim();
        return e.querySelector('[class*="UnReadCount"], [class*="badge-dot"]') ? '•' : '';
      };
      const convOf = e => {
        const k = Object.keys(e).find(k => k.startsWith('__reactFiber'));
        let f = k ? e[k] : null;
        for (let i = 0; f && i < 6; i++, f = f.return) if (f.memoizedProps?.conversation) return f.memoizedProps.conversation;
        return null;
      };
      const normal = [...document.querySelectorAll('[data-e2e="conversation-item"]')].filter(e => !inStranger(e));
      const box = document.querySelector('[class*="conversationStrangerBoxwrapper"]');
      const rows = normal.map((e, i) => [e, i, false]).concat(box ? [[box, 0, true]] : []);
      const extracted = rows.map(([e, idx, stranger]) => {
        const txt = s => e.querySelector(s)?.textContent?.trim() || '';
        const name = stranger
          ? (txt('[class*="StrangerBoxtitle"]') || '陌生人消息')
          : (txt('[class="conversationConversationItemtitle"]') || e.innerText.split('\n')[0].trim());
        const avatar = e.querySelector('img')?.src || null;
        const preview = txt('[class*="HinttextBox"]') || txt('[class*="StrangerBoxdesc"]') || txt('[class*="ConversationItemDescleft"]');
        const time = txt('[class*="timeStr"]') || txt('[class*="TimeStr"]');
        const c = stranger ? null : convOf(e);
        const lastMessage = c?.lastVisibleMessage || c?.lastMessage;
        const created = Number(c?.lastVisibleMessage?.createdAt || c?.lastMessage?.createdAt);
        const messageID = lastMessage?.serverId || lastMessage?.clientId || lastMessage?.id;
        const lastMessageID = messageID == null ? null : String(messageID);
        const lastMessageTime = Number.isFinite(created) && created > 0 ? (created > 1e11 ? created / 1000 : created) : null;
        const id = stranger ? 'stranger-aggregate' : typeof c?.id === 'string' && c.id ? 'conversation:' + c.id : name + '|' + (avatar || '') + '|' + stranger;
        const flame = e.querySelector('[class*="commonStreakstreakContainer"]');
        const streak = flame ? {text:flame.textContent.trim(),icon:flame.querySelector('img')?.src || null} : null;
        return { id, name, avatar, preview, time, badge: badgeOf(e), index: String(idx), stranger, streak, lastMessageTime, lastMessageID,
                 isPinned: String(e.className || '').includes('isStickOnTop'),
                 kind: c ? Number(c.type) : null, sec: c?.toParticipantSecUserId || null };
      }).filter(x => x.name);
      let state = window.__ddConversationDelta;
      if (!state || state.scope !== accountScope) state = window.__ddConversationDelta = {
        scope: accountScope, baseline: new Map(), sequence: 0, nonce: Date.now() + '-' + Math.random(), pending: null
      };
      const pending = new Map(state.baseline), changed = [];
      for (const row of extracted) {
        const fingerprint = JSON.stringify(row);
        if (state.baseline.get(row.id) !== fingerprint) changed.push(row);
        pending.set(row.id, fingerprint);
      }
      const revision = state.nonce + ':' + (++state.sequence);
      state.pending = {revision, rows: pending};
      return JSON.stringify({items: changed, revision, visible: extracted.length});
    })()
    """#

    /// 只有原生层成功合并后才推进差异基线；异常、换账号、乱序ACK不能吞掉更新。
    static let conversationsAckJS = #"""
    const state = window.__ddConversationDelta;
    if (!state?.pending || state.pending.revision !== revision) return false;
    state.baseline = state.pending.rows; state.pending = null;
    return true;
    """#

    struct ConversationDelta: Decodable {
        let items: [DYConversationRow]
        let revision: String
        let visible: Int
    }

    /// 返回 "none"（找不到列表）/ "bottom"（已到底，等懒加载）/ "moved"
    private static let scrollConversationsJS = #"""
    const root = document.querySelector('[class*="ConversationListwrapper"]');
    if (!root) return 'none';
    const list = [root, ...root.querySelectorAll('div')].find(e => e.scrollHeight > e.clientHeight + 5 && !e.closest('[class*="StrangerConversationList"]'));
    if (!list) return 'none';
    if (list.scrollTop + list.clientHeight >= list.scrollHeight - 2) {
      list.dispatchEvent(new Event('scroll', { bubbles: true }));
      return 'bottom';
    }
    list.scrollTop += Math.max(200, list.clientHeight * 0.8);
    list.dispatchEvent(new Event('scroll', { bubbles: true }));
    return 'moved';
    """#
    private static let scrollConversationsTopJS = #"""
    const root = document.querySelector('[class*="ConversationListwrapper"]');
    const list = root && [root, ...root.querySelectorAll('div')].find(e => e.scrollHeight > e.clientHeight + 5 && !e.closest('[class*="StrangerConversationList"]'));
    if (list) { list.scrollTop = 0; list.dispatchEvent(new Event('scroll', { bubbles: true })); }
    return !!list;
    """#

    private var root: some View {
        VStack(spacing: 0) {
            HStack {
                Text("消息").font(compactSidebar ? .headline : .title2.weight(.semibold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(height: theme.messages.headerHeight)
            .padding(.top, messageTopInset)
            .background(theme.messages.sidebarTint)
            .accessibilityIdentifier("douyin.messages.list.title")
            Divider()
            List {
                Group {
                    friendStrip
                    if #unavailable(iOS 27.1) { categoryStrip } else if isClassicChrome { categoryStrip }
                    conversationRows
                    if let error, recent.isEmpty {
                        VStack(spacing: 10) {
                            Text(error).font(.footnote).foregroundStyle(Color.primary.opacity(0.7)).multilineTextAlignment(.center)
                            Button("重试") { Task { await loadRoot() } }.buttonStyle(.bordered)
                        }
                        .padding(24)
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .ddScrollEdgeEffectHidden(true, for: .all)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .accessibilityIdentifier("douyin.messages.list")
            .transformAnchorPreference(key: DYMessageRowBoundsKey.self, value: .bounds) { bounds, viewport in
                bounds["viewport"] = viewport
            }
            .refreshable { await loadRoot() }
        }
        .background(theme.messages.sidebarTint)
        .foregroundStyle(Color.primary)
    }

    @ViewBuilder
    private var friendStrip: some View {
        if !friends.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(friends) { p in
                        Button { openFriend(p) } label: {
                            VStack(spacing: 6) {
                                CachedAsyncImage(url: p.avatar.flatMap(URL.init(string:))) { img in
                                    img.resizable().scaledToFill()
                                } placeholder: {
                                    Circle().fill(Color.primary.opacity(0.1))
                                }
                                .frame(width: 58, height: 58)
                                .clipShape(Circle())
                                .overlay(Circle().stroke(Color.primary.opacity(0.18), lineWidth: 1))
                                Text(p.name)
                                    .font(.caption)
                                    .foregroundStyle(Color.primary.opacity(0.85))
                                    .lineLimit(1)
                                    .frame(width: 64)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            // 横向 ScrollView 默认会铺进安全区（Duo 侧栏下面），裁回内容框
            .ddScrollClipDisabled(false)
            .clipped()
        }
    }

    private var categoryStrip: some View {
        Group {
            if compactSidebar {
                Menu {
                    Button("互动消息", systemImage: "heart") { selectCategory(.interactive) }
                    Button("粉丝消息", systemImage: "person") { selectCategory(.fans) }
                    Button("系统消息", systemImage: "bell") { selectCategory(.system) }
                    Button("陌生人消息", systemImage: "person.crop.circle.badge.questionmark") { selectCategory(.stranger) }
                } label: {
                    VStack(spacing: 5) {
                        Image(systemName: "square.grid.2x2").font(.title3)
                        Text("消息分类").font(.caption2)
                    }
                    .frame(maxWidth: .infinity, minHeight: 64)
                }
                .accessibilityIdentifier("douyin.messages.categories")
            } else {
                HStack(alignment: .top, spacing: 0) {
                    category(.interactive, icon: "heart.fill", tint: .pink,
                        badge: (counts[DYNoticeGroup.comment.rawValue] ?? 0) + (counts[DYNoticeGroup.digg.rawValue] ?? 0))
                    category(.fans, icon: "person.fill", tint: .blue, badge: counts[DYNoticeGroup.fans.rawValue] ?? 0)
                    category(.system, icon: "bell.fill", tint: .gray, badge: counts[DYNoticeGroup.system.rawValue] ?? 0)
                    category(.stranger, icon: "person.crop.circle.badge.questionmark", tint: .orange, badge: strangerBadge)
                }
                .padding(.horizontal, 8).padding(.vertical, 10)
            }
        }
        .buttonStyle(.plain)
    }

    private var isClassicChrome: Bool { chromeModeRaw == DDChromeMode.duoClassic.rawValue }

    /// 经典模式：系统竖栏里的分类胶囊（图标+文字，同视频页玻璃胶囊），聊天时多一个「更多」
    private var classicCategoryCapsule: some View {
        VStack(spacing: theme.media.actionItemSpacing) {
            railItem(.interactive, icon: "heart", title: "互动",
                     badge: (counts[DYNoticeGroup.comment.rawValue] ?? 0) + (counts[DYNoticeGroup.digg.rawValue] ?? 0))
            railItem(.fans, icon: "person", title: "粉丝", badge: counts[DYNoticeGroup.fans.rawValue] ?? 0)
            railItem(.system, icon: "bell", title: "系统", badge: counts[DYNoticeGroup.system.rawValue] ?? 0)
            railItem(.stranger, icon: "person.crop.circle.badge.questionmark", title: "陌生人", badge: strangerBadge)
            if navigation.isChat { chatMoreRailButton }
        }
        .padding(.vertical, 8)
        .frame(width: Self.railWidth)
        .ddGlassEffect(.regular, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("douyin.messages.rail")
    }

    private var chatMoreRailButton: some View {
        railButton(icon: "ellipsis", title: "更多", selected: showChatOptions, badge: 0,
                   id: "douyin.messages.more") { showChatOptions = true }
            .popover(isPresented: $showChatOptions) {
                if let web = chatModel.web, let id = navigation.chatID {
                    DYChatOptionsPopover(web: web, conversationID: id) {
                        Task { await readConversations() }
                    }
                    .ddPresentationCompactAdaptationPopover()
                }
            }
            .ddOnChange(of: showChatOptions) { _, showing in
                if !showing, let web = chatModel.web, let id = navigation.chatID {
                    Task { await DYChatWebBridge.closeOptions(web, id: id) }
                }
            }
    }

    private var rootBackButton: some View {
        Button("返回", systemImage: "chevron.backward") { if let onClose { onClose() } else { dismissRoot() } }
            .labelStyle(.iconOnly)
            .tint(.primary)
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityIdentifier("douyin.messages.close")
    }

    private var detailBackButton: some View {
        Button("返回", systemImage: "chevron.backward", action: backFromMessage)
            .labelStyle(.iconOnly)
            .tint(.primary)
            .frame(minWidth: 44, minHeight: 44)
            .disabled(openingChat != nil)
            .accessibilityIdentifier("douyin.messages.back")
    }

    /// 右侧竖栏里的四个分类：互动 / 粉丝 / 系统 / 陌生人，竖着排，带未读角标
    private var categoryRail: some View {
        VStack(spacing: 6) {
            railCategory(.interactive, icon: "heart.fill",
                         badge: (counts[DYNoticeGroup.comment.rawValue] ?? 0) + (counts[DYNoticeGroup.digg.rawValue] ?? 0))
            railCategory(.fans, icon: "person.fill", badge: counts[DYNoticeGroup.fans.rawValue] ?? 0)
            railCategory(.system, icon: "bell.fill", badge: counts[DYNoticeGroup.system.rawValue] ?? 0)
            railCategory(.stranger, icon: "person.crop.circle.badge.questionmark", badge: strangerBadge)
        }
        .padding(.vertical, 4)
    }

    private func railCategory(_ route: DYMsgRoute, icon: String, badge: Int) -> some View {
        let selected = navigation.category == route
        return Button { selectCategory(route) } label: {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(selected ? theme.accent.color(for: scheme) : Color.primary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
                .overlay(alignment: .topTrailing) {
                    if badge > 0 {
                        Text(badge > 99 ? "99+" : String(badge)).font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                            .padding(.horizontal, 4).padding(.vertical, 1.5)
                            .background(theme.accent.color(for: scheme), in: Capsule())
                            .offset(x: 2, y: 2)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(route == .system ? "系统消息" : route.title)
        .accessibilityValue(badge > 0 ? "\(badge) 条未读" : "")
        .accessibilityIdentifier("douyin.messages.rail.\(route)")
    }

    private func category(_ route: DYMsgRoute, icon: String, tint: Color, badge: Int) -> some View {
        Button { selectCategory(route) } label: {
            VStack(spacing: 7) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 34, height: 34)
                    .background(tint, in: Circle())
                    .overlay(alignment: .topTrailing) {
                        if badge > 0 {
                            Text(badge > 99 ? "99+" : String(badge)).font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                                .padding(.horizontal, 4).padding(.vertical, 2)
                                .background(theme.accent.color(for: scheme), in: Capsule())
                                .offset(x: 8, y: -4)
                        }
                    }
                Text(route == .system ? "系统消息" : route.title).font(.caption2)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .foregroundStyle(navigation.category == route ? theme.accent.color(for: scheme) : .primary)
            }
            .frame(maxWidth: .infinity, minHeight: 58)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("douyin.messages.\(route)")
        .accessibilityValue(badge > 0 ? "\(badge) 条未读" : "")
    }

    private func loadRoot() async {
        guard !loading else { return }
        loading = true
        defer { loading = false }
        let t0 = Date()
        let cache = DYMessageCache.shared
        await cache.prepare()
        let tPrep = Int(Date().timeIntervalSince(t0) * 1000)
        // 先还原本地数据，不清空列表、不挡着等网络；随后只合并增量。
        counts = cache.snapshot.counts
        friends = DYPeopleCache.shared.hasFriendsSnapshot ? DYPeopleCache.shared.friends : cache.snapshot.friends
        if conversations != cache.snapshot.conversations {
            conversations = cache.snapshot.conversations.sorted(by: DYConversationRow.byTimeDesc)
        }
        recent = cache.page(700)?.items ?? []
        // 进信息页的首屏成本：缓存直出花多久
        DYLiveModel.log("DDMSGROOT cached_ms=\(Int(Date().timeIntervalSince(t0) * 1000)) prepare_ms=\(tPrep) chats=\(conversations.count) recent=\(recent.count)")
        #if DEBUG
        if DYMessageFixture.enabled { return }
        #endif
        DYLiveModel.log("DDMSGCACHE restore root=\(recent.count) chats=\(conversations.count) friends=\(friends.count)")
        if let groups = try? await bridge.noticeCounts() {
            counts = cache.applyReadMask(Dictionary(groups.map { ($0.group, $0.count) }, uniquingKeysWith: { a, _ in a }))
            cache.snapshot.counts = counts
        }
        do {
            recent = try await cache.refresh(700, bridge: bridge).items
            error = nil
        } catch {
            if recent.isEmpty { self.error = error.localizedDescription }
        }
        if !DYPeopleCache.shared.hasFriendsSnapshot {
            // 朋友没有增量游标：整份只取一次并落盘，之后进消息页不再重拉。
            let fetched = (try? await bridge.followingUsers().items) ?? []
            if !fetched.isEmpty {
                DYPeopleCache.shared.mergeFriends(fetched, scope: cache.accountScope, complete: true)
                friends = DYPeopleCache.shared.friends
                cache.snapshot.friends = friends
            }
        } else if friends != DYPeopleCache.shared.friends {
            friends = DYPeopleCache.shared.friends
        }
        if friends.isEmpty {
            // familiar/atlist 有时整份空返回（换号后实测一直 0）：先用分享面板的最近联系人顶上，不落盘成朋友快照
            let fallback = DYPeopleCache.shared.contacts
                .filter { $0.kind == 1 && !($0.secUid ?? "").isEmpty }
                .prefix(20)
                .map { DYFriend(name: $0.name, avatar: $0.avatar, secUid: $0.secUid ?? "") }
            if !fallback.isEmpty { friends = Array(fallback) }
            DYLiveModel.log("DDMSGFRIENDS atlist=empty fallbackContacts=\(friends.count)")
        }
        cache.save()
    }

    /// Use the same native author screen as the recommendation feed.
    private func openFriend(_ f: DYFriend) {
        guard !f.secUid.isEmpty else { return }
        chatAuthor = .init(name: f.name, avatar: f.avatar, secUid: f.secUid)
    }

    /// 聊天网页里点了某人的头像/昵称（sec_uid）：用已知的会话/朋友资料补名字和头像，打开原生作者主页
    private func openUser(sec: String) {
        guard !sec.isEmpty, chatAuthor?.secUid != sec else { return }
        let row = (conversations + cache.strangerRows + cache.unfollowedRows).first { $0.sec == sec }
        let friend = friends.first { $0.secUid == sec }
        chatAuthor = .init(name: row?.name ?? friend?.name ?? "", avatar: row?.avatar ?? friend?.avatar, secUid: sec)
        DYLiveModel.log("DDMSGUSER open native author sec=\(sec.prefix(12)) known=\(row != nil || friend != nil)")
    }
}

// MARK: - 二级页（互动 / 粉丝 / 系统）

extension DYMessagesScreen {
    /// 顶栏红点用的未读合计。700 有数用 700，否则加总。
    static func badge(_ groups: [DYNoticeCount]) -> Int {
        DYNoticeBadge.total(from: groups.map { (group: $0.group, count: $0.count) },
                            allGroup: DYNoticeGroup.all.rawValue)
    }
}

/// 诊断：从首页点「消息」到信息页出现在屏幕上用了多久（DDMSGOPEN tap→appear）
@MainActor enum DYMessageOpenProbe {
    private static var tapAt: CFTimeInterval = 0
    private static var builtAt: CFTimeInterval = 0
    static func tapped() { tapAt = CACurrentMediaTime(); builtAt = 0 }
    /// body 第一次被算的时刻（在动画开始前）：tap→built 就是我们自己的准备成本
    static func built() { if tapAt > 0, builtAt == 0 { builtAt = CACurrentMediaTime() } }
    static func appeared() {
        guard tapAt > 0 else { return }
        let b = builtAt > 0 ? Int((builtAt - tapAt) * 1000) : -1
        DYLiveModel.log("DDMSGOPEN tap→built=\(b)ms tap→appear=\(Int((CACurrentMediaTime() - tapAt) * 1000))ms")
        tapAt = 0
    }
}

extension UIView {
    /// 当前第一响应者的类名（排查谁抢了焦点）
    var dyFirstResponderName: String? {
        if isFirstResponder { return String(describing: type(of: self)) }
        for sub in subviews { if let n = sub.dyFirstResponderName { return n } }
        return nil
    }
}

#if NEOX_DUO_APIS   // 只有 Xcode 27（iOS 27.1 SDK）能编译，CI 的 Xcode 26 编译不过
@available(iOS 27.1, *)
private struct DYVerticalBarOnly<Content: View>: View {
    @Environment(\.toolbarVerticalEdge) private var edge
    @ViewBuilder var content: () -> Content
    var body: some View {
        if edge != nil { content() }
    }
}
#endif

#if NEOX_DUO_APIS   // 只有 Xcode 27（iOS 27.1 SDK）能编译，CI 的 Xcode 26 编译不过
@available(iOS 27.1, *)
private struct DYHorizontalBarOnly<Content: View>: View {
    @Environment(\.toolbarVerticalEdge) private var edge
    @ViewBuilder var content: () -> Content
    var body: some View {
        if edge == nil { content() }
    }
}
#endif
