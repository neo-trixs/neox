// nt-ui::lists —— 列表窗口化（虚拟化）计算。
//
// 对应 Telegram `Display/ListView.swift` 的核心思路：ListView 不渲染全部
// item，只渲染「可见区 + 上下各一屏预载」；高度由 item 自报并缓存，滚动时
// 只做 O(log n) 的偏移查找，不重排。
//
// SwiftUI 的 LazyVStack 已经做了类似的事，但有两处仍需自己算：
// 1. **滚动到指定消息**（跳转到被回复消息 / 未读分界）需要「index → offset」；
// 2. **稳定性判定**（是否贴底、是否可加载更早历史）需要「offset → index」。
//
// 本文件把这套数学抽成纯函数，便于单测（ListMetricsTests），
// 也便于 Rust 侧用同一组数字对账。

import Foundation

public enum NtListMetrics {
    /// 内容总高。
    public static func contentHeight(heights: [CGFloat]) -> CGFloat {
        heights.reduce(0, +)
    }

    /// 第 index 项的顶部偏移（index 越界时夹到两端，不 crash）。
    public static func offset(of index: Int, heights: [CGFloat]) -> CGFloat {
        guard !heights.isEmpty else { return 0 }
        let clamped = min(max(index, 0), heights.count)
        return heights[0..<clamped].reduce(0, +)
    }

    /// 偏移处的项下标（二分；用于「当前停在哪条消息」）。
    public static func index(atOffset offset: CGFloat, heights: [CGFloat]) -> Int {
        guard !heights.isEmpty else { return 0 }
        var low = 0
        var high = heights.count - 1
        var accumulated: CGFloat = 0
        // 前缀和 + 二分
        var prefix: [CGFloat] = []
        prefix.reserveCapacity(heights.count)
        for h in heights {
            accumulated += h
            prefix.append(accumulated)
        }
        if offset <= 0 { return 0 }
        if offset >= accumulated { return heights.count - 1 }
        // lowerBound：第一个「底边 > offset」的项 = 包含 offset 的项
        while low < high {
            let mid = (low + high) / 2
            if prefix[mid] <= offset {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return min(low, heights.count - 1)
    }

    /// 可见窗口：`[lowerBound, upperBound)`，含上下 overscan 行。
    ///
    /// 与 Telegram 预载策略一致：`overscan` 行 ≈ 一屏的量，向上滚动时
    /// 不会出现空白（它们提前一屏完成布局）。
    public static func visibleRange(
        heights: [CGFloat],
        offset: CGFloat,
        viewport: CGFloat,
        overscan: Int = 3
    ) -> Range<Int> {
        guard !heights.isEmpty, viewport > 0 else { return 0..<0 }
        let firstVisible = index(atOffset: max(0, offset), heights: heights)
        let lastVisible = index(atOffset: max(0, offset) + viewport, heights: heights)
        let lower = max(0, firstVisible - overscan)
        let upper = min(heights.count, lastVisible + overscan + 1)
        return lower..<max(lower, upper)
    }

    /// 是否贴底（聊天自动跟随的判定；阈值取 Telegram 同量级的一条气泡高）。
    public static func isNearBottom(
        offset: CGFloat,
        viewport: CGFloat,
        heights: [CGFloat],
        threshold: CGFloat = 80
    ) -> Bool {
        let maxOffset = max(0, contentHeight(heights: heights) - viewport)
        return maxOffset - offset < threshold
    }
}
