import QuartzCore
import SwiftUI
import Combine
import WebKit
import AVFoundation
import PhotosUI
import NeoxCore


@MainActor
final class DYFeedModel: ObservableObject {
    @Published var items: [DYAweme] = []
    @Published var error: String?
    @Published var loading = false
    @Published var offlinePlayback = false
    @Published var savedOfflineIDs: [String] = []
    @Published var automaticOfflineIDs: [String] = []
    var failedRecommendationIDs: Set<String> = []
    var finishedOfflineID: String?
    var onlineContinuationID: String?
    var onlineRecoveryTask: Task<Void, Never>?
    var recoveringOnlineEpoch: Int?
    var offlineEpoch = 0
    var pathIsOffline = false
    @Published var liked: Set<String> = []
    @Published var collected: Set<String> = []
    @Published var toast: String?
    /// 是否已登录抖音（登录后推荐流才按账号个性化，点赞/收藏才能进账号）
    @Published var isLoggedIn = false
    private var hasMore = true
    private let defaults: UserDefaults
    /// 切换界面模式（经典 ⇄ 默认/简洁/极简）会换一套根视图：当前条和各条进度记在模型上，
    /// 新根视图接着播同一条，不重新拉推荐（见 handoff()）。
    var handoffCurrentID: String?
    var handoffPositions: [String: Double] = [:]

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func allowedRecommendations(_ candidates: [DYAweme]) -> [DYAweme] {
        let filter = DYHashtagFilter(rawValue: defaults.string(forKey: DYHashtagFilter.storageKey) ?? "")
        let kept = candidates.filter {
            !filter.blocks(description: $0.desc, knownNames: $0.hashtagNames ?? [])
            // 自己踩过的（视频 / 同作者两次 / 同话题两次）不再进列表：
            // 抖音那边的「不感兴趣」只在登录态生效，而且只影响下一次服务端下发，
            // 本地缓存和"同作者换了条新视频"照样会回来（见 DYDislikeLedger）。
            && !DYDislikeLedger.blocks($0)
        }
        return withoutDisabledLive(kept)
    }

    /// 看过的不再推荐（开关「不再推荐看过的视频」，App 启动时注入 DYSeenHistory；脚本测试里默认什么都没看过）
    nonisolated(unsafe) static var isSeen: (String) -> Bool = { _ in false }
    /// 新拉到的推荐：去掉看过的（只用于刚从接口拿回来的，不动已经排进列表 / 正在播的）
    func unseen(_ fresh: [DYAweme]) -> [DYAweme] {
        let kept = fresh.filter { !Self.isSeen($0.id) }
        if kept.count < fresh.count { DYLiveModel.log("DDSEEN skip=\(fresh.count - kept.count)/\(fresh.count)") }
        return kept
    }

    /// 统一媒体源（瓜果站源 + 抖音推荐合成一条流）：去重、去掉放不出来的。
    /// 开关 `douyin_union_media_v1`，默认开；关掉就回到「只有抖音推荐」。
    var unionMedia: Bool {
        UserDefaults.standard.object(forKey: "douyin_union_media_v1") as? Bool ?? true
    }

    /// 把「外部源」（用户自己加的 / 内置的电台·小说）并进推荐流。
    /// 推荐不该只有抖音：登录账号的内容 + 各数据源的内容要融成一条流再排（用户口径）。
    func mergeRemoteSources(limitPerSource: Int = 6) async {
        guard unionMedia else { return }
        let all = await DYRemoteSourceStore.shared.items(limitPerSource: limitPerSource)
        // 用户口径：**推荐只推送能加载的 抖音 / B 站 / 小红书**。
        // 两条都卡住：源必须在名单里，条目必须有能播的地址（没地址的点了就是死卡）。
        let items = all.filter { DYRecommendSources.accepts($0) }
        if items.count != all.count {
            DYLiveModel.log("DDREMOTE 推荐只收 \(items.count)/\(all.count) 条（其余源或不可加载的已剔除）")
        }
        guard !items.isEmpty else { return }
        let feed = DYMediaFeed(version: 1, generatedAt: nil, sources: [], items: items)
        let extra = DYUnifiedMedia.awemes(from: feed)
        guard !extra.isEmpty else { return }
        let before = self.items.count
        self.items = DYUnifiedMedia.merge(self.items, extra)
        if self.items.count != before {
            DYLiveModel.log("DDREMOTE 并入推荐 \(self.items.count - before) 条（外部源），共 \(self.items.count)")
        }
    }

    /// 把瓜果那一份并进当前流。幂等：重复调用只会被去重掉。
    func mergeUnifiedMedia() {
        guard unionMedia else { return }
        let extra = DYUnifiedMedia.awemes(from: DYMediaStore.load())
        guard !extra.isEmpty else { return }
        let before = items.count
        items = DYUnifiedMedia.merge(items, extra)
        if items.count != before {
            DYLiveModel.log("DDUNION 并入 \(items.count - before) 条（瓜果 \(extra.count)），共 \(items.count)")
        }
    }

    /// 设置里关了「推荐里插入直播间」/「推荐里显示广告」（默认都开）就把对应条目拿掉，与标签过滤同一入口生效
    func withoutDisabledLive(_ items: [DYAweme]) -> [DYAweme] {
        // 键名写死成字面量：标签过滤脚本测试单独编译这段，拿不到 DYFeedExtras
        let live = defaults.object(forKey: "douyin_feed_live_v1") as? Bool ?? true
        let ads = defaults.object(forKey: "douyin_feed_ads_v1") as? Bool ?? false   // 默认去广告
        return items.filter { (live || $0.live == nil) && (ads || $0.isAd != true) }
    }

    /// Keep the active video when possible; otherwise prefer the next surviving recommendation.
    @discardableResult
    func applyHashtagFilter(currentID: String?) -> String? {
        let previous = items
        let index = currentID.flatMap { id in previous.firstIndex { $0.id == id } } ?? 0
        items = allowedRecommendations(items)
        pool = allowedRecommendations(pool)
        if let currentID, items.contains(where: { $0.id == currentID }) { return currentID }
        let survivingIDs = Set(items.map(\.id))
        let next = previous.dropFirst(index).first { survivingIDs.contains($0.id) }?.id
        if items.isEmpty { fill(6, relaxed: true); return items.first?.id }
        return currentID == nil ? items.first?.id : (next ?? items.last?.id)
    }

    /// 竖着看时按约 70% 竖屏均匀穿插（网页推荐接口本身竖屏只占 1～3 成，原序播放几乎全是横屏）；
    /// 「横着看 + 只放横屏内容」时只取横屏。暂时没排进去的留在候选池，保持推荐原顺序。
    @AppStorage("douyin_wide_landscape_v1") var landscapeWhenWide = false
    @AppStorage("douyin_portrait_mix_v1") var portraitMix = false
    /// 视频比屏幕窄（左右黑边）时自动放大铺满宽度；菜单里可关
    @AppStorage(DYVideoFit.preferenceKey) var autoFit = true
    /// 当前播放区是不是横的（宽 > 高），由页面布局同步
    var screenWide = false
    /// 候选池：拉到了但横屏限定下暂时不放的（保持推荐原顺序），以及启动时本地已缓存没看过的
    var pool: [DYAweme] = []
    static let poolCap = 80

    static func isPortrait(_ a: DYAweme) -> Bool { !a.images.isEmpty || a.isTallFrame }

    /// 竖着看（或关掉横屏限定）时的竖屏目标占比。
    static let portraitTarget = 0.7
    /// 穿插额度（类似 Bresenham）：初值 1 - 目标，保证每次重排后第一条先放竖屏。
    private var mixCredit = 1 - DYFeedModel.portraitTarget

    /// 横屏限定时只要横屏。
    var landscapeOnlyActive: Bool { screenWide && landscapeWhenWide }
    /// 当前竖屏目标：横屏限定 0；开了「固定 70% 竖屏」为 0.7；关掉为 nil（按推荐原顺序）。
    var targetRatio: Double? { landscapeOnlyActive ? 0 : (portraitMix ? Self.portraitTarget : nil) }

    /// 从候选池往列表里排最多 maxN 条：竖横按目标比例均匀穿插（70% → 竖横竖竖横竖竖…），
    /// 同方向内保持推荐原顺序；横屏限定时只取横屏。
    /// relaxed = 比例凑不齐时照原顺序放（别让列表断粮）；横屏限定不放宽。
    @discardableResult
    func fill(_ maxN: Int, relaxed: Bool = false) -> Int {
        pool = allowedRecommendations(pool)
        guard let r = targetRatio else {
            // 关掉固定比例：按推荐原顺序放
            let n = min(maxN, pool.count)
            items.append(contentsOf: pool.prefix(n))
            pool.removeFirst(n)
            return n
        }
        var n = 0
        while n < maxN, !pool.isEmpty {
            let idx: Int?
            if r <= 0 {
                idx = pool.firstIndex { !Self.isPortrait($0) }
            } else if relaxed {
                idx = 0
            } else {
                let wantPortrait = mixCredit + r >= 1 - 1e-9
                idx = pool.firstIndex { Self.isPortrait($0) == wantPortrait }
            }
            guard let i = idx else { break }
            let a = pool.remove(at: i)
            items.append(a)
            if r > 0 { mixCredit = (mixCredit + r - (Self.isPortrait(a) ? 1 : 0)).clamped(-1, 1) }
            n += 1
        }
        return n
    }

    /// 横屏限定开关 / 方向变了：当前条之后的重新排（当前这条不动，不打断播放）
    /// keepAll = 原来排在后面的不能因为竖横比例凑不齐就被拿掉（启动时用：那几条是本地缓存好的，
    /// 推荐还没拉回来之前只有它们能播；横屏限定时仍然只留横屏）。
    func remix(after index: Int?, keepAll: Bool = false) {
        let keep = (index ?? -1) + 1
        guard keep <= items.count else { return }
        let upcoming = Array(items[keep...])
        items.removeSubrange(keep...)
        pool = upcoming + pool
        mixCredit = 1 - Self.portraitTarget
        let placed = fill(max(upcoming.count, 6))
        if keepAll, placed < upcoming.count { fill(upcoming.count - placed, relaxed: true) }
        trimPool()
    }

    /// 启动时把本地已缓存、没看过、又不在列表里的放到候选池最前（秒开）
    func seedPool(_ cached: [DYAweme]) {
        let have = Set(items.map(\.id)).union(pool.map(\.id))
        pool = allowedRecommendations(cached).filter { !have.contains($0.id) } + pool
    }

    private func trimPool() {
        // 超上限：先丢当前用得少的那一类里最早的（横屏限定丢竖屏；竖着看丢横屏，接口横屏本来就多）
        while pool.count > Self.poolCap {
            let dropPortrait = landscapeOnlyActive
            if let i = pool.firstIndex(where: { Self.isPortrait($0) == dropPortrait }) { pool.remove(at: i) }
            else { pool.removeFirst() }
        }
    }

    func loadMore(_ bridge: DouyinBridge) async {
        guard !offlinePlayback else { return }
        #if DEBUG
        if ProcessInfo.processInfo.environment["DOUDUO_HASHTAG_FIXTURE"] == "1" {
            if ProcessInfo.processInfo.environment["DOUDUO_TEST_RECONNECT_AFTER"] != nil {
                let seen = Set(items.map(\.id))
                items += allowedRecommendations(Self.hashtagFixtures).filter { !seen.contains($0.id) }
            }
            error = items.isEmpty ? "暂时没有符合屏蔽关键词条件的推荐" : nil
            return
        }
        #endif
        guard !loading, hasMore || items.isEmpty || !pool.isEmpty else { return }
        loading = true
        defer { loading = false }
        let epoch = offlineEpoch
        let want = 6
        var added = fill(want)
        do {
            var pages = 0
            while added < want && pages < 8 && (hasMore || items.isEmpty) {
                let r = try await bridge.fetchFeed()
                guard !Task.isCancelled, !offlinePlayback, epoch == offlineEpoch else { return }
                pages += 1
                let seen = Set(items.map(\.id)).union(pool.map(\.id))
                let fresh = unseen(allowedRecommendations(r.items)).filter { a in !seen.contains(a.id) && (a.play != nil || !a.images.isEmpty || a.live != nil) }
                // 账号里已点赞/已收藏的，进页面就是选中态
                for a in fresh {
                    if a.userDigged == 1 { liked.insert(a.id) }
                    if a.isCollect == 1 { collected.insert(a.id) }
                }
                pool.append(contentsOf: fresh)
                hasMore = r.hasMore || !r.items.isEmpty
                added += fill(want - added)
            }
            // 竖横凑不齐（如接口连着几页没竖屏）时按原顺序补，横屏限定不放宽
            if added == 0, !landscapeOnlyActive { added += fill(want, relaxed: true) }
            trimPool()
            DYLiveModel.log("DDMIX added=\(added) pool=\(pool.count) ratio=\(targetRatio.map { String(format: "%.2f", $0) } ?? "off") landscapeOnly=\(landscapeOnlyActive) wide=\(screenWide) recent=\(items.suffix(20).filter(Self.isPortrait).count)/\(min(20, items.count))")
            error = (items.isEmpty && added == 0) ? (DYHashtagFilter(rawValue: defaults.string(forKey: DYHashtagFilter.storageKey) ?? "").tags.isEmpty
                ? "暂时没刷到推荐，登录后或稍后再试" : "暂时没有符合屏蔽关键词条件的推荐，可调整屏蔽关键词或稍后重试") : nil
        } catch {
            if !offlinePlayback, epoch == offlineEpoch, items.isEmpty { self.error = error.localizedDescription }
        }
    }

    func reset() { items = []; hasMore = true; error = nil; pool = []; mixCredit = 1 - Self.portraitTarget }
}

struct DYFeedHostFrameKey: PreferenceKey {
    static var defaultValue: CGRect { .zero }
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next.width > value.width { value = next }
    }
}

extension EnvironmentValues {
    @Entry var duoSystemBars = false
    @Entry var dyClassicBottomBar: CGFloat = 0
    @Entry var dyOfflineVideoPlayback: DYOfflinePlaybackContext? = nil
    /// 全屏播放器打开时的遮罩层级（见 DDPlayback.coverLevels）；首页为 0
    @Entry var ddCoverLevel = 0
    @Entry var duoInlineVideoNavigation = false
    @Entry var duoContentInsets = EdgeInsets()
    @Entry var duoVisibleVideo: Binding<DYAweme?> = .constant(nil)
    @Entry var duoCleanScreen = false
}

/// 签名页 + 推荐流：挂在 DouyinFeedScreen 上，经典与默认/简洁/极简两套根视图共用。
/// 以前两套根视图各建一份，切换界面模式等于重新启动一次推荐流（换一批视频、进度丢失）。
/// 不带 @Published：外层不需要跟着推荐流的变化重算。
@MainActor
final class DYFeedShared: ObservableObject {
    let bridge = DouyinBridge()
    let feed = DYFeedModel()
}

#if DEBUG
extension DYFeedModel {
    static var hashtagFixtures: [DYAweme] {
        if let stream = ProcessInfo.processInfo.environment["DOUDUO_STREAM_FIXTURE_URL"] {
            let duration = ProcessInfo.processInfo.environment["DOUDUO_STREAM_FIXTURE_DURATION"].flatMap(Double.init) ?? 600
            var item = DYAweme(id: "7000000000000000001", desc: "边下边播测试", width: 540, height: 960, duration: duration,
                               play: stream, cover: nil, images: [], author: .init(name: "本地测试", avatar: nil, secUid: nil),
                               stats: .init(digg: 0, comment: 0, collect: 0, share: 0), music: "", userDigged: nil, isCollect: nil)
            item.gears = [.init(res: 1080, url: stream), .init(res: 720, url: stream + "?g=720"), .init(res: 540, url: stream + "?g=540")]
            if let u = URL(string: stream) { DYStreamStore.shared.register(item, remote: u) }
            return [item]
        }
        return hashtagFixtureItems
    }
    private static var hashtagFixtureItems: [DYAweme] {
        let grid = ProcessInfo.processInfo.environment["DOUDUO_GRID_FIXTURE"] == "1"
        let offlineFixture = ProcessInfo.processInfo.environment["DOUDUO_OFFLINE_FIXTURE_URL"]
        let playable = ProcessInfo.processInfo.environment["DOUDUO_PLAYBACK_FIXTURE"] == "1" || offlineFixture != nil
        let regionFixture = ProcessInfo.processInfo.environment["DOUDUO_REGION_FIXTURE"] == "1"
        let video = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("search-playback-fixture.mp4")
        return [("hashtag-cat", "日常 #猫咪 #旅行\n" + String(repeating: "这段简介用于检查展开后的标签点击与换行。", count: 8) + " #摄影"),
         ("hashtag-travel", "周末记录 #旅行"),
         ("hashtag-plain", "这是一段没有标签的普通简介，提到猫咪也不会被屏蔽。")].map { id, text in
            let portrait = offlineFixture != nil && id == "hashtag-travel"
            var item = DYAweme(id: regionFixture && id == "hashtag-travel" ? "7707976793810111778" : id,
                    desc: text, width: playable ? (portrait ? 360 : 640) : 1080,
                    height: playable ? (portrait ? 640 : 360) : 1920, duration: playable ? 60 : 0,
                    play: offlineFixture ?? (playable ? video.absoluteString : nil),
                    cover: nil, images: grid ? ["data:image/svg+xml,%3Csvg xmlns=%27http://www.w3.org/2000/svg%27 width=%271%27 height=%271%27/%3E"] : [], author: .init(name: "标签功能测试", avatar: nil, secUid: nil),
                    stats: .init(digg: 0, comment: 0, collect: 0, share: 0), music: "",
                    userDigged: nil, isCollect: nil, publishedAt: 1,
                    hashtagNames: id == "hashtag-cat" ? ["猫咪", "旅行", "摄影", "美食", "科技", "自然", "城市漫步", "运动"] : nil)
            if regionFixture {
                item.publicationCityCode = id == "hashtag-cat" ? "440300" : id == "hashtag-plain" ? "2197820" : nil
                item.publicationCountry = id == "hashtag-cat" ? "CN" : id == "hashtag-plain" ? "FJ" : nil
                item.aiDeclaration = "作者声明：内容由 AI 生成"
            }
            return item
        }
    }
}
#endif

// MARK: - 推荐流共用操作（默认/简洁/极简 与 经典 两套根视图共用，别再各写一份）

@MainActor
extension DYFeedModel {
    /// Prepare separately so an empty, failed or cancelled request cannot erase playback.
    /// Callers hold their refresh guard while waiting for existing prefetch work.
    func prepareRefresh(_ bridge: DouyinBridge, excludingCurrentItems: Bool = true) async throws -> DYFeedModel {
        while excludingCurrentItems, loading { try await Task.sleep(for: .milliseconds(100)) }
        try Task.checkCancellation()
        let previous = Set(items.map(\.id))
        let replacement = DYFeedModel(defaults: defaults)
        replacement.screenWide = screenWide
        await replacement.loadMore(bridge)
        try Task.checkCancellation()
        if excludingCurrentItems {
            replacement.items.removeAll { previous.contains($0.id) }
            replacement.pool.removeAll { previous.contains($0.id) }
        }
        return replacement
    }

    func replaceRecommendations(with replacement: DYFeedModel) {
        guard !replacement.items.isEmpty else { return }
        reset()
        items = replacement.items
        pool = replacement.pool
        liked.formUnion(replacement.liked)
        collected.formUnion(replacement.collected)
    }

    func recoverOnline(with replacement: DYFeedModel, keeping local: DYAweme?, excluding consumed: Set<String>) -> DYAweme? {
        var seen = consumed
        let fresh = replacement.items.filter { !failedRecommendationIDs.contains($0.id) && seen.insert($0.id).inserted }
        guard let first = local ?? fresh.first, !fresh.isEmpty else { return nil }
        // Keep the mounted page and its AVPlayer when the current offline video is still playing.
        items = (local.map { [$0] } ?? []) + fresh
        pool = replacement.pool.filter { !failedRecommendationIDs.contains($0.id) && seen.insert($0.id).inserted }
        liked.formUnion(replacement.liked)
        collected.formUnion(replacement.collected)
        hasMore = replacement.hasMore
        error = nil
        offlinePlayback = false
        return first
    }

    func toggleLike(_ id: String, force: Bool?, bridge: DouyinBridge) {
        let has = self.liked.contains(id)
        let want = force ?? !has
        guard want != has else { return }
        let item = self.items.first(where: { $0.id == id })
        let previousDigged = item?.userDigged
        if want { self.liked.insert(id) } else { self.liked.remove(id) }
        if let index = self.items.firstIndex(where: { $0.id == id }) {
            self.items[index].userDigged = want ? 1 : 0
        }
        let itemType = item?.diggItemType ?? 0
        func rollback(_ message: String) {
            if want { self.liked.remove(id) } else { self.liked.insert(id) }
            if let index = self.items.firstIndex(where: { $0.id == id }) {
                self.items[index].userDigged = previousDigged
            }
            self.showToast(message)
        }
        Task {
            do {
                switch try await bridge.digg(id, like: want, itemType: itemType) {
                case .ok:
                    let latest = self.items.first(where: { $0.id == id }) ?? item
                    DYLikeSyncCenter.shared.record(id: id, item: latest, liked: want)
                case .notLoggedIn:
                    rollback("抖音未登录：菜单 → 网页版 / 登录")
                case .failed(let why):
                    rollback("点赞失败：\(why)")
                }
            } catch {
                #if DEBUG
                ddWrite("DDACT digg ERROR \(error)")
                #endif
                rollback("点赞失败：\(error.localizedDescription)")
            }
        }
    }

    func applyExternalLikeChange(_ change: DYLikeChange?) {
        guard let change else { return }
        if change.liked { liked.insert(change.id) } else { liked.remove(change.id) }
        if let index = items.firstIndex(where: { $0.id == change.id }) {
            items[index].userDigged = change.liked ? 1 : 0
        }
    }

    func syncLikedOverrides() {
        let overrides = DYLikeSyncCenter.shared.overrides
        guard !overrides.isEmpty else { return }
        for (id, want) in overrides {
            if want { liked.insert(id) } else { liked.remove(id) }
        }
        for index in items.indices {
            if let want = overrides[items[index].id] {
                items[index].userDigged = want ? 1 : 0
            }
        }
    }
    func toggleCollect(_ id: String, bridge: DouyinBridge) {
        let has = self.collected.contains(id)
        let want = !has
        if want { self.collected.insert(id) } else { self.collected.remove(id) }
        Task {
            do {
                switch try await bridge.favorite(id, add: want) {
                case .ok:
                    await MainActor.run {
                        if want { DYCollectPrompt.shared.show(id, owner: .feed) } else { self.showToast("已取消收藏") }
                    }
                case .notLoggedIn:
                    await MainActor.run {
                        if want { self.collected.remove(id) } else { self.collected.insert(id) }
                        self.showToast("抖音未登录：菜单 → 网页版 / 登录")
                    }
                case .failed(let why):
                    await MainActor.run {
                        if want { self.collected.remove(id) } else { self.collected.insert(id) }
                        self.showToast("收藏失败：\(why)")
                    }
                }
            } catch {
                #if DEBUG
                ddWrite("DDACT fav ERROR \(error)")
                #endif
                await MainActor.run {
                    if want { self.collected.remove(id) } else { self.collected.insert(id) }
                    self.showToast("收藏失败：\(error.localizedDescription)")
                }
            }
        }
    }
    /// 两套根视图的 saveSession 都会调：记下当前条与各条进度，供切换界面模式后的另一套根视图接手。
    func noteCurrent(_ id: String, positions: [String: Double]) {
        handoffCurrentID = id
        handoffPositions = positions
    }

    /// 新根视图初始化时取：当前条还在列表里才算数；正在播的那条用播放器的实时进度（比 5 秒一次的存档新）。
    func handoff() -> (currentID: String, positions: [String: Double])? {
        guard let id = handoffCurrentID, items.contains(where: { $0.id == id }) else { return nil }
        var positions = handoffPositions
        if DDNowPlaying.id == id, DDNowPlaying.time.isFinite { positions[id] = max(0, DDNowPlaying.time) }
        return (id, positions)
    }

    /// 启动秒开：先恢复上次会话；没有会话就从本地已缓存未看的视频按竖横比例挑 6 条。
    /// 返回要定位的当前条和各条进度；都没有返回 nil。
    func restoreForLaunch() -> (currentID: String?, positions: [String: Double])? {
        // 启动先清掉上次看过的缓存，避免重启后又被当成「待看」塞回推荐里
        Task { await DYVideoCache.shared.purgeWatched() }
        DispatchQueue.global(qos: .utility).async { DYStreamStore.shared.trim() }
        var result: (currentID: String?, positions: [String: Double])?
        // 启动不再恢复上次会话的条目：抖音播放地址带签名，过一段时间就 403，
        // 拿旧条目起播会一直等到超时（实测有条等了 56.93 秒）。
        // 启动先用「已缓存、还没看过」的本地视频秒开，随后由 loadMore 拉新推荐。
        if items.isEmpty {
            let cached = DYVideoCache.pendingSnapshot()
            if !cached.isEmpty {
                seedPool(cached)
                // 先按竖横比例排；比例凑不齐也照原顺序补满——推荐还没拉回来之前，只有这些本地缓存的能播。
                // 以前凑不齐就停（真机日志：本地有 4 条却只排进 1 条），上滑没有下一条可去，像卡住。
                let strict = fill(6)
                if strict < 6 { fill(6 - strict, relaxed: true) }
                markAccountState(cached)
                result = (items.first?.id, [:])
                DYLiveModel.log("DDCACHE 启动从缓存起播 n=\(items.count)/\(cached.count)")
            }
        }
        seedPool(DYVideoCache.pendingSnapshot())
        return result
    }

    private func markAccountState(_ list: [DYAweme]) {
        for a in list {
            if a.userDigged == 1 { liked.insert(a.id) }
            if a.isCollect == 1 { collected.insert(a.id) }
        }
    }

    func showToast(_ s: String) {
        self.toast = s
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { [weak self] in
            guard let self else { return }
            if self.toast == s { self.toast = nil }
        }
    }

    static let refreshingToast = "正在刷新视频…"
    /// 刷新推荐期间常亮的提示：不自动消失，由刷新结果（已刷新 / 没有新推荐 / 失败）替换，或刷新结束时收起。
    func showRefreshingToast() {
        if toast != Self.refreshingToast { toast = Self.refreshingToast }
    }
    /// 刷新结束还停在「正在刷新」（被取消、请求出错）时收起；已换成结果提示的不动。
    func endRefreshingToast() {
        if toast == Self.refreshingToast { toast = nil }
    }
}
