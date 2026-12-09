import SwiftUI
import Combine
import AVFoundation
import Photos


/// 「我」的两级：账号列表 → 某个平台的个人主页。
/// 单独定义在文件顶（不在 DYMineScreen 里）是为了让判据能按名字找到这个分层的存在。
enum DYMineStage {
    case accounts
    case profile
}

struct DYMineScreen: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.dyMineVisible) private var mineVisible
    @AppStorage(DDChromeMode.key) private var chromeModeRaw = DDChromeMode.classic.rawValue
    let bridge: DouyinBridge
    let onLogin: () -> Void
    let onAuthor: (DYAweme) -> Void
    var onMessages: (() -> Void)? = nil
    /// 嵌在信息页里（跟信息共用右侧栏）：不画自己的返回键、不做左缘返回
    var embedded = false
    /// 「我」是两层：第一级是**多平台账号列表**，点某个平台才进它的个人主页。
    /// 以前一进「我」就直接是抖音个人主页 —— 等于把某个平台的详情当成一级入口，
    /// 而 bilibili 等其它平台根本没有地方列出来。
    @State private var stage: DYMineStage = .accounts
    @State private var showSources = false
    @State private var showSettings = false
    @ObservedObject private var accountStore = DYAccountStore.shared
    /// 内存缓存：「我的」被重建（切 Tab / 经典模式底栏切换）时直接用上次的资料和列表，先出画面再后台刷新。
    /// 换账号时清空（accountChanged）。
    @MainActor static var cachedUser: DYUser?
    @MainActor static var cachedModels: [DYListKind: DYPagedModel] = [:]
    @MainActor static var cachedKind: DYListKind = .post
    @State private var user: DYUser? = DYMineScreen.cachedUser
    @State private var userErr: String?
    @State private var kind: DYListKind = DYMineScreen.cachedKind
    @State private var models: [DYListKind: DYPagedModel] = DYMineScreen.cachedModels
    @State private var likeResyncTask: Task<Void, Never>?
    @State private var open: DYListTarget?
    @State private var relations: DYRelationsTarget?
    @State private var manageMsg: String?
    @State private var confirmClearHistory = false
    @State private var clearingHistory = false
    /// App 内登录页（DYAppLoginScreen）；检测到未登录时进「我的」先弹它
    @State private var showLogin = false
    /// B 站账号密码登录（内容本身不需要登录，登录是为了关注/收藏/历史与关注流）
    @State private var showBilibiliLogin = false
    @State private var showAccounts = false
    /// 发布作品：开抖音创作者中心的上传页（DYUploadScreen），关掉后刷新作品列表
    @State private var showUpload = false
    /// 功能中心（开关表）sheet
    @State private var showFeatures = false
    /// 批量管理（作品 / 喜欢 / 收藏）：多选后删除、改可见范围、取消喜欢 / 收藏、放进收藏夹
    @State private var managing = false
    @State private var picked: Set<String> = []
    @State private var batchBusy = false
    @State private var confirmBatch: DYMineBatch?
    @State private var moveTarget: [String]?
    /// 「收藏」下的分类（网页版同款：收藏夹 / 视频 / 音乐 / 合集 / 短剧）
    @State private var collectSub: DYCollectSub = .video
    /// 这次打开期间已经自动弹过登录：放在静态里——简洁 / 极简模式在信息 ⇄ 我的之间切换会重建「我的」，
    /// @State 会被重置，导致每切回来一次就再弹一次登录
    private static var autoLoginShownAt: Date?
    private var autoLoginShown: Bool {
        get { Self.autoLoginShownAt.map { Date().timeIntervalSince($0) < 120 } ?? false }
        nonmutating set { Self.autoLoginShownAt = newValue ? Date() : nil }
    }

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        NavigationStack {
            stageView
                // 左缘右滑返回（和左上「返回」同条件：经典模式下「我的」是底部 Tab，没有上一层）
                // 左滑退出：两级都要能退（用户反馈一级账号列表既没有返回键也划不走）
                .dyEdgeBack(enabled: !embedded && chromeModeRaw != DDChromeMode.duoClassic.rawValue) { dismiss() }
                .modifier(DYSystemTabBar())
                .navigationTitle(stage == .accounts ? "我" : (user?.name ?? "我"))
                // 三个标签页统一大标题：切页时标题位置不跳，才像同一个 App
                .navigationBarTitleDisplayMode(.large)
                .dyIMPresentation(scheme)
                .toolbar(embedded ? .hidden : .automatic, for: .navigationBar)
                .toolbar {
                    // 返回键两级都在：一级回上一层页面，二级回账号列表
                    if !embedded && chromeModeRaw != DDChromeMode.duoClassic.rawValue {
                        ToolbarItem(placement: .navigation) {
                            Button("返回", systemImage: "chevron.backward") {
                                if stage == .profile { stage = .accounts } else { dismiss() }
                            }
                            .accessibilityIdentifier("douyin.mine.back")
                            .accessibilityIdentifier("mine.back")
                        }
                    }
                    // 嵌在信息页（简洁 / 极简）时「账号」在右侧栏，顶栏不放，免得跟返回键挤在一起
                    if !embedded && stage == .profile {
                        ToolbarItem(placement: .primaryAction) {
                            Button("账号", systemImage: "person.2.circle") { showAccounts = true }
                                .accessibilityIdentifier("douyin.mine.accounts")
                        }
                    }
                }
        }
        .sheet(isPresented: $showSources) { NavigationStack { DYSourceCenterScreen() } }
        .sheet(isPresented: $showSettings) { DYSettingsScreen() }
        .onReceive(NotificationCenter.default.publisher(for: .dyOpenAccounts)) { _ in if embedded { showAccounts = true } }
        .sheet(isPresented: $showAccounts) {
            DYAccountsScreen(onChanged: { Task { await accountChanged() } },
                             onAddAccount: {
                                 // 添加账号：先把当前账号存好并退出本机登录态，再弹登录页
                                 Task {
                                     await DYAccountStore.shared.signOut()
                                     await accountChanged(showLoginAfter: true)
                                 }
                             })
        }

    }

    /// 切换 / 退出 / 添加账号后：签名页重载，清空当前页面数据，重新读资料
    private func accountChanged(showLoginAfter: Bool = false) async {
        cancelLikeResync()
        DYLikeSyncCenter.shared.reset(reason: "accountChanged")
        user = nil; userErr = nil; models = [:]
        Self.cachedUser = nil; Self.cachedModels = [:]
        bridge.reload()
        onLogin()   // 外层刷新推荐流
        try? await Task.sleep(for: .seconds(2))
        await loadSelf()
        if showLoginAfter { try? await Task.sleep(for: .milliseconds(400)); showLogin = true }
    }

    private func loadSelf() async {
        #if DEBUG
        // UI 测试：假的已登录资料，用来检查「我的」页头布局（不读真账号）
        if ProcessInfo.processInfo.environment["DOUDUO_SELF_FIXTURE"] == "1" {
            user = DYUser(name: "测试账号", avatar: nil, signature: "这是一段测试用的个人简介，用来检查页头布局。",
                          secUid: "fixture", uid: "1", followers: 1280, following: 96, likes: 35600, works: 42,
                          ip: "IP属地：广东", cover: nil)
            userErr = nil
            if user != nil { models = [:]; ensure(kind) }
            return
        }
        #endif
        let previous = user
        do {
            let u = try await bridge.selfProfile()
            user = u; userErr = nil
            Self.cachedUser = u
            await DYAccountStore.shared.remember(u)   // 登录过的账号存起来，之后可直接切换
        } catch {
            // 有缓存资料时网络抖一下不顶掉页面
            if user == nil { userErr = error.localizedDescription }
            DYLiveModel.log("DDMINE self err " + error.localizedDescription)
        }
        // 同一账号再进来：列表沿用缓存（不清空、不重拉），只有换了账号才重建
        if let u = user, previous?.secUid != u.secUid {
            cancelLikeResync()
            DYLikeSyncCenter.shared.reset(reason: "secUidChanged")
            models = [:]; Self.cachedModels = [:]; ensure(kind)
        } else if user != nil, models.isEmpty {
            models = [:]; Self.cachedModels = [:]; ensure(kind)
        }
    }

    /// 两级页面（账号列表 / 平台主页）
    @ViewBuilder
    private var stageView: some View {
        switch stage {
        case .accounts: accountsHome
        case .profile: content
        }
    }

    /// 第一级：登录的多平台账号 + 非账号类的入口（数据源 / 设置）。
    /// 抖音那一行显示的是真账号（`DYAccountStore`），点进去才是原来的「我的」整页。
    private var accountsHome: some View {
        List {
            Section {
                if accountStore.accounts.isEmpty {
                    Button {
                        stage = .profile
                    } label: {
                        accountRow(symbol: "play.square.fill", tint: DYDesign.Palette.brandDouyin, name: "抖音",
                                   detail: "未登录 · 点进去登录", chevron: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("mine.account.douyin")
                } else {
                    ForEach(accountStore.accounts) { account in
                        Button {
                            stage = .profile
                        } label: {
                            accountRow(symbol: "play.square.fill", tint: DYDesign.Palette.brandDouyin, name: account.name,
                                       detail: account.id == accountStore.currentID ? "当前账号" : "点进去看主页",
                                       chevron: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("mine.account.douyin.\(account.id)")
                    }
                }
                accountRow(symbol: "sparkles", tint: DYDesign.Palette.brandBilibili, name: "Bilibili",
                           detail: DYIdentityStore.load().isSignedIn
                               ? "已登录 · \(DYIdentityStore.load().nickname)" : "匿名可取数，登录后内容更多",
                           chevron: true)
                    .contentShape(Rectangle())
                    // 点 B 站原来弹的是**抖音**登录页（登完也不是 B 站账号 = "登录不了"）。
                    // 现在给真正的 B 站登录：账号 + 密码（原生 RSA 加密，不走网页桥）。
                    .onTapGesture { showBilibiliLogin = true }
                    .accessibilityIdentifier("mine.account.bilibili")
            } header: {
                Text("账号")
            } footer: {
                Text("每个平台一个身份，取数时各用各的；匿名也能看，不用先登录。")
            }

            appsSection
        }
        .listStyle(.insetGrouped)
        .accessibilityIdentifier("mine.accounts.list")
    }

    private func accountRow(symbol: String, tint: Color, name: String,
                            detail: String, chevron: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 38, height: 38)
                .background(tint.opacity(0.14),
                            in: RoundedRectangle(cornerRadius: DYDesign.Radius.small, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(DYDesign.Font.rowTitle).foregroundStyle(DYDesign.Palette.textPrimary)
                Text(detail).font(DYDesign.Font.caption).foregroundStyle(DYDesign.Palette.textSecondary)
            }
            Spacer(minLength: 8)
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    /// 「应用」分组（单独拆出来：合并进 content 会让类型检查超时）
    private var appsSection: some View {
        Section("应用") {
            Button {
                NotificationCenter.default.post(name: .dyOpenMessages, object: nil)
            } label: {
                Label("信息", systemImage: "bubble.left.and.bubble.right")
            }
            .accessibilityIdentifier("mine.messages")

            Button {
                showSources = true
            } label: {
                Label("数据源", systemImage: "antenna.radiowaves.left.and.right")
            }
            .accessibilityIdentifier("mine.sources")

            Button {
                showSettings = true
            } label: {
                Label("设置", systemImage: "gearshape")
            }
            .accessibilityIdentifier("mine.settings")
        }
    }

    /// 嵌入信息页时的顶部标题（单独拆出来：合并进 content 会让类型检查超时）
    @ViewBuilder
    private var embeddedTitle: some View {
        if embedded {
            HStack {
                Text("我的").font(.title2.weight(.semibold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(height: theme.messages.headerHeight)
            .accessibilityIdentifier("douyin.mine.title")
        }
    }

    /// 顶部（标题 / 头像资料 / 发布 / 功能中心入口）。
    /// 拆成独立属性不是"为了好看"：整块塞进 content 会让 Swift 类型检查超时（CI 实测报错过）。
    @ViewBuilder
    private var contentTop: some View {
        VStack(spacing: 0) {
            embeddedTitle
            header.padding(.horizontal, 16).padding(.bottom, 12)
            if user != nil {
                Button { showUpload = true } label: {
                    Label("发布作品", systemImage: "plus.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(.pink)
                .padding(.horizontal, 16).padding(.bottom, 10)
                .accessibilityIdentifier("douyin.mine.upload")
            }

            // 功能中心入口（开关表的另一个门：不想翻「设置 → 功能中心」时从这里进）
            Button { showFeatures = true } label: {
                Label("功能中心", systemImage: "switch.2")
                    .font(.footnote.weight(.medium))
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .buttonStyle(.bordered)
            .padding(.horizontal, 16).padding(.bottom, 8)
            .accessibilityIdentifier("douyin.mine.features")
        }
    }

    /// 作品分类切换条（收藏 / 作品 / 喜欢 …）
    private var kindSelector: some View {
        HStack(spacing: 22) {
            ForEach(DYListKind.allCases) { k in
                Button { kind = k } label: {
                    VStack(spacing: 5) {
                        Text(k.title).font(.subheadline.weight(kind == k ? .bold : .medium))
                            .foregroundStyle(Color.primary.opacity(kind == k ? 1 : 0.6))
                        Capsule().fill(Color.primary).frame(width: 18, height: 2.5).opacity(kind == k ? 1 : 0)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("douyin.mine.\(k.rawValue)")
            }
        }
        .padding(.bottom, 6)
    }

    private var content: some View {
        VStack(spacing: 0) {
            contentTop

            kindSelector

            if kind == .collect && !managing {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(DYCollectSub.allCases) { c in
                            Button { collectSub = c } label: {
                                Text(c.title).font(.caption.weight(collectSub == c ? .semibold : .regular))
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .background(Capsule().fill(Color.primary.opacity(collectSub == c ? 0.16 : 0.06)))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("douyin.mine.collect.\(c.rawValue)")
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 6)
            }

            if (kind.supportsBatch && !(kind == .collect && collectSub != .video)) || kind == .history || manageMsg != nil {
                HStack(spacing: 10) {
                    if let manageMsg {
                        Text(manageMsg).font(.caption).foregroundStyle(.orange).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                    if kind.supportsBatch && !(kind == .collect && collectSub != .video) {
                        if managing {
                            Text("已选 \(picked.count)").font(.caption).foregroundStyle(.secondary)
                            Button("全选") { picked = Set(models[kind]?.items.map(\.id) ?? []) }
                                .font(.caption).accessibilityIdentifier("douyin.mine.batch.all")
                            Button("完成") { managing = false; picked = [] }
                                .font(.caption.weight(.semibold)).accessibilityIdentifier("douyin.mine.batch.done")
                        } else {
                            Button("管理", systemImage: "checklist") { managing = true; picked = []; manageMsg = nil }
                                .font(.caption).accessibilityIdentifier("douyin.mine.batch")
                        }
                    }
                    if kind == .history {
                        Button(clearingHistory ? "清空中…" : "清空历史", systemImage: "trash") { confirmClearHistory = true }
                            .font(.caption)
                            .disabled(clearingHistory)
                            .accessibilityIdentifier("douyin.mine.history.clear")
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 6)
            }

            if kind == .collect && collectSub != .video {
                Group {
                    switch collectSub {
                    case .folders: DYCollectsFoldersScreen(bridge: bridge, onAuthor: onAuthor, embedded: true)
                    case .music: DYCollectedMusicScreen(bridge: bridge, embedded: true)
                    case .mix: DYCollectedMixesScreen(bridge: bridge, onAuthor: onAuthor, embedded: true)
                    case .series: DYCollectedMixesScreen(bridge: bridge, onAuthor: onAuthor, series: true, embedded: true)
                    case .video: EmptyView()
                    }
                }
                .id(collectSub)
                .scrollContentBackground(.hidden)
            } else if let m = models[kind] {
                DYMineList(model: m, showsPlayCount: kind.isWorks,
                           removeTitle: kind == .later ? "移出稍后再看" : nil,
                           onRemove: kind == .later ? { a in Task { await removeLater(a, from: m) } } : nil,
                           onRefresh: { await pullRefresh(m) },
                           selection: managing && kind.supportsBatch ? $picked : nil) { i in
                    open = DYListTarget(title: kind.title, items: m.items, start: i, model: m)
                }
                .id(kind)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if managing && kind.supportsBatch { batchBar(m) }
                }
            }
        }
        .background(alignment: .top) {
            DYSelfProfileBackdrop(cover: user?.cover)
        }
        .background(Color.ddBackground.ignoresSafeArea())
        .task {
            #if DEBUG
            // UI-only entry fixture: a real public work, never a fake account list.
            if ProcessInfo.processInfo.environment["DOUDUO_COMMENT_ENTRY"] == "mine",
               let id = ProcessInfo.processInfo.environment["DOUDUO_VIDEO_ID"],
               let item = try? await bridge.awemeDetail(id) {
                open = DYListTarget(title: "评论布局回归", items: [item], start: 0, model: nil)
                return
            }
            #endif
            DYLiveModel.log("DDMINE appear cachedUser=\(user != nil) lists=\(models.count)")
            // 未登录：进「我的」先弹登录。看共享 cookie 有没有 sessionid，不等资料接口——
            // 真机上签名页没加载好时接口报的是「页面还没加载好 / 被拦截」，不是「未登录」，以前因此不弹
            #if DEBUG
            let selfFixture = ProcessInfo.processInfo.environment["DOUDUO_SELF_FIXTURE"] == "1"
            #else
            let selfFixture = false
            #endif
            if !selfFixture, !autoLoginShown, !(await DYLoginState.hasSession()) {
                autoLoginShown = true
                DYLiveModel.log("DDAPPLOGIN auto-show (no sessionid)")
                showLogin = true
            }
            await loadSelf()
            // cookie 还在但会话已失效（抖音侧退出 / 过期）：资料接口说未登录，也弹
            if user == nil, !autoLoginShown, userErr?.contains("未登录") == true {
                autoLoginShown = true
                DYLiveModel.log("DDAPPLOGIN auto-show (profile 未登录)")
                showLogin = true
            }
        }
        .sheet(isPresented: $showFeatures) {
            NavigationStack { DYFeatureCenterScreen() }
        }
        .sheet(isPresented: $showBilibiliLogin) {
            DYBilibiliLoginScreen(onDone: { showBilibiliLogin = false; onLogin() })
        }
        .sheet(isPresented: $showBilibiliInfo) {
            NavigationStack {
                List {
                    Section {
                        Text("B 站的视频走官方公开接口（推荐流 + 播放地址），**不登录也能看**。")
                        Text("账号登录还没接：抖音那套网页登录桥只抓抖音的 cookie；B 站要单独接一套，"
                             + "所以这里不做假的登录入口。")
                    } header: { Text("Bilibili") }
                    Section {
                        Text("登录后会多出的能力：关注/收藏/历史、关注流推荐。")
                            .foregroundStyle(DYDesign.Palette.textSecondary)
                    }
                }
                .navigationTitle("关于 B 站账号")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) {
                    Button("知道了") { showBilibiliInfo = false }
                        .accessibilityIdentifier("mine.bilibili.info.close")
                } }
                .accessibilityIdentifier("mine.bilibili.info")
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showLogin, onDismiss: {
            // 网页登录组件把登录态写进共享 cookie：签名页重载后再读一次资料
            bridge.reload()
            NotificationCenter.default.post(name: .dyAccountChanged, object: nil)   // 会话列表当场重拉
            Task { try? await Task.sleep(for: .seconds(2)); await loadSelf() }
            onLogin()
        }) {
            DYAppLoginScreen()
        }
        .onAppear {
            ensure(kind)
            reconcileLikesIfVisible()
        }
        .onDisappear { cancelLikeResync() }
        .ddOnChange(of: mineVisible) { _, visible in
            if visible { reconcileLikesIfVisible() } else { cancelLikeResync() }
        }
        .ddOnChange(of: kind) { _, k in
            manageMsg = nil; managing = false; picked = []; Self.cachedKind = k; ensure(k)
            reconcileLikesIfVisible()
        }
        .onReceive(DYLikeSyncCenter.shared.$lastChange) { _ in reconcileLikesIfVisible() }
        .ddOnChange(of: open?.id) { _, opened in
            if opened == nil { reconcileLikesIfVisible() }
        }
        .confirmationDialog(confirmBatch?.title ?? "", isPresented: Binding(get: { confirmBatch != nil }, set: { if !$0 { confirmBatch = nil } }),
                            titleVisibility: .visible) {
            if let b = confirmBatch {
                Button(b.button, role: b.destructive ? .destructive : nil) { Task { await runBatch(b) } }
                    .accessibilityIdentifier("douyin.mine.batch.confirm")
            }
            Button("取消", role: .cancel) {}
        } message: { Text(confirmBatch?.message ?? "") }
        .sheet(item: Binding(get: { moveTarget.map { DYMoveRequest(ids: $0) } }, set: { moveTarget = $0?.ids })) { req in
            DYCollectsFolderPicker(bridge: bridge, ids: req.ids) { msg in
                manageMsg = msg; managing = false; picked = []
            }
        }

        .alert("清空观看历史？", isPresented: $confirmClearHistory) {
            Button("清空", role: .destructive) { Task { await clearHistory() } }
            Button("取消", role: .cancel) {}
        } message: { Text("清空后找不回来。") }
        .fullScreenCover(item: $open) { t in
            DYListPlayer(bridge: bridge, title: t.title, playback: t.playback,
                         loadMore: t.model.map { m in { await m.loadMore() } }, onAuthor: onAuthor, presentsAuthor: true)
        }
        .fullScreenCover(item: $relations) { t in
            DYRelationsScreen(bridge: bridge, kind: t.kind, uid: t.user.uid, secUid: t.user.secUid, manageFollowers: true)
        }
        .fullScreenCover(isPresented: $showUpload, onDismiss: {
            // 发完回来：作品数和「作品」栏重拉（抖音转码审核要一会儿，刚发的可能稍后才出现）
            Task {
                await refreshProfile()
                models[.post] = nil; Self.cachedModels[.post] = nil
                if kind == .post { ensure(.post) }
            }
        }) {
            DYUploadScreen()
        }
    }

    /// 下拉刷新：资料（粉丝 / 获赞 / 作品数）和当前这一栏一起重拉
    /// 其它栏的缓存作废，切过去时再拉新的。拉不到就保留原内容。
    private func pullRefresh(_ m: DYPagedModel) async {
        DYLiveModel.log("DDMINE pull-refresh kind=\(kind.rawValue)")
        if kind == .like { cancelLikeResync() }
        async let profile: Void = refreshProfile()
        await m.refresh(explicit: true)
        await profile
        let current = kind
        for k in models.keys where k != current { models[k] = nil }
        Self.cachedModels = models
    }

    private func cancelLikeResync() {
        likeResyncTask?.cancel()
        likeResyncTask = nil
    }

    private func applyLikeProjection() {
        guard let m = models[.like], m.hasLoadedFirstPage else { return }
        let projected = DYLikeSyncCenter.shared.project(items: m.items)
        let sameIDs = m.items.count == projected.count && zip(m.items, projected).allSatisfy {
            $0.id == $1.id && $0.userDigged == $1.userDigged
        }
        if !sameIDs { m.items = projected }
    }

    private func reconcileLikesIfVisible() {
        guard let m = models[.like] else { return }
        applyLikeProjection()
        #if DEBUG
        if ProcessInfo.processInfo.environment["DOUDUO_GRID_FIXTURE"] == "1" { return }
        #endif
        guard mineVisible, kind == .like, open == nil, m.hasLoadedFirstPage, !m.loading else { return }
        let sync = DYLikeSyncCenter.shared
        let stale = sync.lastSyncedAt.map { Date().timeIntervalSince($0) > 15 } ?? true
        guard sync.state.needsLikePageSync || sync.hasPendingAdds || stale else { return }
        startLikesPageSync(m, delayFirst: false)
    }

    private func startLikesPageSync(_ m: DYPagedModel, delayFirst: Bool) {
        cancelLikeResync()
        likeResyncTask = Task {
            if delayFirst {
                try? await Task.sleep(for: .seconds(2.5))
            } else {
                await m.refresh(explicit: false)
                guard !Task.isCancelled, mineVisible, kind == .like, open == nil, DYLikeSyncCenter.shared.hasPendingAdds else { return }
                try? await Task.sleep(for: .seconds(2.5))
            }
            guard !Task.isCancelled, mineVisible, kind == .like, open == nil,
                  DYLikeSyncCenter.shared.hasPendingAdds, !m.loading else { return }
            await m.refresh(explicit: false)
        }
    }

    private func refreshProfile() async {
        if let u = try? await bridge.selfProfile() {
            user = u; userErr = nil
            Self.cachedUser = u
        }
    }

    /// 移出稍后再看。抖音确认了才从列表里拿掉。
    private func removeLater(_ a: DYAweme, from m: DYPagedModel) async {
        do {
            switch try await bridge.removeWatchLater(a.id) {
            case .ok: m.items.removeAll { $0.id == a.id }; manageMsg = nil
            case .notLoggedIn: manageMsg = "抖音未登录"
            case .failed(let why): manageMsg = "没移出去：" + why
            }
        } catch { manageMsg = "没移出去：" + error.localizedDescription }
    }

    /// 清空观看历史。成功后重新拉一遍，以抖音那边为准。
    private func clearHistory() async {
        guard !clearingHistory else { return }
        clearingHistory = true
        defer { clearingHistory = false }
        do {
            switch try await bridge.clearHistory() {
            case .ok:
                manageMsg = nil
                if let m = models[.history] { m.reset(); await m.loadMore() }
            case .notLoggedIn: manageMsg = "抖音未登录"
            case .failed(let why): manageMsg = "没清掉：" + why
            }
        } catch { manageMsg = "没清掉：" + error.localizedDescription }
    }

    /// 批量管理底栏：按当前栏给能做的操作
    private func batchBar(_ m: DYPagedModel) -> some View {
        let ids = m.items.filter { picked.contains($0.id) }.map(\.id)
        return HStack(spacing: 10) {
            switch kind {
            case .post, .secret:
                Menu {
                    ForEach([DYWorkAction.makePublic, .friendsOnly, .makePrivate], id: \.rawValue) { a in
                        Button(a.title) { confirmBatch = .works(a, ids) }
                    }
                } label: { Label("可见范围", systemImage: "eye") }
                    .accessibilityIdentifier("douyin.mine.batch.visibility")
                Button("删除", systemImage: "trash", role: .destructive) { confirmBatch = .works(.delete, ids) }
                    .accessibilityIdentifier("douyin.mine.batch.delete")
            case .like:
                Button("取消喜欢", systemImage: "heart.slash", role: .destructive) { confirmBatch = .unlike(ids) }
                    .accessibilityIdentifier("douyin.mine.batch.unlike")
            case .collect:
                Button("放进收藏夹", systemImage: "folder.badge.plus") { moveTarget = ids }
                    .accessibilityIdentifier("douyin.mine.batch.move")
                Button("取消收藏", systemImage: "star.slash", role: .destructive) { confirmBatch = .uncollect(ids) }
                    .accessibilityIdentifier("douyin.mine.batch.uncollect")
            default: EmptyView()
            }
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.bordered)
        .disabled(ids.isEmpty || batchBusy)
        .overlay { if batchBusy { ProgressView() } }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(.bar)
    }

    /// 执行批量操作：抖音确认了才从列表里拿掉；部分失败的留着并说明
    private func runBatch(_ b: DYMineBatch) async {
        guard !batchBusy, let m = models[kind] else { return }
        batchBusy = true
        defer { batchBusy = false }
        let chosen = m.items.filter { b.ids.contains($0.id) }
        do {
            let r: DYBatchResult
            switch b {
            case .works(let a, let ids): r = try await bridge.manageMyWorks(ids, action: a)
            case .unlike: r = try await bridge.cancelLikes(chosen)
            case .uncollect: r = try await bridge.cancelCollects(chosen)
            }
            switch r.result {
            case .ok:
                let done = Set(b.ids).subtracting(r.failedIDs)
                if b.removesFromList { m.items.removeAll { done.contains($0.id) } }
                if case .unlike = b {
                    for id in done { DYLikeSyncCenter.shared.record(id: id, item: nil, liked: false) }
                }
                manageMsg = r.failedIDs.isEmpty ? "\(b.button)完成（\(done.count) 条）" : "\(done.count) 条成功，\(r.failedIDs.count) 条没处理掉"
                picked = Set(r.failedIDs)
                if r.failedIDs.isEmpty { managing = false }
                if case .works(let a, _) = b {
                    await refreshProfile()
                    // 改了可见范围：作品 ⇄ 私密作品 两栏都可能变，另一栏下次进来重拉
                    if a != .delete {
                        m.items.removeAll { done.contains($0.id) && ((kind == .secret) != (a == .makePrivate)) }
                        for other in [DYListKind.post, .secret] where other != kind { models[other] = nil; Self.cachedModels[other] = nil }
                    }
                }
            case .notLoggedIn: manageMsg = "抖音未登录"
            case .failed(let why): manageMsg = "\(b.button)失败：" + why
            }
        } catch { manageMsg = "\(b.button)失败：" + error.localizedDescription }
    }

    private func ensure(_ k: DYListKind) {
        #if DEBUG
        if ProcessInfo.processInfo.environment["DOUDUO_COMMENT_ENTRY"] == "mine" { return }
        if ProcessInfo.processInfo.environment["DOUDUO_GRID_FIXTURE"] == "1" {
            guard models[k] == nil else { return }
            // 夹具：每拉一次第一页记一笔，UI 测试据此确认下拉刷新真的重拉了
            let model = DYPagedModel { cur in
                DYLiveModel.log("DDMINE fixture fetch cursor=\(cur)")
                return (items: DYFeedModel.hashtagFixtures, cursor: "0", hasMore: false)
            }
            models[k] = model
            Task { await model.loadMore() }
            return
        }
        #endif
        guard models[k] == nil else { return }
        let reconcileLike: ((_ reqCursor: String, _ server: DYPagedModel.PagePayload, _ existing: DYPagedModel.PagePayload, _ explicit: Bool) -> DYPagedModel.PagePayload)? = k == .like ? { reqCursor, server, existing, explicit in
            if reqCursor == "0" {
                return DYLikeSyncCenter.shared.reconcileFirstPage(server: server, existing: existing, explicit: explicit)
            }
            return (DYLikeSyncCenter.shared.filterPageItems(server.items), server.cursor, server.hasMore)
        } : nil
        let m = DYPagedModel(fetch: { [bridge] cur in
            let r = try await bridge.myList(k, cursor: cur)
            // 诊断：「我的」作品封面不显示——看接口给没给封面地址、是什么样的地址
            let noCover = r.items.filter { ($0.cover ?? "").isEmpty }.count
            let sample = r.items.first?.cover ?? "-"
            DYLiveModel.log("DDMINE list=\(k.rawValue) n=\(r.items.count) noCover=\(noCover) sample=\(sample)")
            return r
        }, reconcile: reconcileLike)
        models[k] = m
        Self.cachedModels[k] = m
        Task {
            await m.loadMore()
            if k == .like, mineVisible, kind == .like, open == nil, DYLikeSyncCenter.shared.hasPendingAdds {
                startLikesPageSync(m, delayFirst: true)
            }
        }
    }

    @ViewBuilder
    private var header: some View {
        if let u = user {
            DYUserHeader(user: u,
                         onFollowing: { relations = DYRelationsTarget(kind: .following, user: u) },
                         onFollowers: { relations = DYRelationsTarget(kind: .followers, user: u) })
        } else if let e = userErr {
            VStack(spacing: 10) {
                Text(e.contains("未登录") ? "还没登录抖音" : e).foregroundStyle(Color.primary.opacity(0.8)).font(.subheadline)
                Button("去登录") { showLogin = true }.buttonStyle(.borderedProminent).tint(.pink)
                    .accessibilityIdentifier("douyin.mine.login")
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
        } else {
            ProgressView().tint(.primary).frame(height: 80)
        }
    }
}

private struct DYMineList: View {
    @ObservedObject var model: DYPagedModel
    var showsPlayCount = false
    var removeTitle: String? = nil
    var onRemove: ((DYAweme) -> Void)? = nil
    var onRefresh: (() async -> Void)? = nil
    var selection: Binding<Set<String>>? = nil
    let onOpen: (Int) -> Void
    var body: some View {
        DYGrid(items: model.items, hasMore: model.hasMore, loading: model.loading, error: model.error,
               onLoadMore: { Task { await model.loadMore() } }, onOpen: onOpen, showsPlayCount: showsPlayCount,
               removeTitle: removeTitle, onRemove: onRemove, onRefresh: onRefresh, selection: selection)
    }
}

/// 「我的」页顶部封面。没有 URL、URL 无效或图片失败时不画这层，页面仍是原来的黑底。
private struct DYSelfProfileBackdrop: View {
    let cover: String?

    private var url: URL? {
        guard let cover, !cover.isEmpty, let url = URL(string: cover),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return nil }
        return url
    }

    var body: some View {
        if let url {
            // 宽度写死为容器宽度：以前 scaledToFill 后接 .frame(maxWidth: .infinity)，
            // 封面比例比容器宽时这个框会按图片自身宽度撑开（居中），clipped 只裁到撑开后的框，
            // 右边就画出容器、盖到右侧栏那一列（合屏时最明显）。顶部仍延伸到状态栏。
            GeometryReader { geo in
                let inset = geo.safeAreaInsets
                let width = max(0, geo.size.width - inset.leading - inset.trailing)
                CachedAsyncImage(url: url, thumbnailMaxPixel: 1600) { image in
                    image.resizable().scaledToFill()
                        .frame(width: width, height: 240)
                        .clipped()
                        .overlay {
                            LinearGradient(
                                colors: [.ddBackground.opacity(0.88), .ddBackground.opacity(0.72), .ddBackground],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        }
                } placeholder: {
                    Color.clear
                }
                .frame(width: width, height: 240)
                .padding(.leading, inset.leading)
            }
            .ignoresSafeArea(edges: .top)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

struct DYUserHeader: View {
    let user: DYUser
    /// 「关注 / 粉丝」数字可点（传了回调才显示为按钮）；不传保持纯展示，作者页不受影响
    var onFollowing: (() -> Void)? = nil
    var onFollowers: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                CachedAsyncImage(url: user.avatar.flatMap(URL.init(string:))) { img in img.resizable().scaledToFill() }
                    placeholder: { Color.primary.opacity(0.1) }
                    .frame(width: 72, height: 72).clipShape(Circle())
                VStack(alignment: .leading, spacing: 4) {
                    Text(user.name).font(.title3.weight(.bold)).foregroundStyle(Color.primary)
                    if let ip = user.ip, !ip.isEmpty {
                        Text(ip).font(.caption).foregroundStyle(Color.primary.opacity(0.55))
                    }
                }
            }
            HStack(spacing: 20) {
                stat(user.likes, "获赞")
                statTap(user.following, "关注", onFollowing, "douyin.header.following")
                statTap(user.followers, "粉丝", onFollowers, "douyin.header.followers")
                stat(user.works, "作品")
            }
            if !user.signature.isEmpty {
                Text(user.signature).font(.footnote).foregroundStyle(Color.primary.opacity(0.75)).lineLimit(3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    private func stat(_ n: Int, _ t: String) -> some View {
        HStack(spacing: 4) {
            Text(DYFormat.count(n)).font(.subheadline.weight(.bold)).foregroundStyle(Color.primary)
            Text(t).font(.caption).foregroundStyle(Color.primary.opacity(0.6))
        }
    }
    @ViewBuilder
    private func statTap(_ n: Int, _ t: String, _ act: (() -> Void)?, _ id: String) -> some View {
        if let act {
            Button(action: act) {
                stat(n, t).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(id)
        } else {
            // Read-only author statistics use the same colors as interactive
            // account statistics; a disabled Button would dim only these two.
            stat(n, t).accessibilityIdentifier(id)
        }
    }
}

// MARK: - 作者主页（资料卡 + 原生作品网格；网页版只作兜底）

#if DEBUG
private struct DYSelfProfileBackdropPreview: View {
    let cover: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DYUserHeader(user: DYUser(
                name: "预览", avatar: nil, signature: "封面预览",
                secUid: "preview", uid: "0", followers: 12, following: 3,
                likes: 40, works: 5, ip: nil, cover: cover))
                .padding(16)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(alignment: .top) { DYSelfProfileBackdrop(cover: cover) }
        .background(Color.ddBackground)
    }
}

#Preview("无封面") {
    DYSelfProfileBackdropPreview(cover: nil)

}

#Preview("无效地址") {
    DYSelfProfileBackdropPreview(cover: "not a url")

}
#endif
