import Foundation
import Testing
@testable import NeoxCore

/// DYStreamPlan 的纯计算：区间合并、下载上限、请求切分、MP4 顶层盒子。
///
/// 这些断言原来只能靠模拟器里的缓存行为间接观察；搬进核心包之后，同样的事情在
/// macOS 上是毫秒级的。判据集中在两处最容易出错的地方：
///   1) `nextFetch` 的「攒批」条件 —— 它决定了几百个小请求 vs 一次大请求；
///   2) `mediaStart` 的 moov/mdat 两种排布 —— 猜错就把「秒」换算成错的字节。

// MARK: 区间

@Test func insertKeepsRangesMergedAndSorted() {
    #expect(DYStreamPlan.insert(0..<0, into: [10..<20]) == [10..<20], "空区间不改动")
    let merged = DYStreamPlan.insert(15..<30, into: [10..<20])
    #expect(merged == [10..<30], "重叠合并")
    let touching = DYStreamPlan.insert(20..<25, into: [10..<20])
    #expect(touching == [10..<25], "首尾相接也要合并（判据是 < 不是 <=）")
    let scattered = DYStreamPlan.insert(15..<25, into: [0..<10, 30..<40])
    #expect(scattered == [0..<10, 15..<25, 30..<40], "不重叠就按起点排序插入")
    let bridge = DYStreamPlan.insert(8..<32, into: [0..<10, 30..<40])
    #expect(bridge == [0..<40], "跨两段时把它们连成一段")
}

@Test func contiguousCountsOnlyTheRangeHoldingTheOffset() {
    #expect(DYStreamPlan.contiguous(from: 0, in: []) == 0)
    #expect(DYStreamPlan.contiguous(from: 0, in: [0..<100]) == 100)
    #expect(DYStreamPlan.contiguous(from: 40, in: [0..<100]) == 60, "从中间起只剩尾巴")
    #expect(DYStreamPlan.contiguous(from: 100, in: [0..<100]) == 0, "末尾之后没有连续数据")
    #expect(DYStreamPlan.contiguous(from: 150, in: [0..<100, 200..<300]) == 0, "落在空洞里就是 0")
}

@Test func nextCachedStartAndCoverage() {
    #expect(DYStreamPlan.nextCachedStart(after: 0, in: []) == nil)
    #expect(DYStreamPlan.nextCachedStart(after: 0, in: [0..<100, 200..<300]) == 200)
    #expect(DYStreamPlan.nextCachedStart(after: 150, in: [0..<100, 200..<300]) == 200)
    #expect(DYStreamPlan.nextCachedStart(after: 250, in: [0..<100, 200..<300]) == nil)
    #expect(DYStreamPlan.covered([0..<100, 200..<300]) == 200)
    #expect(DYStreamPlan.covered([]) == 0)
}

@Test func isCompleteNeedsOneRangeFromZeroToTotal() {
    #expect(!DYStreamPlan.isComplete([], total: 100))
    #expect(!DYStreamPlan.isComplete([0..<100], total: 0), "不知道总长就不能算完整")
    #expect(DYStreamPlan.isComplete([0..<100], total: 100))
    #expect(DYStreamPlan.isComplete([0..<200], total: 100))
    #expect(!DYStreamPlan.isComplete([0..<50], total: 100))
    #expect(!DYStreamPlan.isComplete([0..<50, 50..<100], total: 100), "两段即使拼满也不算完整（调用方会先合并）")
}

// MARK: Shape 与下载上限

private let shape = DYStreamPlan.Shape(total: 6_000_000, mediaStart: 1_000_000, duration: 60)

@Test func shapeConvertsSecondsToBytes() {
    #expect(shape.bytesPerSecond == 83_333.33333333333)
    #expect(shape.offset(at: 0) == 1_000_000, "0 秒就是画面数据起点")
    #expect(shape.offset(at: -5) == 1_000_000, "负秒按 0 处理")
    #expect(shape.offset(at: 60) == 6_000_000, "整段就是文件尾")
    #expect(shape.offset(at: 600) == 6_000_000, "超出时长也不超过文件尾")

    let unknownDuration = DYStreamPlan.Shape(total: 6_000_000, mediaStart: 0, duration: 0)
    #expect(unknownDuration.bytesPerSecond == 100_000, "时长未知时按 60 秒估")
    let tiny = DYStreamPlan.Shape(total: 0, mediaStart: 0, duration: 30)
    #expect(tiny.bytesPerSecond == 1.0 / 30.0, "总长为 0 时至少留 1 字节，不能除出 0")
}

@Test func horizonFollowsPlayheadForCurrentAndHeadForOthers() {
    let wifiCurrent = DYStreamPlan.horizon(shape: shape, playhead: 10, current: true, cellular: false)
    let wifiIdle = DYStreamPlan.horizon(shape: shape, playhead: 10, current: false, cellular: false)
    #expect(wifiCurrent > wifiIdle, "当前条要比预加载条多下很多")
    // 预加载条的下限是「画面起点 + minimumMediaBytes」，比 head 秒换算出来的更大 ⇒ 取大者
    #expect(wifiIdle == shape.mediaStart + DYStreamPlan.minimumMediaBytes)
    #expect(wifiIdle > shape.offset(at: DYStreamPlan.headSecondsWiFi), "下限盖过 head 秒，避免只下了 moov 没画面")

    let cellularCurrent = DYStreamPlan.horizon(shape: shape, playhead: 10, current: true, cellular: true)
    #expect(cellularCurrent < wifiCurrent, "用流量时前瞻更短")

    let nilPlayhead = DYStreamPlan.horizon(shape: shape, playhead: nil, current: true, cellular: false)
    #expect(nilPlayhead >= shape.mediaStart + DYStreamPlan.minimumMediaBytes, "没有播放位置也要够首帧 + 一段画面")
}

@Test func horizonNeverGoesBelowMinimumMedia() {
    let huge = DYStreamPlan.Shape(total: 100_000_000, mediaStart: 900_000, duration: 600)
    let floor = DYStreamPlan.horizon(shape: huge, playhead: 0, current: false, cellular: true)
    #expect(floor == 900_000 + DYStreamPlan.minimumMediaBytes, "预加载至少要备够画面数据")
    let clamped = DYStreamPlan.horizon(shape: shape, playhead: 0, current: true, cellular: false)
    #expect(clamped >= shape.mediaStart)
    #expect(clamped <= shape.total)
}

@Test func pickResolutionPrefersLargestNotAboveTarget() {
    #expect(DYStreamPlan.pickResolution([144, 360, 720, 1080], target: 720) == 720)
    #expect(DYStreamPlan.pickResolution([144, 360, 720, 1080], target: 900) == 720)
    #expect(DYStreamPlan.pickResolution([720, 1080], target: 360) == 720, "全都超目标时给最小的那档")
    #expect(DYStreamPlan.pickResolution([0, -1], target: 720) == nil, "全是非法值就没有可选")
    #expect(DYStreamPlan.pickResolution([], target: 720) == nil)
}

@Test func topUpExtendsOnlyWhenBufferIsShort() {
    let base: Int64 = 2_000_000
    let short = DYStreamPlan.topUp(base: base, fedEnd: 2_100_000, buffered: 1, shape: shape, cellular: false)
    #expect(short > base, "缓冲不足时要多要一点")

    let enough = DYStreamPlan.topUp(base: base, fedEnd: 2_100_000, buffered: 999, shape: shape, cellular: false)
    #expect(enough == base, "缓冲够了就不再加")

    #expect(DYStreamPlan.topUp(base: base, fedEnd: nil, buffered: 1, shape: shape, cellular: false) == base, "没有 fedEnd 不知道喂到哪")
    #expect(DYStreamPlan.topUp(base: base, fedEnd: 2_100_000, buffered: nil, shape: shape, cellular: false) == base)
    #expect(DYStreamPlan.topUp(base: base, fedEnd: 2_100_000, buffered: .infinity, shape: shape, cellular: false) == base, "非有限值直接放弃")

    let capped = DYStreamPlan.topUp(base: base, fedEnd: 5_999_000, buffered: 0, shape: shape, cellular: false)
    #expect(capped <= shape.total, "不许超过文件尾")
}

@Test func jumpWindowHasMinimumOneMegabyte() {
    let small = DYStreamPlan.Shape(total: 100_000_000, mediaStart: 0, duration: 3600)
    let window = DYStreamPlan.jumpWindow(from: 1_000, shape: small)
    #expect(window.lowerBound == 1_000)
    #expect(window.upperBound - window.lowerBound >= 1024 * 1024, "再小的码率也要给 1MB 窗口")

    let atEnd = DYStreamPlan.jumpWindow(from: shape.total - 10, shape: shape)
    #expect(atEnd.upperBound == shape.total, "窗口不超过文件尾")
}

@Test func allowedEndTakesJumpWindowIntoAccount() {
    let horizon: Int64 = 1_000
    let windows: [Range<Int64>] = [2_000..<3_000]
    #expect(DYStreamPlan.allowedEnd(for: 0, horizon: horizon, windows: windows) == horizon)
    #expect(DYStreamPlan.allowedEnd(for: 2_500, horizon: horizon, windows: windows) == 3_000, "落在跳读窗口里就放宽到窗口尾")
    #expect(DYStreamPlan.allowedEnd(for: 3_000, horizon: horizon, windows: windows) == horizon, "窗口右端是开区间")
    #expect(DYStreamPlan.allowedEnd(for: 4_000, horizon: horizon, windows: windows) == horizon)
}

// MARK: 请求切分

@Test func nextFetchProbesWhenTotalUnknown() {
    #expect(DYStreamPlan.nextFetch(need: 0, ranges: [], total: nil, allowed: 0) == 0..<DYStreamPlan.probeBytes)
    #expect(DYStreamPlan.nextFetch(need: 10, ranges: [], total: nil, allowed: 0) == nil, "总长未知时只发一次探测请求")
}

@Test func nextFetchSkipsCachedAndRespectsBounds() {
    let total: Int64 = 10_000_000
    let allowed: Int64 = 5_000_000
    let first = DYStreamPlan.nextFetch(need: 0, ranges: [], total: total, allowed: allowed)
    #expect(first == 0..<DYStreamPlan.chunkBytes, "第一次按单次上限取")

    let skipped = DYStreamPlan.nextFetch(need: 0, ranges: [0..<2_000_000], total: total, allowed: allowed)
    #expect(skipped?.lowerBound == 2_000_000, "已缓存的部分直接跳过")

    let stopsAtCached = DYStreamPlan.nextFetch(need: 1_900_000, ranges: [2_000_000..<4_000_000], total: total, allowed: allowed)
    #expect(stopsAtCached == 1_900_000..<2_000_000, "请求到下一个已缓存区间就停")

    #expect(DYStreamPlan.nextFetch(need: 5_000_000, ranges: [], total: total, allowed: allowed) == nil, "超出允许范围不发")
    #expect(DYStreamPlan.nextFetch(need: total, ranges: [], total: total, allowed: allowed) == nil, "已经在文件尾")
}

@Test func nextFetchBatchesSmallReads() {
    let total: Int64 = 10_000_000
    // 允许范围只比 need 多一点点，且没碰到文件尾 / 已缓存区间 ⇒ 先不发，等范围长起来
    let tiny = DYStreamPlan.nextFetch(need: 1_000_000, ranges: [], total: total, allowed: 1_100_000)
    #expect(tiny == nil, "碎请求要攒批")

    // 同样很短，但已经碰到文件尾 ⇒ 必须发（不然永远读不到结尾）
    let atTail = DYStreamPlan.nextFetch(need: total - 1_000, ranges: [], total: total, allowed: total)
    #expect(atTail == (total - 1_000)..<total, "文件尾的小尾巴不许被攒批规则吞掉")

    // 碰到已缓存区间的起点也一样要发
    let beforeCached = DYStreamPlan.nextFetch(need: 1_000_000, ranges: [1_050_000..<2_000_000], total: total, allowed: 9_000_000)
    #expect(beforeCached == 1_000_000..<1_050_000)
}

// MARK: MP4 顶层盒子

/// MP4 顶层盒子：4 字节大端长度 + 4 字节类型（`size == 1` 时后面再跟 8 字节真长度）。
/// ⚠ 别用 `withUnsafeBytes(of: bigEndian)` 拼 —— 那会给 8 个字节，类型字段就整体错位
/// （第一版正是这么写错的，四条盒子用例一起红）。
private func u32(_ v: UInt32) -> Data {
    Data((0..<4).map { UInt8(truncatingIfNeeded: v >> (8 * (3 - UInt32($0)))) })
}

private func u64(_ v: UInt64) -> Data {
    Data((0..<8).map { UInt8(truncatingIfNeeded: v >> (8 * (7 - UInt64($0)))) })
}

private func box(_ type: String, size: UInt32) -> Data {
    u32(size) + Data(type.utf8)
}

private func box64(_ type: String, size: UInt64) -> Data {
    u32(1) + Data(type.utf8) + u64(size)
}

@Test func mediaStartFindsMoovBeforeMdat() {
    let moov = box("moov", size: 1_000)
    let total: Int64 = 2_000
    let start = DYStreamPlan.mediaStart(total: total) { offset, _ in
        offset == 0 ? moov : moov.prefix(16)
    }
    #expect(start == Int64(1_000), "moov 在前：画面数据从 moov 结束处开始")
}

@Test func mediaStartHandlesMdatFirst() {
    // ftyp(16) -> mdat 头，moov 在文件尾
    let ftyp = box("ftyp", size: 16)
    let mdat = box("mdat", size: 500)
    let total: Int64 = 5_000
    let start = DYStreamPlan.mediaStart(total: total) { offset, _ in
        if offset == 0 { return ftyp }
        if offset == 16 { return mdat }
        return nil
    }
    #expect(start == Int64(16 + 8), "mdat 在前：画面数据从 mdat 头之后开始")
}

@Test func mediaStartReadsSixtyFourBitSize() {
    let wide = box64("mdat", size: 4_000)
    let start = DYStreamPlan.mediaStart(total: 10_000) { offset, _ in
        offset == 0 ? wide : nil
    }
    #expect(start == Int64(16), "size == 1 时用 64 位长度，头部占 16 字节")
}

@Test func mediaStartTreatsZeroSizeAsRestOfFile() {
    let open = box("mdat", size: 0)
    let start = DYStreamPlan.mediaStart(total: 1_000) { offset, _ in
        offset == 0 ? open : nil
    }
    #expect(start == Int64(8), "size == 0 表示一直到文件尾")
}

@Test func mediaStartGivesUpOnGarbage() {
    let junk = Data([0, 0, 0, 4, 0x6a, 0x75, 0x6e, 0x6b])   // size 4 < 头部 8，非法
    #expect(DYStreamPlan.mediaStart(total: 100) { _, _ in junk } == nil)
    #expect(DYStreamPlan.mediaStart(total: 100) { _, _ in Data() } == nil, "读不到数据就返回 nil")
    #expect(DYStreamPlan.mediaStart(total: 4) { _, _ in junk } == nil, "文件比头还短")
}
