import XCTest
import CoreGraphics
@testable import NeoxCore

/// 下沉到 NeoxCore 的纯逻辑，之前没有任何用例覆盖（第二批 T6 搬进来的三个）。
/// 断言只钉「写下来的语义」，不钉实现细节。
final class DYCoreLogicTests: XCTestCase {

    // MARK: - DYStreamPlan：区间合并与「还能下多少」

    /// 不相邻的两段之间插一段：三段都要在，且有序
    func testInsertKeepsDisjointRanges() {
        let merged = DYStreamPlan.insert(5..<10, into: [0..<4, 11..<20])
        XCTAssertEqual(merged, [0..<4, 5..<10, 11..<20])
    }

    /// 与已有区间重叠时必须合并成一段（重复下载 = 白烧流量）
    func testInsertMergesOverlappingRanges() {
        let merged = DYStreamPlan.insert(3..<8, into: [0..<4, 6..<10])
        XCTAssertEqual(merged, [0..<10])
    }

    /// 空区间不改动
    func testInsertIgnoresEmptyRange() {
        XCTAssertEqual(DYStreamPlan.insert(7..<7, into: [0..<4]), [0..<4])
    }

    /// 从 offset 起本地连续多少：只算覆盖它的那一段
    func testContiguousCountsOnlyTheCoveringRange() {
        XCTAssertEqual(DYStreamPlan.contiguous(from: 5, in: [0..<10]), 5)
        XCTAssertEqual(DYStreamPlan.contiguous(from: 20, in: [0..<10]), 0)
    }

    func testCoveredSumsAllRanges() {
        XCTAssertEqual(DYStreamPlan.covered([0..<10, 20..<25]), 15)
        XCTAssertEqual(DYStreamPlan.covered([]), 0)
    }

    /// 只有「一段、从 0 开始、覆盖到 total」才算整份缓存好
    func testIsCompleteRequiresSingleRangeFromZero() {
        XCTAssertTrue(DYStreamPlan.isComplete([0..<100], total: 100))
        XCTAssertTrue(DYStreamPlan.isComplete([0..<120], total: 100))
        XCTAssertFalse(DYStreamPlan.isComplete([0..<99], total: 100))
        XCTAssertFalse(DYStreamPlan.isComplete([0..<50, 50..<100], total: 100))
        XCTAssertFalse(DYStreamPlan.isComplete([0..<100], total: 0))
    }

    func testNextCachedStartFindsFollowingRange() {
        XCTAssertEqual(DYStreamPlan.nextCachedStart(after: 5, in: [0..<10, 20..<30]), 20)
        XCTAssertNil(DYStreamPlan.nextCachedStart(after: 25, in: [0..<10, 20..<30]))
    }

    /// 码率没得选时退回最小可用档，不需要超过目标
    func testPickResolutionPrefersLargestUnderTarget() {
        XCTAssertEqual(DYStreamPlan.pickResolution([360, 720, 1080], target: 800), 720)
        XCTAssertEqual(DYStreamPlan.pickResolution([360, 720, 1080], target: 100), 360)
        XCTAssertNil(DYStreamPlan.pickResolution([], target: 800))
        XCTAssertNil(DYStreamPlan.pickResolution([0, -1], target: 800))
    }

    /// 没形态信息（fedEnd/buffered 为 nil 或 NaN）就不加预算
    func testTopUpNeedsFiniteInputs() {
        let shape = DYStreamPlan.Shape(total: 10_000_000, mediaStart: 0, duration: 30)
        XCTAssertEqual(DYStreamPlan.topUp(base: 1000, fedEnd: nil, buffered: nil, shape: shape, cellular: false), 1000)
        XCTAssertEqual(DYStreamPlan.topUp(base: 1000, fedEnd: 5000, buffered: .nan, shape: shape, cellular: false), 1000)
    }

    /// 到底了就停在 total，不许把下界指到文件外面
    func testHorizonNeverExceedsTotal() {
        let shape = DYStreamPlan.Shape(total: 1_000_000, mediaStart: 10_000, duration: 20)
        let horizon = DYStreamPlan.horizon(shape: shape, playhead: 19, current: true, cellular: true)
        XCTAssertLessThanOrEqual(horizon, shape.total)
        XCTAssertGreaterThanOrEqual(horizon, shape.mediaStart)
    }

    /// 非当前条只预取开头一小段（不能把整个列表的后续都预先下满）
    func testHorizonForNonCurrentItemIsHeadOnly() {
        let shape = DYStreamPlan.Shape(total: 10_000_000, mediaStart: 0, duration: 60)
        let head = DYStreamPlan.horizon(shape: shape, playhead: 30, current: false, cellular: false)
        let current = DYStreamPlan.horizon(shape: shape, playhead: 30, current: true, cellular: false)
        XCTAssertLessThan(head, current)
    }

    /// 需要 0 字节且不知道总长 = 先探一下（probeBytes），不是空返回
    func testNextFetchProbesWhenTotalUnknown() {
        XCTAssertEqual(DYStreamPlan.nextFetch(need: 0, ranges: [], total: nil, allowed: .max), 0..<DYStreamPlan.probeBytes)
        XCTAssertNil(DYStreamPlan.nextFetch(need: 4, ranges: [], total: nil, allowed: .max))
    }

    /// 已经越界 / 没被允许就不发请求
    func testNextFetchRespectsTotalAndAllowed() {
        XCTAssertNil(DYStreamPlan.nextFetch(need: 100, ranges: [], total: 100, allowed: .max))
        XCTAssertNil(DYStreamPlan.nextFetch(need: 10, ranges: [], total: 10_000, allowed: 10))
    }

    // MARK: - DYHashtag：话题切分

    func testNamesExtractsBothFullWidthAndHalfWidthTags() {
        XCTAssertEqual(DYHashtag.names(in: "#猫 ＃狗 你好"), ["猫", "狗"])
    }

    /// 同一个话题大小写/全半角不同只算一个（去重按 key 比）
    func testNamesDeduplicatesByNormalizedKey() {
        XCTAssertEqual(DYHashtag.key("ＡＢＣ"), DYHashtag.key("abc"))
        XCTAssertEqual(DYHashtag.names(in: "#ABC #abc"), ["ABC"])
    }

    /// 已知话题名里有空格/标点时，长名优先，且不与短名重复计一次
    func testKnownNamesWinAndLongerFirst() {
        let names = DYHashtag.names(in: "#猫猫猫好可爱", knownNames: ["猫", "猫猫猫"])
        XCTAssertTrue(names.contains("猫猫猫"), "长名必须先匹配到：\(names)")
    }

    func testNameRejectsGarbageInput() {
        XCTAssertNil(DYHashtag.name(from: "#"))
        XCTAssertNil(DYHashtag.name(from: "#a#b"))
        XCTAssertEqual(DYHashtag.name(from: "  #猫咪 "), "猫咪")
    }

    // MARK: - DYMessageSidebarLayout：右栏几何

    func testShowsSplitOnlyForWideLandscape() {
        XCTAssertTrue(DYMessageSidebarLayout.showsSplit(in: CGSize(width: 600, height: 400)))
        XCTAssertFalse(DYMessageSidebarLayout.showsSplit(in: CGSize(width: 500, height: 900)))
        // 折起来的外屏（window 比屏幕更方）不该分栏
        XCTAssertFalse(DYMessageSidebarLayout.showsSplit(in: CGSize(width: 600, height: 400),
                                                         window: CGSize(width: 600, height: 800)))
    }

    func testExpandedWidthIsClampedToReasonableRange() {
        XCTAssertEqual(DYMessageSidebarLayout.expandedBounds(in: 1000), 280...380)
        XCTAssertEqual(DYMessageSidebarLayout.expandedBounds(in: 400), 200...200)
    }

    /// fraction <= 0 是「拖到最小」⇒ 收成 96pt 窄条
    func testZeroFractionCollapsesToCompactRail() {
        XCTAssertEqual(DYMessageSidebarLayout.listWidth(fraction: 0, in: 1000), DYMessageSidebarLayout.compactWidth)
        // NaN（外部算出来是脏值）不许把宽度搞成 NaN
        XCTAssertEqual(DYMessageSidebarLayout.listWidth(fraction: .nan, in: 1000), 360)
    }

    /// 从展开态往左拖过 collapseDistance ⇒ 直接归零（收成窄条）
    func testDraggingPastCollapseDistanceReturnsZero() {
        XCTAssertEqual(DYMessageSidebarLayout.fraction(startWidth: 300, translation: -1000, in: 1000), 0)
    }

    /// 从窄条往右拖不够 expansionDistance ⇒ 保持 0（防手抖）
    func testTinyDragFromRailDoesNotExpand() {
        XCTAssertEqual(DYMessageSidebarLayout.fraction(startWidth: 96, translation: 10, in: 1000), 0)
    }

    // MARK: - FCDeviceNames

    func testDeviceTableHasNoEmptyEntries() {
        XCTAssertFalse(FCDeviceNames.table.isEmpty)
        XCTAssertFalse(FCDeviceNames.table.contains { $0.key.isEmpty || $0.value.isEmpty })
    }

    // MARK: - DYStreamPlan：预取窗口的边界（补覆盖率，钉语义）

    /// offset 不在任何已缓存窗口里 ⇒ 允许到 horizon
    func testAllowedEndFallsBackToHorizon() {
        XCTAssertEqual(DYStreamPlan.allowedEnd(for: 0, horizon: 5_000_000, windows: [1_000_000..<2_000_000]), 5_000_000)
    }

    /// offset 落在已缓存窗口里 ⇒ 至少允许到这个窗口的尾（本地已有，不该被 horizon 卡住）
    func testAllowedEndExtendsToCoveringWindow() {
        XCTAssertEqual(DYStreamPlan.allowedEnd(for: 1_500_000, horizon: 1_600_000, windows: [1_000_000..<2_000_000]), 2_000_000)
    }

    /// 跳转窗口：起点落在窗口里就不给（已经在下这一段了），否则给一个以起点为开头的窗口
    func testJumpWindowIsCenteredAndIdempotent() {
        let shape = DYStreamPlan.Shape(total: 10_000_000, mediaStart: 0, duration: 100)
        let window = DYStreamPlan.jumpWindow(from: 2_000_000, shape: shape)
        XCTAssertLessThanOrEqual(window.lowerBound, 2_000_000)
        XCTAssertGreaterThan(window.upperBound, 2_000_000)
        XCTAssertEqual(DYStreamPlan.jumpWindow(from: window.lowerBound, shape: shape), window)
    }

    /// 已经喂得够远（buffered 超过前瞻）就不再追加预算
    func testTopUpNoOpWhenAlreadyFedEnough() {
        let shape = DYStreamPlan.Shape(total: 10_000_000, mediaStart: 0, duration: 30)
        XCTAssertEqual(DYStreamPlan.topUp(base: 3_000_000, fedEnd: 4_000_000, buffered: 60, shape: shape, cellular: false), 3_000_000)
    }

    /// 喂得不够时追加，但绝不越过 total
    func testTopUpExtendsButNeverPastTotal() {
        let shape = DYStreamPlan.Shape(total: 2_000_000, mediaStart: 0, duration: 30)
        let out = DYStreamPlan.topUp(base: 100_000, fedEnd: 1_900_000, buffered: 1, shape: shape, cellular: true)
        XCTAssertGreaterThan(out, 100_000)
        XCTAssertLessThanOrEqual(out, shape.total)
    }

    /// Shape 的换算：码率 = (total - mediaStart) / duration；duration 太小时按 60s 兜底
    func testShapeBytesPerSecondAndOffset() {
        let shape = DYStreamPlan.Shape(total: 6_000_000, mediaStart: 1_000_000, duration: 10)
        XCTAssertEqual(shape.bytesPerSecond, 500_000, accuracy: 1)
        XCTAssertEqual(shape.offset(at: 0), 1_000_000)
        XCTAssertEqual(shape.offset(at: 2), 2_000_000)
        XCTAssertEqual(shape.offset(at: -5), 1_000_000, "负秒数按 0 处理")
        XCTAssertEqual(shape.offset(at: 1_000), shape.total, "超出时长钉在 total")

        let tiny = DYStreamPlan.Shape(total: 6_000_000, mediaStart: 0, duration: 0)
        XCTAssertEqual(tiny.bytesPerSecond, 100_000, accuracy: 1, "duration<=0.5 时按 60s 兜底")
    }

    // MARK: - DYStore：文件与通知（补覆盖率）

    func testSaveAndLoadTextRoundTrip() {
        let name = "test_text_\(UUID().uuidString).txt"
        DYStore.shared.saveText("你好\n世界", name: name)
        XCTAssertEqual(DYStore.shared.loadText(name: name), "你好\n世界")
        DYStore.shared.saveText("", name: name)
        XCTAssertEqual(DYStore.shared.loadText(name: name), "")
    }

    /// 不存在的文件名读回 nil，不许崩
    func testLoadTextReturnsNilForMissingFile() {
        XCTAssertNil(DYStore.shared.loadText(name: "nope_\(UUID().uuidString).txt"))
    }

    /// 通知名是「key 派生」的：同一个 key 两次拿到同一个 name，不同 key 不同
    func testChangedNotificationIsDerivedFromKey() {
        XCTAssertEqual(DYStore.changedNotification("a"), DYStore.changedNotification("a"))
        XCTAssertNotEqual(DYStore.changedNotification("a"), DYStore.changedNotification("b"))
    }

    /// 文件 URL 必须落在 neox-store 目录下（单一真源，不许各自挑目录）
    func testFileURLStaysInNeoxStoreDirectory() {
        let url = DYStore.shared.fileURL("x.bin")
        XCTAssertTrue(url.path.contains("/neox-store/"), url.path)
    }
}
