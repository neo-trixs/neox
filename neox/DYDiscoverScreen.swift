//
//  DYDiscoverScreen.swift
//  「发现」标签：媒体只是这里的一个小模块，不是整个 App 的全部。
//
//  设计上跟「会话」「我」同一套骨架（Telegram 风格列表 + 大标题 + 右上角动作），
//  不再用铺满整行的大标签/分段控件 —— 那些控件把首屏占满了，而它们只是筛选器。
//  筛选收进右上角菜单，内容区自己铺满（自适应列宽）。
//
//  点赞 / 评论 / 全屏刷 都收进卡片右下角那个「⋯」里，不要给它们各配一个带底色的胶囊：
//  一个卡片上塞三个胶囊按钮，比内容本身还显眼。
//

import NeoxCore
import SwiftUI

struct DYDiscoverScreen: View {
    @Environment(\.dyIMPresentation) private var presentation
    @Environment(\.colorScheme) private var scheme
    /// 能播的条目（有声/有流）走播放器：迷你条常驻，点开是大面板，切后台继续放
    @ObservedObject private var player = DYMediaPlayerStore.shared
    var onClose: () -> Void
    var onOpenFeed: () -> Void

    @State private var feed = DYMediaStore.load()
    @State private var kind: DYMediaKind = .video
    @State private var query = ""
    /// 点某个来源就只看它（再点一次取消）——「发现」里找内容最快的方式
    @State private var sourceFilter: String?
    @State private var showSearch = false
    @State private var liked: Set<String> = []
    /// 推荐（混排）是默认视图：图/文/视频/音乐在一张画布上排，而不是先选类型再看
    @State private var recommend = true
    @State private var account = DYIdentityStore.load()
    @State private var showLogin = false
    @State private var web: DYWebTarget?
    /// 实时源（Hacker News 走官方 JSON 接口）：静态 media_feed.json 里放不了会变的新闻，
    /// 所以这一类源在页面出现时现取。取不到就是空，不编占位条目。
    @State private var liveItems: [DYMediaItem] = []
    /// 用户自己加的外部源（JSON 契约，见 DYRemoteSourceStore）：同样现取现显示
    @State private var remoteItems: [DYMediaItem] = []

    /// 只列真有数据的类型：0 条的分类点进去只是一句「暂时没有」，那是死标签
    private var availableKinds: [DYMediaKind] {
        let kinds = DYMediaKind.allCases.filter {
            !feed.items(kind: $0, source: sourceFilter, query: query).isEmpty
        }
        return kinds.isEmpty ? [kind] : kinds
    }

    /// 静态源（media_feed.json）+ 实时源（HN）：界面上一视同仁
    private var allItems: [DYMediaItem] { feed.items + liveItems + remoteItems }

    private var items: [DYMediaItem] {
        if recommend, query.isEmpty {
            return Array(rankedAll.prefix(60))
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Array(allItems.filter { item in
            guard item.kind == kind else { return false }
            if let sourceFilter, item.sourceID != sourceFilter { return false }
            guard !q.isEmpty else { return true }
            let hay = ([item.title, item.summary ?? "", item.sourceName] + item.tags).joined(separator: " ").lowercased()
            return hay.contains(q)
        }.prefix(60))
    }

    /// 全量候选（按来源筛选后）→ 去重 → 统一排序。
    /// 登录态与匿名态的内容在这里就合成了一条流。
    private var rankedAll: [DYMediaItem] {
        let raw = allItems.filter { item in
            (sourceFilter == nil || item.sourceID == sourceFilter) && !item.title.isEmpty
        }
        // 多个源常收录同一部片子：先去重，否则第一屏就有四张一样的封面
        let pool = DYDiscoverDedupe.collapse(
            raw,
            id: { $0.id }, title: { $0.title }, kind: { $0.kind.rawValue },
            url: { $0.mediaURL }, playable: { !($0.mediaURL ?? "").isEmpty },
            cover: { !($0.cover ?? "").isEmpty }, summary: { !($0.summary ?? "").isEmpty }
        ).items
        let counts = countBySource(pool)
        let candidates = pool.map { item in
            DYDiscoverCandidate(
                id: item.id,
                kind: rankKind(item.kind),
                publishedAt: parseDate(item.publishDate),
                hasCover: !(item.cover ?? "").isEmpty,
                hasPlayable: !(item.mediaURL ?? "").isEmpty,
                hasSummary: !(item.summary ?? "").isEmpty,
                sourceItemCount: counts[item.sourceID] ?? 1
            )
        }
        let order = DYDiscoverRank.rank(candidates, limit: 60, now: Date().timeIntervalSince1970)
        let byID = Dictionary(uniqueKeysWithValues: pool.map { ($0.id, $0) })
        return order.compactMap { byID[$0.id] }
    }

    private var canvasLabel: String {
        recommend && query.isEmpty
            ? DYDiscoverRank.explain(rankedAll.prefix(60).map {
                DYDiscoverCandidate(id: $0.id, kind: rankKind($0.kind), publishedAt: nil,
                                    hasCover: true, hasPlayable: false, hasSummary: false,
                                    sourceItemCount: 1)
            })
            : "\(label(for: kind)) · \(items.count)"
    }

    /// 有内容的来源才出现。13 个来源里只有 3 个真出内容时，
    /// 把另外 10 个也列出来 = 十个点进去空空的死行。
    private var liveSources: [DYMediaSource] {
        var sources = feed.sources.filter { count(of: $0.id, among: allItems) > 0 }
        // 实时源可能还没登记进 registry：有内容就补在列表里，不能因为"没登记"就当它不存在
        for source in DYRemoteSourceStore.shared.sources
        where count(of: source.id, among: allItems) > 0 && !sources.contains(where: { $0.id == source.id }) {
            sources.append(DYMediaSource(id: source.id, name: source.name, baseURL: source.url,
                                         adult: false, capabilities: [source.kindHint],
                                         license: nil, doc: source.url, category: "remote-json",
                                         requiresKey: false, priority: 40))
        }
        if !liveItems.isEmpty, !sources.contains(where: { $0.id == DYHackerNews.sourceID }) {
            sources.append(DYMediaSource(id: DYHackerNews.sourceID, name: DYHackerNews.sourceName,
                                         baseURL: DYHackerNews.siteURL, adult: false,
                                         capabilities: [DYMediaKind.text.rawValue],
                                         license: "platform-terms", doc: DYHackerNews.siteURL,
                                         category: "live-json", requiresKey: false, priority: 50))
        }
        return sources
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16, pinnedViews: []) {
                    accountRow
                    mediaSection
                    sourceSection
                }
                .padding(.vertical, 8)
            }
            .background(presentation.color(.listBackground))
            .task { await refreshLiveSources() }
            .navigationTitle("发现")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { onClose() }
                        .accessibilityIdentifier("discover.close")
                }
                ToolbarItemGroup(placement: .primaryAction) {
                    // 搜索放右上角（不是常驻搜索栏）：不搜的时候它不该占一整条高度
                    Button {
                        showSearch.toggle()
                    } label: {
                        Image(systemName: showSearch ? "xmark" : "magnifyingglass")
                    }
                    .accessibilityIdentifier("discover.search")
                    filterMenu
                    Button {
                        onOpenFeed()
                    } label: {
                        Image(systemName: "play.rectangle.fill")
                    }
                    .accessibilityIdentifier("discover.fullscreen")
                }
            }
            .safeAreaInset(edge: .top) {
                if showSearch { searchField }
            }
            .safeAreaInset(edge: .bottom) {
                DYMiniPlayerBar().padding(.bottom, 4)
            }
            .sheet(isPresented: $showLogin) {
                DYIdentityLoginScreen { account = DYIdentityStore.load() }
            }
            .dyIMPresentation(scheme)
        }
        // 播放器面板挂在 NavigationStack 外面：同一个视图上连挂两个 sheet 会互相顶掉
        .fullScreenCover(item: $web) { target in
            DouyinWebScreen(start: target.url)
        }
        .sheet(isPresented: $player.expanded) {
            DYMediaPlayerPanel()
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
        }
        .accessibilityIdentifier("discover.root")
    }

    // MARK: - 顶部：搜索与筛选（只在需要时出现）

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(presentation.color(.subtitle))
            TextField("搜标题 / 来源", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("discover.query")
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(presentation.color(.subtitle))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("discover.query.clear")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(presentation.color(.listRow), in: Capsule())
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    /// 身份行：说清楚现在用的是哪套身份取数（匿名也能用，登录只是多一点）
    private var accountRow: some View {
        Button {
            if account.isSignedIn {
                DYIdentityService.shared.signOut()
                account = DYIdentityStore.load()
            } else {
                showLogin = true
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: account.isSignedIn ? "person.crop.circle.fill" : "person.crop.circle")
                    .font(.system(size: 18))
                    .foregroundStyle(presentation.color(.accent))
                VStack(alignment: .leading, spacing: 1) {
                    Text(account.isSignedIn ? (account.nickname.isEmpty ? "已登录" : account.nickname)
                                            : "匿名浏览")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(presentation.color(.title))
                    Text(account.isSignedIn ? "登录源与匿名源已合并" : "不登录也能看；登录后合并更多来源")
                        .font(.system(size: 12))
                        .foregroundStyle(presentation.color(.subtitle))
                }
                Spacer()
                Text(account.isSignedIn ? "退出" : "登录")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(presentation.color(.accent))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(presentation.color(.listRow), in: RoundedRectangle(cornerRadius: DYDesign.Radius.small, style: .continuous))
            .padding(.horizontal, 16)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("discover.account")
    }

    private var filterMenu: some View {
        Menu {
            Section("视图") {
                Button {
                    recommend = true
                } label: {
                    Label("推荐（混排）", systemImage: recommend ? "checkmark" : "sparkles")
                }
                .accessibilityIdentifier("discover.mode.recommend")
            }
            Section("类型") {
                ForEach(availableKinds) { k in
                    Button {
                        kind = k
                        recommend = false
                    } label: {
                        Label(label(for: k), systemImage: kind == k ? "checkmark" : icon(for: k))
                    }
                    .accessibilityIdentifier("discover.kind.\(k.rawValue)")
                }
            }
            if !liveSources.isEmpty {
                Section("来源") {
                    Button {
                        sourceFilter = nil
                    } label: {
                        Label("全部来源", systemImage: sourceFilter == nil ? "checkmark" : "square.grid.2x2")
                    }
                    .accessibilityIdentifier("discover.source.all")
                    ForEach(liveSources.prefix(12)) { source in
                        Button {
                            sourceFilter = sourceFilter == source.id ? nil : source.id
                        } label: {
                            Label("\(source.name) · \(count(of: source.id, among: feed.items)) 条",
                                  systemImage: sourceFilter == source.id ? "checkmark" : "dot.radiowaves.left.and.right")
                        }
                        .accessibilityIdentifier("discover.filter.source.\(source.id)")
                    }
                }
            }
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
        }
        .accessibilityIdentifier("discover.filter")
    }

    // MARK: - 媒体（自动铺满，不再用分段控件占满一行）

    private var mediaSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("媒体")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(presentation.color(.subtitle))
                Spacer()
                Text(canvasLabel)
                    .font(.system(size: 12))
                    .foregroundStyle(presentation.color(.subtitle))
                    .accessibilityIdentifier("discover.kind.label")
            }
            .padding(.horizontal, 16)

            if items.isEmpty {
                // 空并不等于坏：现在只有抖音这条链路是验证过的，其余源已下架。
                // 所以空状态要给出路（去推荐看抖音 / 看源状态），而不是一句“没有条目”。
                VStack(alignment: .leading, spacing: 8) {
                    Text(query.isEmpty ? "这里暂时只上架了抖音" : "没有匹配「\(query)」的内容")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(presentation.color(.title))
                    Text(query.isEmpty ? DYSourcePolicy.parkedReason : "换个关键词，或清掉筛选。")
                        .font(.system(size: 13))
                        .foregroundStyle(presentation.color(.subtitle))
                    HStack(spacing: 10) {
                        Button {
                            onClose()
                        } label: {
                            Text("去推荐刷抖音")
                                .font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(presentation.color(.accent), in: Capsule())
                                .foregroundStyle(presentation.color(.onAccent))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("discover.empty.recommend")
                        if !query.isEmpty {
                            Button("清掉筛选") { query = ""; sourceFilter = nil; recommend = true }
                                .font(.system(size: 13, weight: .semibold))
                                .accessibilityIdentifier("discover.empty.clear")
                        }
                    }
                    .padding(.top, 2)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 18)
                .accessibilityIdentifier("discover.empty")
            } else {
                // TV 式横排：大画面、一行一张海报，标题压在画面下沿。
                // 之前是 104pt 的自适应网格 —— 那是"缩略图清单"，不是"发现"。
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(items) { item in
                            card(item)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 2)
                }
                .accessibilityIdentifier("discover.media")
            }
        }
    }

    /// 一张 TV 式海报卡：16:9 大画面 + 底部渐变 + 压在图上的标题。
    private func card(_ item: DYMediaItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                Button {
                    // 有可以直接播的地址就播（电台/音频/视频流）；没有才退到"全屏刷"
                    if let media = item.mediaURL, !media.isEmpty {
                        player.play(item)
                        player.expanded = true
                    } else if let raw = item.pageURL, let url = URL(string: raw) {
                        // 只有信息没有流：直接开原站（以前这里什么都不做，看起来就是"点了没反应"）
                        web = DYWebTarget(url: url)
                    } else {
                        onOpenFeed()
                    }
                } label: {
                    ZStack(alignment: .bottomLeading) {
                        RoundedRectangle(cornerRadius: DYDesign.Radius.card, style: .continuous)
                            .fill(presentation.color(.accent).opacity(0.16))
                        // 有封面就显示真图（缩略图下采样，滚动不抖）；没有才退回图标
                        if let cover = item.cover.flatMap(URL.init(string:)) {
                            CachedAsyncImage(url: cover, thumbnailMaxPixel: 320) { image in
                                image.resizable().aspectRatio(contentMode: .fill)
                            } placeholder: {
                                Image(systemName: icon(for: item.kind))
                                    .font(.system(size: 24, weight: .light))
                                    .foregroundStyle(presentation.color(.subtitle))
                            }
                        } else {
                            Image(systemName: icon(for: item.kind))
                                .font(.system(size: 24, weight: .light))
                                .foregroundStyle(presentation.color(.accent))
                        }
                    }
                    .frame(width: 268, height: 151)
                    .overlay(alignment: .bottom) {
                        LinearGradient(colors: [.black.opacity(0), .black.opacity(0.78)],
                                       startPoint: .center, endPoint: .bottom)
                            .allowsHitTesting(false)
                    }
                    .overlay(alignment: .bottomLeading) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title)
                                .font(DYDesign.Font.cardTitle)
                                .foregroundStyle(.white)  // scrim: 压在封面上的黑渐变上，两种模式都可见
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            Text(sourceName(item.sourceID))
                                .font(DYDesign.Font.tiny)
                                .foregroundStyle(.white.opacity(0.75))  // scrim: 同上
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 8)
                        .allowsHitTesting(false)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: DYDesign.Radius.card, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: DYDesign.Radius.card, style: .continuous)
                        .strokeBorder(.white.opacity(0.10), lineWidth: 0.5))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("discover.card.\(item.id)")

                // 三个点：点赞 / 评论 / 看来源 都在这，无底色
                Menu {
                    Button {
                        toggleLike(item)
                    } label: {
                        Label(liked.contains(item.id) ? "取消点赞" : "点赞",
                              systemImage: liked.contains(item.id) ? "heart.fill" : "heart")
                    }
                    Button {
                        onOpenFeed()
                    } label: {
                        Label("评论", systemImage: "bubble.right")
                    }
                    .accessibilityIdentifier("discover.comment.\(item.id)")
                    Button {
                        sourceFilter = item.sourceID
                    } label: {
                        Label("只看「\(sourceName(item.sourceID))」", systemImage: "line.3.horizontal.decrease")
                    }
                    Divider()
                    Button {
                        onOpenFeed()
                    } label: {
                        Label("全屏刷", systemImage: "play.rectangle.fill")
                    }
                    .accessibilityIdentifier("discover.card.fullscreen.\(item.id)")
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        // 压在封面上的黑遮罩不跟随主题，所以这里白字两种模式都可见
                        .foregroundStyle(.white)  // scrim: 固定黑遮罩上的字
                        .padding(5)
                        .background(.black.opacity(0.32), in: Circle())
                }
                .padding(6)
                .accessibilityIdentifier("discover.more.\(item.id)")
            }

        }
        .frame(width: 268, alignment: .leading)
    }

    // MARK: - 来源（只列有内容的；为什么有的没有，写在脚注里）

    private var sourceSection: some View {
        let silent = feed.sources.count - liveSources.count
        return VStack(alignment: .leading, spacing: 0) {
            Text("来源")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(presentation.color(.subtitle))
                .padding(.horizontal, 16)
                .padding(.bottom, 6)

            VStack(spacing: 0) {
                ForEach(Array(liveSources.enumerated()), id: \.element.id) { index, source in
                    sourceRow(source)
                    if index < liveSources.count - 1 {
                        Rectangle()
                            .fill(presentation.color(.separator))
                            .frame(height: 0.5)
                            .padding(.leading, 16)
                    }
                }
            }
            .background(presentation.color(.listRow))
            .clipShape(RoundedRectangle(cornerRadius: DYDesign.Radius.small, style: .continuous))
            .padding(.horizontal, 16)

            if silent > 0 {
                // 不装作它们不存在：13 个来源里有多少个这次没抓到内容，直接说
                Text("另有 \(silent) 个来源这次没有抓到内容（抓取失败或暂时为空），修好后会自动出现。")
                    .font(.system(size: 12))
                    .foregroundStyle(presentation.color(.subtitle))
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .accessibilityIdentifier("discover.sources.silent")
            }
        }
        .accessibilityIdentifier("discover.sources")
    }

    private func sourceRow(_ source: DYMediaSource) -> some View {
        Button {
            sourceFilter = sourceFilter == source.id ? nil : source.id
        } label: {
            HStack(spacing: 10) {
                Text(source.name)
                    .font(.system(size: 16))
                    .foregroundStyle(presentation.color(.title))
                Spacer()
                Text("\(count(of: source.id, among: feed.items)) 条")
                    .font(.system(size: 13))
                    .foregroundStyle(presentation.color(.subtitle))
                if sourceFilter == source.id {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(presentation.color(.accent))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("discover.source.\(source.id)")
    }

    // MARK: - 辅助

    private func rankKind(_ kind: DYMediaKind) -> DYDiscoverCandidate.Kind {
        switch kind {
        case .video: return .video
        case .image: return .image
        case .text: return .text
        case .audio: return .audio
        }
    }

    private func countBySource(_ list: [DYMediaItem]) -> [String: Int] {
        var counts: [String: Int] = [:]
        for item in list { counts[item.sourceID, default: 0] += 1 }
        return counts
    }

    /// 发布日期只在能解析时才算数（解析不了就当没有，不猜）
    private func parseDate(_ text: String?) -> TimeInterval? {
        guard let text, !text.isEmpty else { return nil }
        let formats = ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy-MM-dd", "yyyy/MM/dd"]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in formats {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) { return date.timeIntervalSince1970 }
        }
        return nil
    }

    private func toggleLike(_ item: DYMediaItem) {
        if liked.contains(item.id) { liked.remove(item.id) } else { liked.insert(item.id) }
    }

    /// 实时源：页面出现时取一次。取不到就保持空 —— 空 = 「这个源现在没有数据」，
    /// 编占位条目才是骗人（判据 test_source_liveness 要求源必须真的能取到东西才能上架）。
    private func refreshLiveSources() async {
        if DYSourcePolicy.isLive(DYHackerNews.sourceID) {
            let fetched = await DYHackerNews.fetchTop()
            if !fetched.isEmpty { liveItems = fetched }
        }
        let remote = await DYRemoteSourceStore.shared.items()
        if !remote.isEmpty { remoteItems = remote }
    }

    private func sourceName(_ id: String) -> String {
        if let name = feed.sources.first(where: { $0.id == id })?.name { return name }
        if id == DYHackerNews.sourceID { return DYHackerNews.sourceName }
        return id
    }

    private func count(of sourceID: String, among list: [DYMediaItem]) -> Int {
        list.filter { $0.sourceID == sourceID }.count
    }

    private func label(for kind: DYMediaKind) -> String {
        switch kind {
        case .video: "视频"
        case .image: "图片"
        case .text: "文字"
        case .audio: "音频"
        }
    }

    private func icon(for kind: DYMediaKind) -> String {
        switch kind {
        case .video: "play.circle"
        case .image: "photo"
        case .text: "text.alignleft"
        case .audio: "waveform"
        }
    }
}
