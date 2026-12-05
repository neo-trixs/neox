import Foundation
import CoreGraphics
import NeoxCore


#if DEBUG || FOLLOW_LIVE_LOGIC_MAIN
enum DYFollowLiveLogicTests {
    static func run() -> [String] {
        var failures: [String] = []
        func check(_ condition: Bool, _ message: String) {
            if !condition { failures.append(message) }
        }
        let loggedOut = DYFollowLiveStats(http: 200, code: 8, hasList: false, list: 0, kept: 0, dropped: 0, parsed: true)
        check(DYFollowLiveClassify.kind(status: 401, itemCount: 0, stats: loggedOut) == .notLoggedIn, "status_code 8 应为未登录")
        let quiet = DYFollowLiveStats(http: 200, code: 0, hasList: true, list: 0, kept: 0, dropped: 0, parsed: true)
        check(DYFollowLiveClassify.kind(status: 200, itemCount: 0, stats: quiet) == .nobodyLive, "空列表才是没人直播")
        let dropped = DYFollowLiveStats(http: 200, code: 0, hasList: true, list: 4, kept: 0, dropped: 4, parsed: true)
        check(DYFollowLiveClassify.kind(status: 200, itemCount: 0, stats: dropped) == .filtered, "有房间但没有流不能当成没人直播")
        check(DYFollowLiveClassify.kind(status: 200, itemCount: 2, stats: quiet) == .rooms, "有房间时应返回列表")
        let offline = DYFollowLiveStats(http: -1, code: nil, hasList: false, list: 0, kept: 0, dropped: 0, parsed: false)
        check(DYFollowLiveClassify.kind(status: -1, itemCount: 0, stats: offline) == .requestFailed, "网络失败")
        let garbled = DYFollowLiveStats(http: 200, code: nil, hasList: false, list: 0, kept: 0, dropped: 0, parsed: false)
        check(DYFollowLiveClassify.kind(status: 403, itemCount: 0, stats: garbled) == .requestFailed, "正文无法解析")
        check(DYFollowLiveClassify.kind(status: 200, itemCount: 0, stats: nil) == .unexpectedShape, "没有统计信息的空结果不能当成没人直播")
        check(DYFollowLiveClassify.kind(status: 200, itemCount: 1, stats: nil) == .rooms, "没有统计信息但有房间仍可展示")
        let other = DYFollowLiveStats(http: 200, code: 2154, hasList: false, list: 0, kept: 0, dropped: 0, parsed: true)
        check(DYFollowLiveClassify.kind(status: 401, itemCount: 0, stats: other) == .requestFailed, "其它业务码不是未登录")
        let timeout = DYFollowLiveStats(http: -2, code: nil, hasList: false, list: 0, kept: 0, dropped: 0, parsed: false)
        check(DYFollowLiveClassify.kind(status: -2, itemCount: 0, stats: timeout) == .requestFailed, "进房超时仍是请求失败")
        let hardTimeout = DYFollowLiveStats(http: -3, code: nil, hasList: false, list: 0, kept: 0, dropped: 0, parsed: false)
        check(DYFollowLiveClassify.kind(status: -3, itemCount: 0, stats: hardTimeout) == .requestFailed, "进房硬超时仍是请求失败")
        let unavailable = DYFollowLiveStats(http: 200, code: 0, hasList: true, list: 1, kept: 0, dropped: 1, parsed: true)
        check(DYFollowLiveClassify.kind(status: 200, itemCount: 0, stats: unavailable) == .filtered, "选中的房间没有线路")

        let endedBody = Data(#"{"status_code":0,"data":{"room_status":2,"data":[{"id_str":"7714649909135149862","status":4,"title":"t"}]}}"#.utf8)
        check(DYLiveEnterStreams.parse(endedBody) == nil, "已下播的房间没有线路")
        check(DYLiveEnterStreams.roomStatus(endedBody) == 4, "已下播的房间状态应为 4")
        let onAirBody = Data(#"{"status_code":0,"data":{"data":[{"id_str":"1","status":2,"stream_url":{"flv_pull_url":{},"hls_pull_url_map":{"HD1":"https://x/a.m3u8"}}}]}}"#.utf8)
        check(DYLiveEnterStreams.roomStatus(onAirBody) == 2, "在播的房间状态应为 2")
        check(DYLiveEnterStreams.parse(onAirBody) != nil, "在播的房间能取到线路")
        check(DYLiveEnterStreams.roomStatus(Data()) == nil, "空回包没有状态")
        func requestCount(_ script: String) -> Int { script.components(separatedBy: "await req").count - 1 }
        check(!DYFollowLiveScripts.list.contains("room/web/enter"), "展示列表不应请求房间详情")
        check(DYFollowLiveScripts.list.contains("webcast/web/feed/follow/"), "列表仍只走关注直播接口")
        check(requestCount(DYFollowLiveScripts.list) == 1, "列表脚本只发一次请求")
        check(DYFollowLiveScripts.list.contains("if (x.id) out.push(x)"), "没有流地址的房间仍要进列表")
        check(requestCount(DYFollowLiveScripts.room) == 1, "选中后只发一次进房请求")
        check(DYFollowLiveScripts.room.contains("room/web/enter"), "播放地址来自进房接口")
        check(DYFollowLiveScripts.room.contains("web_rid: rid"), "进房只带当前房间")

        var display = DYFollowSelection()
        check(display.detailWebRids.isEmpty, "20 个没有流地址的主播在展示前不需要详情请求")
        let firstPick = display.begin(roomID: "s3", webRid: "w3", hasStream: false)
        check(display.detailWebRids == ["w3"], "选择一个主播只解析这一间")
        let secondPick = display.begin(roomID: "s9", webRid: "w9", hasStream: false)
        check(!display.isCurrent(roomID: "s3", token: firstPick), "后一次选择使前一次结果失效")
        check(display.isCurrent(roomID: "s9", token: secondPick), "只有最新的选择可以应用")
        check(display.detailWebRids == ["w3", "w9"], "连续选择也不会回头请求整份列表")
        display.cancel()
        check(!display.isCurrent(roomID: "s9", token: secondPick), "关闭列表后迟到的结果不能再生效")
        var reuse = DYFollowSelection()
        _ = reuse.begin(roomID: "s1", webRid: "w1", hasStream: true)
        check(reuse.detailWebRids.isEmpty, "列表里已有流地址时直接复用")
        var missingRid = DYFollowSelection()
        _ = missingRid.begin(roomID: "s1", webRid: "", hasStream: false)
        check(missingRid.detailWebRids.isEmpty, "没有 webRid 时不能发详情请求")
        var resolving = DYFollowSelection()
        let ticketA = resolving.begin(roomID: "A", webRid: "wa", hasStream: false)
        resolving.startResolving(roomID: "A")
        let ticketB = resolving.begin(roomID: "B", webRid: "wb", hasStream: false)
        check(resolving.resolvingID == nil, "新的选择清掉上一个解析指示")
        resolving.startResolving(roomID: "B")
        check(resolving.isCurrent(roomID: "B", token: ticketB) && resolving.resolvingID == "B", "新房间可以进入解析")
        check(!resolving.complete(roomID: "A", token: ticketA) && resolving.resolvingID == "B", "旧房间完成不能清掉新指示")
        var emptyAfterResolving = DYFollowSelection()
        _ = emptyAfterResolving.begin(roomID: "s1", webRid: "w1", hasStream: false)
        emptyAfterResolving.startResolving(roomID: "s1")
        _ = emptyAfterResolving.begin(roomID: "s2", webRid: "", hasStream: false)
        check(emptyAfterResolving.resolvingID == nil && emptyAfterResolving.detailWebRids == ["w1"], "空 webRid 的新选择不显示指示也不追加详情")
        var dismissed = DYFollowSelection()
        let dismissedTicket = dismissed.begin(roomID: "s9", webRid: "w9", hasStream: false)
        dismissed.startResolving(roomID: "s9")
        dismissed.cancel()
        check(dismissed.resolvingID == nil && !dismissed.isCurrent(roomID: "s9", token: dismissedTicket), "关闭列表清掉指示且旧票据失效")

        check(DYFollowSelectionFailure.from(kind: .filtered, hasPlayableRoom: false) == .unavailable, "没有线路要有明确失败")
        check(DYFollowSelectionFailure.from(kind: .nobodyLive, hasPlayableRoom: false) == .unavailable, "进房时已经下播")
        check(DYFollowSelectionFailure.from(kind: .rooms, hasPlayableRoom: false) == .unavailable, "进房结果没有可播地址")
        check(DYFollowSelectionFailure.from(kind: .rooms, hasPlayableRoom: true) == nil, "拿到可播地址就可以进入")
        check(DYFollowSelectionFailure.from(kind: .requestFailed, hasPlayableRoom: false) == .requestFailed, "进房网络失败")
        check(DYFollowSelectionFailure.from(kind: .decodeFailed, hasPlayableRoom: false) == .decodeFailed, "进房数据无法解析")
        check(DYFollowSelectionFailure.from(kind: .unexpectedShape, hasPlayableRoom: false) == .decodeFailed, "进房结构异常按解析失败")
        check(DYFollowSelectionFailure.from(kind: .notLoggedIn, hasPlayableRoom: false) == nil, "未登录交给原来的登录状态")
        check(DYFollowSelectionFailure.unavailable.message == "这个直播间暂时没有可播放的线路", "没有线路的文案")
        check(DYFollowSelectionFailure.requestFailed.message == "直播线路获取失败", "网络失败的文案")
        check(DYFollowSelectionFailure.decodeFailed.message == "直播数据无法解析", "解析失败的文案")

        let resolved = DYFollowMetadata(id: "", webRid: "w", title: "", owner: "", avatar: nil, cover: "cover", viewers: "", portrait: false)
        let tapped = DYFollowMetadata(id: "1", webRid: "w", title: "标题", owner: "主播", avatar: "avatar", cover: nil, viewers: "9", portrait: true)
        let merged = resolved.fillingEmpty(from: tapped)
        check(merged.id == "1" && merged.webRid == "w" && merged.title == "标题" && merged.owner == "主播" && merged.avatar == "avatar" && merged.cover == "cover" && merged.viewers == "9" && merged.portrait == false, "进房结果补上列表里已有的名称")
        let labels = Set(Mirror(reflecting: merged).children.compactMap(\.label))
        check(!labels.contains("hls") && !labels.contains("flv"), "缓存元数据没有播放地址")

        var cache = DYFollowMetadataCache(ttl: 15)
        let cachedAt = Date(timeIntervalSince1970: 1_700_000_000)
        cache.store([tapped], now: cachedAt)
        check(cache.items(now: cachedAt.addingTimeInterval(14))?.count == 1, "15 秒内可以复用主播信息")
        check(cache.items(now: cachedAt.addingTimeInterval(15)) == nil, "到期后不再复用主播信息")
        cache.store([tapped], now: cachedAt)
        cache.store([], now: cachedAt.addingTimeInterval(1))
        check(cache.items(now: cachedAt.addingTimeInterval(1))?.count == 1, "空结果不能清掉还有效的主播信息")
        cache.invalidate()
        check(cache.items(now: cachedAt.addingTimeInterval(2)) == nil, "失效后 TTL 内不再返回主播信息")

        let sessionNow = Date(timeIntervalSince1970: 1_700_000_100)
        let accountA = DYFollowMetadata(id: "a", webRid: "wa", title: "甲", owner: "甲", avatar: nil, cover: nil, viewers: "", portrait: true)
        let accountB = DYFollowMetadata(id: "b", webRid: "wb", title: "乙", owner: "乙", avatar: nil, cover: nil, viewers: "", portrait: true)
        var session = DYFollowSessionCache(ttl: 15)
        check(session.generation == 0, "会话代际从 0 开始")
        session.store(items: [accountA], generation: session.generation, epoch: session.listEpoch, now: sessionNow)
        session.invalidate()
        check(session.cachedItems(now: sessionNow.addingTimeInterval(1)) == nil, "invalidate 后 TTL 内不再返回上一账号")
        session.store(items: [accountA], generation: 0, epoch: 0, now: sessionNow.addingTimeInterval(1))
        check(session.cachedItems(now: sessionNow.addingTimeInterval(1)) == nil, "旧 generation 的 store 不能写回")
        session.store(items: [accountB], generation: session.generation, epoch: session.listEpoch, now: sessionNow.addingTimeInterval(1))
        check(session.cachedItems(now: sessionNow.addingTimeInterval(2))?.map(\.id) == ["b"], "新 generation 的 store 才是账号 B")
        var poisoned = DYFollowSessionCache(ttl: 15)
        poisoned.store(items: [accountA], generation: poisoned.generation, epoch: poisoned.listEpoch, now: sessionNow)
        let poisonedGeneration = poisoned.generation
        let poisonedEpoch = poisoned.listEpoch
        poisoned.noteNotLoggedIn(generation: poisonedGeneration, epoch: poisonedEpoch)
        check(poisoned.generation == poisonedGeneration, "未登录不推进代际")
        check(poisoned.cachedItems(now: sessionNow.addingTimeInterval(1)) == nil, "未登录清掉仍有效的缓存")
        poisoned.store(items: [accountA], generation: poisonedGeneration, epoch: poisonedEpoch, now: sessionNow.addingTimeInterval(1))
        check(poisoned.cachedItems(now: sessionNow.addingTimeInterval(2)) == nil, "同一代际的迟到 store 不能恢复")
        check(poisoned.beginList(generation: poisoned.generation) == false, "未登录后的新列表请求不再合并旧任务")
        poisoned.store(items: [accountB], generation: poisoned.generation, epoch: poisoned.listEpoch, now: sessionNow.addingTimeInterval(2))
        check(poisoned.cachedItems(now: sessionNow.addingTimeInterval(2))?.map(\.id) == ["b"], "新的列表请求可以写入当前账号")
        poisoned.noteNotLoggedIn(generation: poisonedGeneration, epoch: poisonedEpoch)
        check(poisoned.cachedItems(now: sessionNow.addingTimeInterval(2))?.map(\.id) == ["b"], "旧 epoch 的未登录不能清掉新请求")
        poisoned.invalidate()
        poisoned.store(items: [accountB], generation: poisoned.generation, epoch: poisoned.listEpoch, now: sessionNow.addingTimeInterval(3))
        check(poisoned.cachedItems(now: sessionNow.addingTimeInterval(3))?.map(\.id) == ["b"], "下一次代际可以缓存")

        struct Sample { var id: String; var webRid: String; var label: String }
        let duplicateIDs = DYFollowLiveIdentity.unique([
            Sample(id: "1", webRid: "a", label: "first"),
            Sample(id: "1", webRid: "b", label: "second"),
        ], id: \.id, webRid: \.webRid)
        check(duplicateIDs.map(\.label) == ["first"], "重复 id 保留第一条")
        let duplicateRids = DYFollowLiveIdentity.unique([
            Sample(id: "1", webRid: "w", label: "first"),
            Sample(id: "2", webRid: "w", label: "second"),
        ], id: \.id, webRid: \.webRid)
        check(duplicateRids.map(\.label) == ["first"], "重复的非空 webRid 保留第一条")
        let emptyRids = DYFollowLiveIdentity.unique([
            Sample(id: "3", webRid: "", label: "a"),
            Sample(id: "4", webRid: "", label: "b"),
        ], id: \.id, webRid: \.webRid)
        check(emptyRids.map(\.id) == ["3", "4"], "空 webRid 且 id 不同都保留")
        check(DYFollowLiveIdentity.unique([Sample(id: "", webRid: "w", label: "empty")], id: \.id, webRid: \.webRid).isEmpty, "空 id 被丢掉")
        check(DYFollowAvatarPolicy.liveNow(stale: true, kind: .rooms, items: ["old"]).isEmpty, "过期结果清空头像")
        check(DYFollowAvatarPolicy.liveNow(stale: false, kind: .notLoggedIn, items: ["old"]).isEmpty, "未登录清空头像")
        check(DYFollowAvatarPolicy.liveNow(stale: false, kind: .requestFailed, items: ["old"]).isEmpty, "请求失败清空头像")
        check(DYFollowAvatarPolicy.liveNow(stale: false, kind: .decodeFailed, items: ["old"]).isEmpty, "解析失败清空头像")
        check(DYFollowAvatarPolicy.liveNow(stale: false, kind: .rooms, items: ["n1", "n2"]) == ["n1", "n2"], "有房间时换成新 id")

        var visit = DYLiveVisit()
        visit.replaceFeed(ids: ["rec-a", "rec-b"], currentID: "rec-a", zoneID: "1010014")
        visit.open("fol-b")
        check(!visit.acceptsRecommendation && visit.roomIDs == ["fol-b"] && visit.currentID == "fol-b", "打开关注直播间只保留这一间")
        visit.replaceFeed(ids: ["other"], currentID: "other", zoneID: nil)
        check(visit.roomIDs == ["fol-b"], "关注直播期间不能被推荐列表覆盖")
        visit.open("fol-a")
        check(visit.leave() && visit.roomIDs == ["rec-a", "rec-b"] && visit.currentID == "rec-a" && visit.zoneID == "1010014", "退出应回到打开前的推荐直播")
        check(visit.acceptsRecommendation, "回到推荐后可以继续翻页")
        check(!visit.leave(), "普通退出不再次清空推荐")
        var closed = DYLiveVisit()
        closed.replaceFeed(ids: ["rec-a", "rec-b"], currentID: "rec-a", zoneID: "1010014")
        var pending = DYFollowSelection()
        let pendingTicket = pending.begin(roomID: "fol-a", webRid: "wa", hasStream: false)
        pending.cancel()
        if pending.isCurrent(roomID: "fol-a", token: pendingTicket) { closed.open("fol-a") }
        check(closed.acceptsRecommendation && closed.roomIDs == ["rec-a", "rec-b"] && closed.currentID == "rec-a" && closed.zoneID == "1010014", "关闭列表后仍停留在原来的推荐直播")
        visit.open("fol-a")
        visit.clear()
        check(visit.acceptsRecommendation && visit.roomIDs.isEmpty, "重置后不再恢复旧的关注会话")

        let compact = DYLivePreviewChrome.buttonOriginY(feedMinY: 0, navMaxY: 46, safeTop: 85)
        check(compact == 85, "外屏按钮应落在状态栏安全区下沿")
        check(compact - 46 >= DYLivePreviewChrome.navGap, "外屏与导航间距至少 8")
        let regular = DYLivePreviewChrome.buttonOriginY(feedMinY: 0, navMaxY: 73, safeTop: 39)
        check(regular == 81 && regular - 73 == DYLivePreviewChrome.navGap, "内屏按钮应在导航下沿再加 8")
        let grown = DYLivePreviewChrome.buttonOriginY(feedMinY: 0, navMaxY: 120, safeTop: 85)
        check(grown == 128 && grown - 120 == DYLivePreviewChrome.navGap, "导航变高时按钮跟着下移并保持 8pt")
        let shifted = DYLivePreviewChrome.buttonOriginY(feedMinY: 20, navMaxY: 66, safeTop: 39)
        check(shifted == 54, "导航和直播层不在同一原点时用相对位置")
        check(DYLivePreviewChrome.buttonOriginY(feedMinY: 0, navMaxY: 0, safeTop: 85) == 85, "导航未测到时仍避开状态栏")
        check(DYLivePreviewChrome.horizontalInset(0) == 18, "没有侧边安全区时保留 18pt")
        check(DYLivePreviewChrome.horizontalInset(10) == 18, "小于内容边距时用 18")
        check(DYLivePreviewChrome.horizontalInset(82) == 82, "侧边安全区大于 18 时让开")
        check(DYLivePreviewChrome.minTapHeight == 44, "最小触摸高度 44")

        let outer = CGRect(x: 0, y: 0, width: 320, height: 700)
        let clear = DYLivePreviewChrome.containedInsets(pane: outer, top: 85, leading: 18, trailing: 18, regions: [])
        check(clear == DYLivePreviewInsets(top: 85, leading: 18, trailing: 18), "没有遮挡时外屏边距不变")
        let above = CGRect(x: 250, y: 0, width: 70, height: 50)
        let status = DYLivePreviewChrome.containedInsets(pane: outer, top: 85, leading: 18, trailing: 18, regions: [above])
        check(status == clear, "完全在按钮行上方的摄像头不推移预览头")
        let camera = CGRect(x: 250, y: 40, width: 70, height: 90)
        let dodged = DYLivePreviewChrome.containedInsets(pane: outer, top: 85, leading: 18, trailing: 18, regions: [camera])
        check(dodged.leading == 18 && dodged.top == 85, "右侧摄像头不把发现按钮和第一颗头像推出左边界")
        check(dodged.trailing >= 320 - 250 + DYLivePreviewChrome.reservedGap, "右侧摄像头改为右侧内边距")
        let leftEdge = CGRect(x: 0, y: 40, width: 70, height: 90)
        let fromLeft = DYLivePreviewChrome.containedInsets(pane: outer, top: 85, leading: 18, trailing: 18, regions: [leftEdge])
        check(fromLeft.leading >= 78 && fromLeft.trailing == 18, "左侧遮挡只增加左边距")
        check(fromLeft.leading + fromLeft.trailing < outer.width, "左边距仍留在窗格内")
        let across = CGRect(x: 0, y: 70, width: 320, height: 40)
        let lowered = DYLivePreviewChrome.containedInsets(pane: outer, top: 85, leading: 18, trailing: 18, regions: [across])
        check(lowered.top >= 118 && lowered.leading == 18, "横跨按钮行的遮挡往下让，左边距不动")
        let inner = CGRect(x: 0, y: 0, width: 820, height: 600)
        let innerClear = DYLivePreviewChrome.containedInsets(pane: inner, top: 81, leading: 18, trailing: 18, regions: [])
        check(innerClear == DYLivePreviewInsets(top: 81, leading: 18, trailing: 18), "内屏没有遮挡时保持导航下沿")
        let shiftedPane = CGRect(x: 400, y: 20, width: 380, height: 640)
        let hinge = CGRect(x: 390, y: 0, width: 24, height: 640)
        let book = DYLivePreviewChrome.containedInsets(pane: shiftedPane, top: 12, leading: 18, trailing: 18, regions: [hinge])
        check(book.leading >= 18 && book.leading + book.trailing < shiftedPane.width, "分屏窗格里的折痕不把内容推出窗格")
        let stripClear = DYLivePreviewChrome.avatarStripInsets(conservativeTrailing: 18, pane: outer, top: 85, leading: 18, divisions: [])
        check(stripClear.trailing == 18 && stripClear.scrollTail == 0, "没有额外避让时头像条不另加尾距")
        let stripStatus = DYLivePreviewChrome.avatarStripInsets(conservativeTrailing: dodged.trailing, pane: outer, top: 85, leading: 18, divisions: [])
        check(stripStatus.trailing == 18, "状态栏遮挡不把整条头像行缩进去")
        check(stripStatus.scrollTail == dodged.trailing - 18, "最后一颗头像仍能滑出遮挡区")
        check(dodged.trailing > stripStatus.trailing, "发现按钮继续使用更保守的右边距")
        let fold = CGRect(x: 280, y: 0, width: 40, height: 700)
        let stripFold = DYLivePreviewChrome.avatarStripInsets(conservativeTrailing: 90, pane: outer, top: 85, leading: 18, divisions: [fold])
        check(stripFold.trailing >= 48 && stripFold.trailing <= 90, "头像条仍让开窗格里的折痕")
        check(stripFold.scrollTail == 90 - stripFold.trailing, "折痕之外的遮挡留在滚动尾距")
        check(stripFold.trailing < 90, "折痕避让不会再占满整个右侧系统区")

        // 列表给的是 H.265（没有能播的 FLV）时，先用进房接口换 H.264 FLV
        typealias Up = DYLiveH264Upgrade<String>
        check(Up.wanted(hasFLV: false, hasHLS: true, webRid: "r1"), "只有 HLS 的房间要换 H.264")
        check(!Up.wanted(hasFLV: true, hasHLS: true, webRid: "r1"), "已有 H.264 FLV 不再请求")
        check(!Up.wanted(hasFLV: false, hasHLS: true, webRid: ""), "没有 web_rid 没法请求")
        check(!Up.wanted(hasFLV: false, hasHLS: false, webRid: "r1"), "没有线路的关注房间走原来的解析")
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        var up = Up()
        check(up.next("a", wanted: false, now: t0) == .play, "不需要换就直接播")
        check(up.next("a", wanted: true, now: t0) == .request, "第一次要发请求")
        up.begin("a")
        check(up.next("a", wanted: true, now: t0) == .wait, "请求在路上不重复发")
        check(up.giveUp("a"), "等超时放弃一次")
        check(!up.giveUp("a"), "同一轮不重复放弃")
        check(up.next("a", wanted: true, now: t0) == .play, "放弃后先播原线路")
        up.finish("a", room: "a-h264", now: t0)
        check(!up.giveUp("a"), "结果回来后超时任务不再动作")
        check(up.upgraded("a", now: t0.addingTimeInterval(10)) == "a-h264", "有效期内用换好的线路")
        check(up.next("a", wanted: true, now: t0.addingTimeInterval(10)) == .play, "换过的房间重新进列表也不再请求")
        check(up.upgraded("a", now: t0.addingTimeInterval(Up.successTTL + 1)) == nil, "过期后不再用旧线路")
        check(up.next("a", wanted: true, now: t0.addingTimeInterval(Up.successTTL + 1)) == .request, "过期后重新请求")
        up.begin("b"); up.finish("b", room: nil, now: t0)
        check(up.upgraded("b", now: t0) == nil, "失败没有可用版本")
        check(up.next("b", wanted: true, now: t0.addingTimeInterval(5)) == .play, "失败后一段时间内直接播原线路")
        check(up.next("b", wanted: true, now: t0.addingTimeInterval(Up.failureTTL + 1)) == .request, "失败冷却后再试")
        check(Up.waitLimit <= 2, "播放前最多等 2 秒")

        // 切台预加载方式：只有电量充足、Wi-Fi、不发热时才两路同时播
        check(DYLivePreloadPolicy.mode(lowPower: false, cellular: false, thermal: 0) == .full, "平时零等待")
        check(DYLivePreloadPolicy.mode(lowPower: false, cellular: false, thermal: 1) == .full, "偏热还不切")
        check(DYLivePreloadPolicy.mode(lowPower: true, cellular: false, thermal: 0) == .preview, "低电量模式省电")
        check(DYLivePreloadPolicy.mode(lowPower: false, cellular: true, thermal: 0) == .preview, "用流量省电")
        check(DYLivePreloadPolicy.mode(lowPower: false, cellular: false, thermal: 2) == .preview, "发热省电")
        check(DYLivePreloadPolicy.fullMaxSeconds <= 30, "两路同时播不长挂")
        check(DYLivePreloadPolicy.previewFreshSeconds < DYLivePreloadPolicy.previewShowSeconds, "画面先变旧再过期")

        // 进房回包解析（夹具是手写的，不含真实签名地址）
        func enter(status: Int = 2, code: Int = 0, codec: String = "h264", bitrate: Any = 4000000,
                   encrypted: Bool = false, group: String = "hd", sameURL: Bool = true) -> Data {
            let url = "https://example.invalid/s_hd.flv?sign=fixture"
            let stream: [String: Any] = ["flv": sameURL ? url : url + "&x=1", "enableEncryption": encrypted,
                                         "sdk_params": "{\"VCodec\":\"\(codec)\",\"vbitrate\":\(bitrate)}"]
            let sdk = try! JSONSerialization.data(withJSONObject: ["data": [group: ["main": stream]]])
            let su: [String: Any] = ["flv_pull_url": ["HD1": url], "hls_pull_url_map": ["HD1": "https://example.invalid/s.m3u8"],
                                     "default_resolution": "HD1",
                                     "live_core_sdk_data": ["pull_data": ["stream_data": String(decoding: sdk, as: UTF8.self)]]]
            let o: [String: Any] = ["status_code": code, "data": ["data": [["id_str": "r1", "status": status, "stream_url": su]]]]
            return try! JSONSerialization.data(withJSONObject: o)
        }
        let okEnter = DYLiveEnterStreams.parse(enter())
        check(okEnter?.id == "r1" && okEnter?.flv["HD1"] != nil && okEnter?.hls["HD1"] != nil && okEnter?.def == "HD1", "H.264 FLV 与 HLS 都取到")
        check(DYLiveEnterStreams.parse(enter(bitrate: "\"4000000\""))?.flv.isEmpty == false, "码率是字符串也认")
        check(DYLiveEnterStreams.parse(enter(codec: "h265"))?.flv.isEmpty == true, "H.265 的 FLV 不要")
        check(DYLiveEnterStreams.parse(enter(group: "ao"))?.flv.isEmpty == true, "纯音频的 H.264 标记不能当视频证据")
        check(DYLiveEnterStreams.parse(enter(encrypted: true))?.flv.isEmpty == true, "加密流不要")
        check(DYLiveEnterStreams.parse(enter(sameURL: false))?.flv.isEmpty == true, "URL 必须完全一致")
        check(DYLiveEnterStreams.parse(enter(bitrate: 0))?.flv.isEmpty == true, "码率为 0 不算视频")
        check(DYLiveEnterStreams.parse(enter(status: 4)) == nil, "已下播返回 nil")
        check(DYLiveEnterStreams.parse(enter(code: 10037)) == nil, "业务码非 0 返回 nil")
        check(DYLiveEnterStreams.parse(Data()) == nil, "空包（风控）返回 nil")
        return failures
    }
}
#endif

#if FOLLOW_LIVE_LOGIC_MAIN
@main
struct DYFollowLiveLogicMain {
    static func main() {
        let failures = DYFollowLiveLogicTests.run()
        if failures.isEmpty {
            print("DYFollowLiveLogicTests passed")
        } else {
            for failure in failures { print("FAIL \(failure)") }
            exit(1)
        }
    }
}
#endif
