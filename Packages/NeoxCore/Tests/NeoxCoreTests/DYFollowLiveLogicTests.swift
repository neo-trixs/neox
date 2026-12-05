import Foundation
import Testing
@testable import NeoxCore

/// DYFollowLiveLogic（408 行可执行行，之前覆盖率 **0%** —— 包里最大的一块空白）。
///
/// 这些是「关注页直播」里最容易出错、又最难在模拟器里复现的判断：
///   1) `classify`：空列表到底是「没人播」还是「解析坏了」；
///   2) `DYLiveVisit`：从关注列表点进单间直播间再退出，能不能回到原来那批房间；
///   3) `DYFollowSessionCache`：代际/epoch 对不上时的迟到回包必须丢掉（否则串号）；
///   4) `DYLiveEnterStreams.parse`：FLV 只留网页 SDK 标成 H.264 且有码率的那条。

// MARK: - classify：空列表的三种含义

@Test func classifyUsesStatsToTellNobodyLiveFromBrokenShape() {
    let nobody = DYFollowLiveStats(http: 200, code: 0, hasList: true, list: 0, kept: 0, dropped: 0, parsed: true)
    #expect(DYFollowLiveClassify.kind(status: 200, itemCount: 0, stats: nobody) == .nobodyLive)

    let unparsed = DYFollowLiveStats(http: 200, code: 0, hasList: false, list: 0, kept: 0, dropped: 0, parsed: true)
    #expect(DYFollowLiveClassify.kind(status: 200, itemCount: 0, stats: unparsed) == .unexpectedShape)

    let filtered = DYFollowLiveStats(http: 200, code: 0, hasList: true, list: 5, kept: 0, dropped: 5, parsed: true)
    #expect(DYFollowLiveClassify.kind(status: 200, itemCount: 0, stats: filtered) == .filtered)

    #expect(DYFollowLiveClassify.kind(status: 200, itemCount: 3, stats: filtered) == .rooms)
}

@Test func classifyTreatsCodeEightAsLoggedOut() {
    let loggedOut = DYFollowLiveStats(http: 200, code: 8, hasList: false, list: 0, kept: 0, dropped: 0, parsed: true)
    #expect(DYFollowLiveClassify.kind(status: 200, itemCount: 0, stats: loggedOut) == .notLoggedIn)
}

@Test func classifyFallsBackToRequestFailed() {
    let badHTTP = DYFollowLiveStats(http: 500, code: 0, hasList: false, list: 0, kept: 0, dropped: 0, parsed: true)
    #expect(DYFollowLiveClassify.kind(status: 200, itemCount: 0, stats: badHTTP) == .requestFailed)

    let notParsed = DYFollowLiveStats(http: 200, code: 0, hasList: false, list: 0, kept: 0, dropped: 0, parsed: false)
    #expect(DYFollowLiveClassify.kind(status: 200, itemCount: 0, stats: notParsed) == .requestFailed)

    let wrongCode = DYFollowLiveStats(http: 200, code: 99, hasList: false, list: 0, kept: 0, dropped: 0, parsed: true)
    #expect(DYFollowLiveClassify.kind(status: 200, itemCount: 0, stats: wrongCode) == .requestFailed)

    #expect(DYFollowLiveClassify.kind(status: 500, itemCount: 5, stats: nil) == .requestFailed)
}

@Test func classifyWithoutStatsOnlyTrustsNonEmptyItems() {
    #expect(DYFollowLiveClassify.kind(status: 200, itemCount: 2, stats: nil) == .rooms)
    #expect(DYFollowLiveClassify.kind(status: 200, itemCount: 0, stats: nil) == .unexpectedShape)
}

// MARK: - DYLiveVisit：点进单间再退出

@Test func visitRestoresTheFeedAfterLeavingSingleRoom() {
    var visit = DYLiveVisit()
    visit.replaceFeed(ids: ["a", "b", "c"], currentID: "b", zoneID: "z1")
    #expect(visit.acceptsRecommendation)

    visit.open("single")
    #expect(visit.acceptsRecommendation == false, "点进单间后不再接受推荐流覆盖")
    visit.replaceFeed(ids: ["x"], currentID: "x", zoneID: "z9")
    #expect(visit.acceptsRecommendation == false, "关注态下 replaceFeed 必须被忽略")

    let left = visit.leave()
    #expect(left, "有可退出状态")
    #expect(visit.acceptsRecommendation, "退出后恢复推荐")
    let leftAgain = visit.leave()
    #expect(leftAgain == false, "再退一次不该再发生什么事")
}

@Test func visitClearResetsEverything() {
    var visit = DYLiveVisit()
    visit.replaceFeed(ids: ["a"], currentID: "a", zoneID: nil)
    visit.open("a")
    visit.clear()
    #expect(visit.acceptsRecommendation)
    let leftAfterClear = visit.leave()
    #expect(leftAfterClear == false)
}

// MARK: - DYFollowMetadata.fillingEmpty

@Test func fillingEmptyPrefersSelfButFallsBackPerField() {
    let primary = DYFollowMetadata(id: "1", webRid: "", title: "", owner: "主播",
                                   avatar: nil, cover: "c1", viewers: "", portrait: true)
    let fallback = DYFollowMetadata(id: "9", webRid: "rid9", title: "标题", owner: "别人",
                                    avatar: "av", cover: "c9", viewers: "1.2万", portrait: false,
                                    ownerSec: "sec", ownerUID: "uid", ownerFollow: 1)
    let merged = primary.fillingEmpty(from: fallback)
    #expect(merged.id == "1", "自己的非空字段胜出")
    #expect(merged.webRid == "rid9", "空的才用回落值")
    #expect(merged.title == "标题")
    #expect(merged.owner == "主播")
    #expect(merged.avatar == "av")
    #expect(merged.cover == "c1")
    #expect(merged.viewers == "1.2万")
    #expect(merged.portrait == true, "长宽比不从回落值借")
    #expect(merged.ownerSec == "sec")
    #expect(merged.ownerFollow == 1, "任一来源说已关注就算已关注")
}

// MARK: - DYFollowMetadataCache

@Test func metadataCacheHonoursTTLAndIgnoresEmptyStore() {
    var cache = DYFollowMetadataCache(ttl: 10)
    let now = Date()
    cache.store([], now: now)
    #expect(cache.items(now: now) == nil, "空列表不进缓存（否则界面会以为有数据）")

    let item = DYFollowMetadata(id: "a", webRid: "r", title: "t", owner: "o",
                                avatar: nil, cover: nil, viewers: "1", portrait: false)
    cache.store([item], now: now)
    #expect(cache.items(now: now.addingTimeInterval(9))?.count == 1)
    #expect(cache.items(now: now.addingTimeInterval(11)) == nil, "过期即失效")

    cache.store([item], now: now)
    cache.invalidate()
    #expect(cache.items(now: now) == nil)
}

// MARK: - DYFollowSessionCache：代际 / epoch

@Test func sessionCacheRejectsStaleGenerationAndEpoch() {
    var session = DYFollowSessionCache(ttl: 60)
    let now = Date()
    let item = DYFollowMetadata(id: "a", webRid: "r", title: "t", owner: "o",
                                avatar: nil, cover: nil, viewers: "1", portrait: false)

    let firstBegin = session.beginList(generation: session.generation)
    #expect(firstBegin == false, "第一次进列表：开始")
    let epoch = session.listEpoch
    session.store(items: [item], generation: session.generation, epoch: epoch, now: now)
    #expect(session.cachedItems(now: now)?.count == 1)

    let again = session.beginList(generation: session.generation)
    #expect(again, "同代际同列表：已在飞")
    session.invalidate()
    #expect(session.cachedItems(now: now) == nil, "换代际后旧缓存作废")
    #expect(session.accepts(generation: session.generation - 1, epoch: epoch) == false, "迟到的旧代际回包必须丢弃")
}

@Test func sessionCacheNotLoggedInPoisonsOnlyItsOwnEpoch() {
    var session = DYFollowSessionCache(ttl: 60)
    let now = Date()
    let item = DYFollowMetadata(id: "a", webRid: "r", title: "t", owner: "o",
                                avatar: nil, cover: nil, viewers: "1", portrait: false)
    _ = session.beginList(generation: session.generation)
    session.store(items: [item], generation: session.generation, epoch: session.listEpoch, now: now)
    session.noteNotLoggedIn(generation: session.generation, epoch: session.listEpoch)
    #expect(session.cachedItems(now: now) == nil, "未登录下的毒：不再返回旧列表")
    #expect(session.accepts(generation: session.generation, epoch: session.listEpoch) == false,
            "毒期内迟到的回包也不许合并（否则会拿未登录的结果覆盖已登录列表）")

    // 解药是 invalidate（换代际），不是「再问一次列表」—— 后者只会 early-return true，不会解毒
    session.invalidate()
    #expect(session.accepts(generation: session.generation, epoch: session.listEpoch), "换代际后恢复")
}

@Test func sessionCacheRoomMergeOnlyWithinSameGeneration() {
    var session = DYFollowSessionCache(ttl: 60)
    let roomFirst = session.beginRoom(webRid: "r1")
    #expect(roomFirst == false, "第一次进房：要发请求")
    let roomSame = session.beginRoom(webRid: "r1")
    #expect(roomSame == true, "同代际同一间：合并")
    let roomOther = session.beginRoom(webRid: "r2")
    #expect(roomOther == false, "换房间：重新请求")
    session.finishRoom(webRid: "r2", generation: session.generation)
    let roomAfterFinish = session.beginRoom(webRid: "r2")
    #expect(roomAfterFinish == false, "结束后同间也要重来")
}

// MARK: - 身份去重 / 头像 / 选择

@Test func identityUniqueDropsEmptyIDsAndDuplicateRids() {
    struct Row { let id: String; let rid: String }
    let rows = [
        Row(id: "1", rid: "r1"),
        Row(id: "1", rid: "r2"),   // 同 id：丢
        Row(id: "", rid: "r3"),    // 空 id：丢
        Row(id: "2", rid: "r1"),   // 同 rid：丢
        Row(id: "3", rid: ""),     // 空 rid 不参与合并
        Row(id: "4", rid: ""),
    ]
    let kept = DYFollowLiveIdentity.unique(rows, id: \.id, webRid: \.rid)
    #expect(kept.map(\.id) == ["1", "3", "4"])
}

@Test func avatarStripOnlyShowsForFreshRoomList() {
    #expect(DYFollowAvatarPolicy.liveNow(stale: true, kind: .rooms, items: [1, 2]).isEmpty)
    #expect(DYFollowAvatarPolicy.liveNow(stale: false, kind: .filtered, items: [1, 2]).isEmpty)
    #expect(DYFollowAvatarPolicy.liveNow(stale: false, kind: .rooms, items: [1, 2]).count == 2)
}

@Test func selectionTokenInvalidatesPreviousRequest() {
    var selection = DYFollowSelection()
    let first = selection.begin(roomID: "a", webRid: "r", hasStream: false)
    #expect(selection.isCurrent(roomID: "a", token: first))

    let second = selection.begin(roomID: "b", webRid: "r", hasStream: true)
    #expect(selection.isCurrent(roomID: "a", token: first) == false, "换房间后旧 token 作废")
    #expect(selection.isCurrent(roomID: "b", token: second))

    selection.startResolving(roomID: "b")
    let done = selection.complete(roomID: "b", token: second)
    #expect(done)
    let doneAgain = selection.complete(roomID: "b", token: second)
    #expect(doneAgain == false, "已经完成过一次")

    selection.startResolving(roomID: "other")
    let doneWrongRoom = selection.complete(roomID: "other", token: second)
    #expect(doneWrongRoom == false, "不是当前房间不许完成")

    selection.cancel()
    #expect(selection.isCurrent(roomID: "b", token: second) == false)
}

@Test func selectionFailureMapsEveryKind() {
    #expect(DYFollowSelectionFailure.from(kind: .rooms, hasPlayableRoom: true) == nil)
    #expect(DYFollowSelectionFailure.from(kind: .rooms, hasPlayableRoom: false) == .unavailable)
    #expect(DYFollowSelectionFailure.from(kind: .filtered, hasPlayableRoom: false) == .unavailable)
    #expect(DYFollowSelectionFailure.from(kind: .nobodyLive, hasPlayableRoom: false) == .unavailable)
    #expect(DYFollowSelectionFailure.from(kind: .requestFailed, hasPlayableRoom: false) == .requestFailed)
    #expect(DYFollowSelectionFailure.from(kind: .decodeFailed, hasPlayableRoom: false) == .decodeFailed)
    #expect(DYFollowSelectionFailure.from(kind: .unexpectedShape, hasPlayableRoom: false) == .decodeFailed)
    #expect(DYFollowSelectionFailure.from(kind: .notLoggedIn, hasPlayableRoom: false) == nil, "未登录由登录流程接手，不是错误")
    #expect(DYFollowSelectionFailure.unavailable.message.contains("没有可播放"))
}

// MARK: - 预览页几何

@Test func previewButtonSitsBelowNavOrSafeArea() {
    // 导航已经量到：按钮在导航下沿再留 navGap
    #expect(DYLivePreviewChrome.buttonOriginY(feedMinY: 100, navMaxY: 140, safeTop: 20)
            == 40 + DYLivePreviewChrome.navGap)
    // 导航还没量到（bottom <= 0）：只避开安全区
    #expect(DYLivePreviewChrome.buttonOriginY(feedMinY: 100, navMaxY: 80, safeTop: 47) == 47)
    // 安全区更高时以安全区为准
    #expect(DYLivePreviewChrome.buttonOriginY(feedMinY: 0, navMaxY: 10, safeTop: 60) == 60)
}

@Test func horizontalInsetNeverBelowContentMargin() {
    #expect(DYLivePreviewChrome.horizontalInset(0) == DYLivePreviewChrome.contentMargin)
    #expect(DYLivePreviewChrome.horizontalInset(120) == 120)
}

// MARK: - H.264 升级策略

@Test func h264WantedOnlyWhenHLSWithoutFLV() {
    #expect(DYLiveH264Upgrade<Int>.wanted(hasFLV: false, hasHLS: true, webRid: "r"))
    #expect(DYLiveH264Upgrade<Int>.wanted(hasFLV: true, hasHLS: true, webRid: "r") == false)
    #expect(DYLiveH264Upgrade<Int>.wanted(hasFLV: false, hasHLS: false, webRid: "r") == false)
    #expect(DYLiveH264Upgrade<Int>.wanted(hasFLV: false, hasHLS: true, webRid: "") == false)
}

@Test func h264NextWalksRequestWaitGiveUpThenPlay() {
    var upgrade = DYLiveH264Upgrade<Int>()
    let now = Date()
    #expect(upgrade.next("a", wanted: false, now: now) == .play, "不需要换就直接播")
    #expect(upgrade.next("a", wanted: true, now: now) == .request)

    upgrade.begin("a")
    #expect(upgrade.next("a", wanted: true, now: now) == .wait, "请求在飞：等，不重复发")
    let gaveUp = upgrade.giveUp("a")
    #expect(gaveUp)
    #expect(upgrade.next("a", wanted: true, now: now) == .play, "等太久：先播原线路")
    let gaveUpAgain = upgrade.giveUp("a")
    #expect(gaveUpAgain == false, "重复放弃不算新放弃")

    upgrade.finish("a", room: 42, now: now)
    #expect(upgrade.upgraded("a", now: now) == 42)
    #expect(upgrade.upgraded("a", now: now.addingTimeInterval(DYLiveH264Upgrade<Int>.successTTL + 1)) == nil,
            "成功后只在 TTL 内有效")
}

@Test func h264FailureBacksOffForFailureTTL() {
    var upgrade = DYLiveH264Upgrade<Int>()
    let now = Date()
    upgrade.begin("b")
    upgrade.finish("b", room: nil, now: now)
    #expect(upgrade.upgraded("b", now: now) == nil)
    #expect(upgrade.next("b", wanted: true, now: now) == .play, "失败后短时间内不再试")
    #expect(upgrade.next("b", wanted: true, now: now.addingTimeInterval(DYLiveH264Upgrade<Int>.failureTTL + 1)) == .request,
            "过了失败 TTL 才重试")
    let gaveUpNotPending = upgrade.giveUp("b")
    #expect(gaveUpNotPending == false, "没在等的时候放弃返回 false")
}

// MARK: - 预加载策略

@Test func preloadDowngradesOnPowerCellularOrHeat() {
    #expect(DYLivePreloadPolicy.mode(lowPower: false, cellular: false, thermal: 0) == .full)
    #expect(DYLivePreloadPolicy.mode(lowPower: true, cellular: false, thermal: 0) == .preview)
    #expect(DYLivePreloadPolicy.mode(lowPower: false, cellular: true, thermal: 0) == .preview)
    #expect(DYLivePreloadPolicy.mode(lowPower: false, cellular: false, thermal: 2) == .preview)
}

// MARK: - 进房回包解析

private func enterJSON(status: Int = 2, includeH264: Bool = true, encrypted: Bool = false) -> Data {
    let h264Flv = "https://pull.example.com/h264.flv"
    let hevcFlv = "https://pull.example.com/hevc.flv"
    let noBitrateFlv = "https://pull.example.com/nobitrate.flv"
    let json: [String: Any] = [
        "status_code": 0,
        "data": [
            "data": [[
                "id_str": "room-1",
                "status": status,
                "user_count_str": "12",
                "stats": ["user_count_str": "1.2万", "total_user_str": "3.4万"],
                "like_count": 99,
                "stream_url": [
                    "default_resolution": "origin",
                    "flv_pull_url": ["FULL_HD1": h264Flv, "HD1": hevcFlv],
                    "hls_pull_url_map": ["FULL_HD1": "https://pull.example.com/h264.m3u8"],
                    "live_core_sdk_data": ["pull_data": ["stream_data": [
                        "data": [
                            "origin": [
                                "main": ["flv": h264Flv, "sdk_params": ["VCodec": includeH264 ? "h264" : "hevc", "vbitrate": 1000],
                                         "enableEncryption": encrypted],
                                "hei": ["flv": hevcFlv, "sdk_params": ["VCodec": "hevc", "vbitrate": 2000]],
                                "low": ["flv": noBitrateFlv, "sdk_params": ["VCodec": "h264", "vbitrate": 0]],
                            ],
                            "ao": ["main": ["flv": "https://pull.example.com/audio.flv",
                                            "sdk_params": ["VCodec": "h264", "vbitrate": 10]]],
                        ]
                    ]]]
                ]
            ]]
        ]
    ]
    return try! JSONSerialization.data(withJSONObject: json)
}

@Test func enterStreamsKeepsOnlyH264WithBitrate() {
    let parsed = DYLiveEnterStreams.parse(enterJSON())
    #expect(parsed?.id == "room-1")
    #expect(parsed?.flv.count == 1, "hevc / 零码率 / 纯音频都要被筛掉")
    #expect(parsed?.flv["FULL_HD1"] == "https://pull.example.com/h264.flv")
    #expect(parsed?.hls["FULL_HD1"] == "https://pull.example.com/h264.m3u8")
    #expect(parsed?.def == "origin")
    #expect(parsed?.likeCount == 99)
    #expect(parsed?.viewers == "1.2万", "统计里的观看数优先")
    #expect(parsed?.totalViewers == "3.4万")
}

@Test func enterStreamsDropsEncryptedAndNonAvcStreams() {
    #expect(DYLiveEnterStreams.parse(enterJSON(includeH264: false))?.flv.isEmpty == true)
    #expect(DYLiveEnterStreams.parse(enterJSON(encrypted: true))?.flv.isEmpty == true)
}

@Test func enterStreamsRejectsRoomThatIsNotLive() {
    #expect(DYLiveEnterStreams.parse(enterJSON(status: 4)) == nil, "已下播的房间不算可播")
    #expect(DYLiveEnterStreams.roomStatus(enterJSON(status: 4)) == 4)
    #expect(DYLiveEnterStreams.roomStatus(Data("not json".utf8)) == nil)
    #expect(DYLiveEnterStreams.parse(Data("not json".utf8)) == nil)
}

@Test func enterStreamsRequiresRoomID() {
    var json = try! JSONSerialization.jsonObject(with: enterJSON()) as! [String: Any]
    var data = json["data"] as! [String: Any]
    var rooms = data["data"] as! [[String: Any]]
    rooms[0]["id_str"] = nil
    rooms[0]["id"] = nil
    data["data"] = rooms
    json["data"] = data
    let rebuilt = try! JSONSerialization.data(withJSONObject: json)
    #expect(DYLiveEnterStreams.parse(rebuilt) == nil, "没有房间 id 的解析结果没法用，返回 nil")
}


@Test func statsPublicInitExposesEveryField() {
    let stats = DYFollowLiveStats(http: 200, code: 0, hasList: true, list: 3, kept: 2, dropped: 1, parsed: true)
    #expect(stats.http == 200)
    #expect(stats.code == 0)
    #expect(stats.hasList && stats.list == 3 && stats.kept == 2 && stats.dropped == 1 && stats.parsed)
}


@Test func previewInsetsPublicInit() {
    let insets = DYLivePreviewInsets(top: 85, leading: 18, trailing: 18)
    #expect(insets.top == 85 && insets.leading == 18 && insets.trailing == 18)
}
