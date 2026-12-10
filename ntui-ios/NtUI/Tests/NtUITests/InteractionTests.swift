// InteractionTests —— 手感参数的可证伪化。
//
// 每一条断言对应吸收清单里的一个原则：
//   触摸容差 / 指针取消 / 手势消歧 / 轴向锁定+滞回 / 橡皮筋 /
//   滚动吸附+磁吸 / 速度连续性 / 感知延迟预算 / 防闪烁 / 同心圆角。

import CoreGraphics
import Testing
@testable import NtUI

@Suite("Interaction kernel")
struct InteractionTests {
    // MARK: - 触摸容差与指针取消

    @Test("小抖动仍算点击")
    func smallJitterIsClick() {
        var tracker = NtPressTracker()
        tracker.begin(at: CGPoint(x: 100, y: 100))
        tracker.move(to: CGPoint(x: 103, y: 102)) // 位移 ~3.6pt
        let outcome = tracker.end(elapsedMs: 120)
        #expect(outcome == .click)
    }

    @Test("超过容差变拖动，且不可逆（拖回原处也不算点击）")
    func dragCancelsTapPermanently() {
        var tracker = NtPressTracker()
        tracker.begin(at: .zero)
        let dragged = tracker.move(to: CGPoint(x: 30, y: 0))
        #expect(dragged == .becameDrag)
        // 拖回来
        tracker.move(to: CGPoint(x: 1, y: 0))
        let released = tracker.end(elapsedMs: 100)
        #expect(released == .becameDrag, "指针取消后松手不触发点击")
    }

    @Test("长按与点击分流")
    func longPressDisambiguation() {
        var quick = NtPressTracker()
        quick.begin(at: .zero)
        let quickOutcome = quick.end(elapsedMs: 200)
        #expect(quickOutcome == .click)

        var long = NtPressTracker()
        long.begin(at: .zero)
        let longOutcome = long.end(elapsedMs: 800)
        #expect(longOutcome == .longPress)

        var extreme = NtPressTracker()
        extreme.begin(at: .zero)
        let extremeOutcome = extreme.end(elapsedMs: 900)
        #expect(extremeOutcome == .longPress, "超过 maxDuration 但按下未动 = 长按")
    }

    @Test("系统取消后任何输入都不触发点击")
    func systemCancel() {
        var tracker = NtPressTracker()
        tracker.begin(at: .zero)
        tracker.cancel()
        let afterCancel = tracker.end(elapsedMs: 50)
        let moveAfterCancel = tracker.move(to: CGPoint(x: 1, y: 1))
        #expect(afterCancel == .cancelled)
        #expect(moveAfterCancel == .cancelled)
    }

    @Test("跟踪累计最大位移（用于预览/拖拽距离）")
    func travelAccumulates() {
        var tracker = NtPressTracker()
        tracker.begin(at: .zero)
        tracker.move(to: CGPoint(x: 20, y: 0))
        tracker.move(to: CGPoint(x: 5, y: 0))
        #expect(tracker.travel == 20)
    }

    // MARK: - 轴向锁定

    @Test("首个越过阈值的方向胜出并锁定")
    func axisLocksOnce() {
        var lock = NtAxisLock(threshold: 8)
        let first = lock.update(dx: 3, dy: 2)
        let locked = lock.update(dx: 12, dy: 4)
        let afterHysteresis = lock.update(dx: 2, dy: 40)
        #expect(first == .none, "未过阈值不锁")
        #expect(locked == .horizontal)
        #expect(afterHysteresis == .horizontal, "锁定后不翻回（滞回）")
    }

    @Test("锁定后另一轴分量归零")
    func axisConstrains() {
        var lock = NtAxisLock(threshold: 8)
        _ = lock.update(dx: 20, dy: 3)
        let d = lock.constrain(dx: 20, dy: 3)
        #expect(d.width == 20)
        #expect(d.height == 0)

        lock.reset()
        let free = lock.constrain(dx: 20, dy: 3)
        #expect(free.height == 3)
    }

    // MARK: - 橡皮筋

    @Test("橡皮筋：越界越多、增量越少，且永远小于位移")
    func rubberBandMonotone() {
        let d: CGFloat = 300
        let a = NtRubberBand.resistance(overshoot: 50, dimension: d)
        let b = NtRubberBand.resistance(overshoot: 100, dimension: d)
        let c = NtRubberBand.resistance(overshoot: 200, dimension: d)
        #expect(a > 0 && b > a && c > b)
        #expect(c < 200, "阻尼后必须小于手指位移")
        #expect(NtRubberBand.resistance(overshoot: -10, dimension: d) == 0)
    }

    // MARK: - 吸附

    @Test("就近吸附与磁吸阈值")
    func snapping() {
        #expect(NtSnap.nearest(21.6, step: 1) == 22)
        #expect(NtSnap.nearest(21.4, step: 1) == 21)
        // 磁吸：偏离吸附点超过阈值就不吸（否则滑杆会「粘死」）
        #expect(NtSnap.magnetic(21.9, step: 1, threshold: 0.05) == 21.9, "偏离 0.1 > 阈值 0.05，不吸")
        #expect(NtSnap.magnetic(21.9, step: 1, threshold: 0.25) == 22, "偏离 0.1 ≤ 阈值 0.25，吸到 22")
        #expect(NtSnap.scrollStop(offset: 340, pageLength: 320) == 320)
        #expect(NtSnap.scrollStop(offset: 500, pageLength: 320) == 640)
    }

    // MARK: - 动效数学

    @Test("速度越快时长越短（速度连续性）")
    func velocityShortensDuration() {
        let slow = NtMotionMath.duration(velocity: 100, distance: 300)
        let fast = NtMotionMath.duration(velocity: 3000, distance: 300)
        #expect(fast < slow)
        #expect(fast >= 120 && slow <= 420, "都要落在区间内")
    }

    @Test("弹簧收敛时间随阻尼增大而变短")
    func springSettling() {
        let soft = NtMotionMath.settlingTime(stiffness: 320, damping: 20)
        let crisp = NtMotionMath.settlingTime(stiffness: 320, damping: 40)
        #expect(soft > crisp)
        #expect(crisp >= 0.15, "收敛时间有下限：太快会看不见动画")
    }

    // MARK: - 感知延迟

    @Test("防闪烁：150ms 内不显示转圈")
    func spinnerDelay() {
        #expect(!NtSpinnerPolicy.shouldShow(elapsedMs: 100))
        #expect(NtSpinnerPolicy.shouldShow(elapsedMs: 151))
        #expect(NtLatency.doughertyMs == 400)
    }

    // MARK: - 几何

    @Test("同心圆角：外角 = 内角 + 内边距")
    func concentricRadius() {
        #expect(NtRadius.concentric(outer: 12, inset: 8) == 4)
        #expect(NtRadius.concentric(outer: 12, inset: 20) == 0, "不允许负圆角")
    }
}
