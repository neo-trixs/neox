// ListMetricsTests —— 列表窗口化数学。
//
// 这些函数决定「跳转到某条消息」「是否贴底」「渲染哪几行」，
// 错一格就是滚动错位/消息被裁，所以逐条断言。

import CoreGraphics
import Testing
@testable import NtUI

@Suite("List metrics")
struct ListMetricsTests {
    let heights: [CGFloat] = [50, 30, 60, 40, 100]

    @Test("内容总高")
    func contentHeight() {
        #expect(NtListMetrics.contentHeight(heights: heights) == 280)
        #expect(NtListMetrics.contentHeight(heights: []) == 0)
    }

    @Test("index → offset（越界夹紧）")
    func offsetOfIndex() {
        #expect(NtListMetrics.offset(of: 0, heights: heights) == 0)
        #expect(NtListMetrics.offset(of: 1, heights: heights) == 50)
        #expect(NtListMetrics.offset(of: 3, heights: heights) == 140)
        #expect(NtListMetrics.offset(of: 99, heights: heights) == 280)
        #expect(NtListMetrics.offset(of: -5, heights: heights) == 0)
    }

    @Test("offset → index（二分）")
    func indexAtOffset() {
        #expect(NtListMetrics.index(atOffset: 0, heights: heights) == 0)
        #expect(NtListMetrics.index(atOffset: 49, heights: heights) == 0)
        #expect(NtListMetrics.index(atOffset: 50, heights: heights) == 1)
        #expect(NtListMetrics.index(atOffset: 79, heights: heights) == 1)
        #expect(NtListMetrics.index(atOffset: 80, heights: heights) == 2)
        #expect(NtListMetrics.index(atOffset: 1_000, heights: heights) == 4)
    }

    @Test("可见窗口含预载行")
    func visibleRange() {
        let range = NtListMetrics.visibleRange(heights: heights, offset: 50, viewport: 100, overscan: 1)
        #expect(range == 0..<5)
    }

    @Test("可见窗口在两端夹紧")
    func visibleRangeClamps() {
        let range = NtListMetrics.visibleRange(heights: heights, offset: 0, viewport: 60, overscan: 2)
        #expect(range.lowerBound == 0)
        #expect(range.upperBound <= heights.count)
    }

    @Test("空输入安全")
    func visibleRangeEmpty() {
        #expect(NtListMetrics.visibleRange(heights: [], offset: 0, viewport: 100) == 0..<0)
        #expect(NtListMetrics.visibleRange(heights: heights, offset: 0, viewport: 0) == 0..<0)
    }

    @Test("贴底判定")
    func nearBottom() {
        #expect(NtListMetrics.isNearBottom(offset: 80, viewport: 200, heights: heights))
        #expect(NtListMetrics.isNearBottom(offset: 10, viewport: 200, heights: heights))
        #expect(!NtListMetrics.isNearBottom(offset: 0, viewport: 200, heights: heights))
    }
}
