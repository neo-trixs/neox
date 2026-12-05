import Foundation
import Testing
@testable import NeoxCore

/// DYCancellable 的取消语义：一次取消、迟挂即取消、任务结束自动摘挂。
///
/// 从 XCTest 换到 Swift Testing（2026-12-05）：本机只有 Command Line Tools 时
/// Xcode 里的 XCTest.framework 不存在，`swift test` 直接编译失败
/// （"unable to resolve module dependency: 'XCTest'"）。Testing 随工具链安装，
/// 同一批用例本机就能跑 —— 覆盖率才有可能是本地读数，而不是只能等 CI。

/// dispose 之后，已经挂上的任务必须真的被 cancel（不是只在集合里删掉）。
@Test func disposeCancelsAttachedTask() async {
    let box = DYCancellable()
    let task = Task<Void, Never> { try? await Task.sleep(nanoseconds: 30_000_000_000) }
    box.attach(task)
    #expect(box.count == 1)

    box.dispose()

    #expect(box.isDisposed)
    #expect(box.count == 0)
    #expect(task.isCancelled, "dispose 必须 cancel 掉挂着的任务")
}

/// dispose 之后迟挂的任务立刻自毁并返回 false（调用方不用自己判）。
@Test func attachAfterDisposeIsRejectedAndCancelled() async {
    let box = DYCancellable()
    box.dispose()
    let task = Task<Void, Never> { try? await Task.sleep(nanoseconds: 30_000_000_000) }

    let accepted = box.attach(task)

    #expect(!accepted, "已经 dispose 的容器不许再收任务")
    #expect(task.isCancelled)
    #expect(box.count == 0)
}

/// dispose 可重复调用，语义不变（幂等）。
@Test func disposeIsIdempotent() {
    let box = DYCancellable()
    box.dispose()
    box.dispose()
    #expect(box.isDisposed)
}

/// cancelAll：取消当前任务、句柄仍可继续用（视图「换参数就重起」靠它，dispose 是终态）。
@Test func cancelAllCancelsTasksButKeepsHandleUsable() async {
    let box = DYCancellable()
    let first = Task<Void, Never> { try? await Task.sleep(nanoseconds: 30_000_000_000) }
    box.attach(first)

    box.cancelAll()

    #expect(first.isCancelled, "cancelAll 要 cancel 掉现有任务")
    #expect(box.count == 0)
    #expect(!box.isDisposed, "cancelAll 不是终态")

    let second = Task<Void, Never> { try? await Task.sleep(nanoseconds: 30_000_000_000) }
    #expect(box.attach(second), "cancelAll 之后还能挂新任务")
    second.cancel()
}

/// 任务跑完自动摘挂：handle 的 count 自己回到 0，不靠调用方清理。
@Test func taskDetachesItselfOnCompletion() async throws {
    let box = DYCancellable()
    let ran = Flag()
    box.run { ran.set() }
    #expect(ran.value || box.count == 1, "任务要么已跑完摘挂，要么还挂在集合里")

    let deadline = Date().addingTimeInterval(3)
    while box.count > 0, Date() < deadline {
        try await Task.sleep(nanoseconds: 10_000_000)
    }
    #expect(box.count == 0, "任务结束后必须自动摘挂")
}

/// run(_:) 要的是 @Sendable 闭包 → 跨并发域打标记用带锁的小盒子，不用可变捕获。
private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    var value: Bool {
        lock.lock(); defer { lock.unlock() }
        return flag
    }

    func set() {
        lock.lock(); flag = true; lock.unlock()
    }
}
