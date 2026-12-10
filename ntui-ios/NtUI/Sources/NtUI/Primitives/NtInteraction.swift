// nt-ui::interaction —— 手势精度内核（纯函数，可单测）。
//
// 吸收清单（13 类里的第 1 类「操作手感与交互精度」）在代码里的落点：
//   · 触摸容差      → NtTapTolerance（位移/时长上限）
//   · 指针取消      → NtPressTracker（超限即 cancels，松手可反悔）
//   · 手势消歧      → NtPressTracker 同时判定 click / longPress / drag
//   · 轴向锁定      → NtAxisLock（带滞回，防边缘抖动）
//   · 橡皮筋效应    → NtRubberBand（越界阻尼）
//   · 滚动吸附/磁吸 → NtSnap（就近吸附 + 磁吸阈值）
//   · 触觉分档      → NtHaptics（已有，配合 NtSnap 用 selection）
//
// 为什么放在纯函数里：手感参数是最容易被「顺手调一下」的东西，
// 没有断言就会在某个 commit 里悄悄变成「点不动 / 误触」。这里每条规则
// 都有边界值测试（InteractionTests）。

import CoreGraphics
import Foundation

// MARK: - 触摸容差与按压状态机

/// 点击容差：位移与时长双上限。
///
/// 参考量级（与 iOS 系统行为同阶）：
///   · 位移 10pt —— 超过就不算点击（手指抖动通常 < 3pt）
///   · 时长 500ms —— 超过走长按分支，不触发 click
public struct NtTapTolerance: Sendable, Equatable {
    public var maxTravel: CGFloat = 10
    public var maxDurationMs: Double = 500
    /// 长按判定阈值（> 该值且未移动 = longPress）
    public var longPressMs: Double = 500

    public static let canonical = NtTapTolerance()

    public init(maxTravel: CGFloat = 10, maxDurationMs: Double = 500, longPressMs: Double = 500) {
        self.maxTravel = maxTravel
        self.maxDurationMs = maxDurationMs
        self.longPressMs = longPressMs
    }
}

/// 一次按压的判定结果。
public enum NtPressOutcome: Sendable, Equatable {
    /// 还在按着（可用于高亮/预览）
    case pressed
    /// 松手且满足容差 → 这是一次点击
    case click
    /// 松手且按得久但没移动 → 长按
    case longPress
    /// 位移超限 → 变成拖动；松手也不触发 click（指针取消）
    case becameDrag
    /// 系统取消（来电/滚动容器抢手势）
    case cancelled
}

/// 按压跟踪器：纯状态机，不依赖 UIKit。
///
/// 用法（视图层）：
/// ```
/// var tracker = NtPressTracker()
/// onDragStart: tracker.begin(at:)
/// onDragMove:  tracker.move(to: dx: dy:) → .becameDrag 时撤销高亮
/// onEnd:       tracker.end(elapsedMs:)    → .click 才真正执行动作
/// ```
public struct NtPressTracker: Sendable {
    public private(set) var phase: NtPressOutcome = .cancelled
    private var origin: CGPoint = .zero
    private var maxTravel: CGFloat = 0
    public let tolerance: NtTapTolerance

    public init(tolerance: NtTapTolerance = .canonical) {
        self.tolerance = tolerance
    }

    public mutating func begin(at point: CGPoint) {
        origin = point
        maxTravel = 0
        phase = .pressed
    }

    /// 移动：持续累计最大位移，越过容差即判定为拖动（**不可逆** ——
    /// 拖出去再拖回来也不算点击，这是「指针取消」的语义）。
    @discardableResult
    public mutating func move(to point: CGPoint) -> NtPressOutcome {
        guard phase == .pressed else { return phase }
        let dx = point.x - origin.x
        let dy = point.y - origin.y
        maxTravel = max(maxTravel, sqrt(dx * dx + dy * dy))
        if maxTravel > tolerance.maxTravel {
            phase = .becameDrag
        }
        return phase
    }

    /// 松手：只有「没变拖动」的按压才可能产出 click / longPress。
    @discardableResult
    public mutating func end(elapsedMs: Double) -> NtPressOutcome {
        guard phase == .pressed else { return phase }
        if elapsedMs >= tolerance.longPressMs {
            phase = .longPress
        } else if elapsedMs <= tolerance.maxDurationMs {
            phase = .click
        } else {
            phase = .cancelled
        }
        return phase
    }

    public mutating func cancel() {
        phase = .cancelled
    }

    /// 本次按压累计的最大位移（拖动距离判定/预览用）。
    public var travel: CGFloat { maxTravel }
}

// MARK: - 轴向锁定

/// 滑动锁轴：先到阈值的方向胜出，之后锁定，直到手势结束。
///
/// 滞回（hysteresis）解决的是「贴着临界角抖动」：一旦锁定就不再翻回来，
/// 否则横向列表在斜着划时会来回抖。
public struct NtAxisLock: Sendable {
    public enum Axis: Sendable, Equatable {
        case none, horizontal, vertical
    }

    private let threshold: CGFloat
    public private(set) var axis: Axis = .none

    public init(threshold: CGFloat = 8) {
        self.threshold = threshold
    }

    public mutating func update(dx: CGFloat, dy: CGFloat) -> Axis {
        guard axis == .none else { return axis }
        let adx = abs(dx)
        let ady = abs(dy)
        if max(adx, ady) < threshold { return .none }
        axis = adx >= ady ? .horizontal : .vertical
        return axis
    }

    public mutating func reset() { axis = .none }

    /// 锁定后只放出对应轴的分量（另一轴归零）。
    public func constrain(dx: CGFloat, dy: CGFloat) -> CGSize {
        switch axis {
        case .none: return CGSize(width: dx, height: dy)
        case .horizontal: return CGSize(width: dx, height: 0)
        case .vertical: return CGSize(width: 0, height: dy)
        }
    }
}

// MARK: - 橡皮筋

public enum NtRubberBand {
    /// 越界阻尼：`f(x) = (1 - 1/(x·c/d + 1))·d`（与 iOS 滚动回弹同族公式）。
    ///
    /// - Parameters:
    ///   - overshoot: 手指越界距离（> 0）
    ///   - dimension: 容器长度（用于让越界量随容器大小缩放）
    ///   - coefficient: 阻尼系数（0.55 是 iOS 观感附近的常用值）
    public static func resistance(
        overshoot: CGFloat,
        dimension: CGFloat,
        coefficient: CGFloat = 0.55
    ) -> CGFloat {
        guard overshoot > 0, dimension > 0 else { return 0 }
        let x = overshoot
        let d = dimension
        let c = coefficient
        return (1 - 1 / (x * c / d + 1)) * d
    }
}

// MARK: - 吸附（磁吸档位）

public enum NtSnap {
    /// 就近吸附到 `step` 的整数倍。
    public static func nearest(_ value: Double, step: Double) -> Double {
        guard step > 0 else { return value }
        return (value / step).rounded() * step
    }

    /// 磁吸判定：离吸附点小于 `threshold` 时返回吸附值，否则原值。
    /// 用途：滑杆「靠近 22 就吸到 22」而不做全程吸附（避免拖不动）。
    public static func magnetic(_ value: Double, step: Double, threshold: Double) -> Double {
        guard step > 0, threshold > 0 else { return value }
        let target = nearest(value, step: step)
        return abs(target - value) <= threshold ? target : value
    }

    /// 滚动吸附：给一个滚动偏移与页长，返回最近的停靠点。
    public static func scrollStop(offset: CGFloat, pageLength: CGFloat) -> CGFloat {
        guard pageLength > 0 else { return offset }
        return (offset / pageLength).rounded() * pageLength
    }
}

// MARK: - 动效：速度连续性与可中断

public enum NtMotionMath {
    /// 手势速度 → 动画时长（速度连续性）。
    ///
    /// 快速甩出时用短时长（看起来是「顺势飞出」），慢速拖拽时用长时长
    /// （看起来是「跟上手」）。clamp 到 [minMs, maxMs] 防极端值。
    public static func duration(
        velocity: CGFloat,
        distance: CGFloat,
        minMs: Double = 120,
        maxMs: Double = 420
    ) -> Double {
        guard distance > 0, velocity > 0 else { return maxMs }
        // 以「剩余距离 / 速度」为基础时长，再压到区间内
        let raw = Double(distance / velocity) * 1000
        return min(max(raw, minMs), maxMs)
    }

    /// 弹簧的收敛时间估算（欠阻尼），用于给可中断动画挑 deadline。
    /// 参考：stiffness k、damping c，质量取 1。
    public static func settlingTime(stiffness: Double, damping: Double) -> Double {
        guard stiffness > 0 else { return 0.3 }
        let omega = sqrt(stiffness)
        let zeta = damping / (2 * omega)
        // 过阻尼/临界阻尼：一阶时间常数；欠阻尼：包络衰减到 1% 的时间
        let raw = zeta >= 1 ? 1.0 / (zeta * omega) : 4.6 / (zeta * omega)
        // 两端都夹：太快会看不见动画，太慢会「拖泥带水」
        return min(1.5, max(0.15, raw))
    }
}

// MARK: - 感知延迟预算

/// 等待感相关的三个常数（吸收清单第 2 类的量化基准）。
public enum NtLatency {
    /// 多尔蒂阈值：<=400ms 的响应让人保持心流；超过就变「在等机器」。
    public static let doughertyMs: Double = 400
    /// 防闪烁：加载超过该时长才显示转圈（否则闪烁比等待更烦）。
    public static let spinnerDelayMs: Double = 150
    /// 骨架屏替换阈值：超过该时长用骨架而不是空白。
    public static let skeletonDelayMs: Double = 300
}

/// 转圈显示策略（防闪烁加载延迟）。
public enum NtSpinnerPolicy {
    /// 已经等待了 `elapsedMs`，此刻是否该显示转圈？
    public static func shouldShow(elapsedMs: Double, delayMs: Double = NtLatency.spinnerDelayMs) -> Bool {
        elapsedMs >= delayMs
    }
}

// MARK: - 几何：同心圆角

public enum NtRadius {
    /// 同心圆角：外层圆角 == 内层圆角 + 内边距（Apple 的视觉规范）。
    /// 用法：卡片 12 + 内边距 8 ⇒ 内部元素 4；避免「内角比外角还圆」的突兀感。
    public static func concentric(outer: CGFloat, inset: CGFloat) -> CGFloat {
        max(0, outer - inset)
    }

    // 超椭圆（squircle）：SwiftUI 的 `RoundedRectangle(style: .continuous)` 就是
    // 超椭圆，不需要自造 beta 公式 —— 自绘 Path（如气泡）暂用圆弧，
    // 差异在 22pt 半径下不可见；这是**记录在案的取舍**，不是遗漏。
}
