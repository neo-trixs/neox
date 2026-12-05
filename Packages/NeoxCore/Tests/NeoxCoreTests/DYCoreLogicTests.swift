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
}
