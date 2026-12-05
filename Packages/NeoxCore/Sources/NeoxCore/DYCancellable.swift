//
//  DYCancellable.swift
//  DouDuo
//
//  统一取消语义（取自 Telegram iOS 的 `Disposable` / SSignalKit 的消费即释放纪律）：
//  谁起任务，谁拿一个句柄；句柄只能被取消一次，取消后再挂的任务立刻自毁。
//
//  为什么 neox 需要：现在各视图自己存 `@State private var task: Task<Void, Never>?`，
//  取消时靠「先 cancel 再置 nil」，漏一处就留下一个还在跑的 Task（切页后仍在下缓存 / 仍在上报）。
//  这里只做三件最小的事：
//   1) 单次取消（幂等）：cancel() 调多次效果一样；
//   2) 迟挂即取消：dispose 之后 `attach` 的任务立刻 cancel，不用调用方自己判；
//   3) 自动摘挂：任务结束自动把自己从集合里去掉，不靠调用方清理。
//

import Foundation

/// 一组可取消工作的句柄容器。
public final class DYCancellable: @unchecked Sendable {
    private let lock = NSLock()
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var disposed = false

public init() {}

public var isDisposed: Bool {
        lock.lock(); defer { lock.unlock() }
        return disposed
    }

public var count: Int {
        lock.lock(); defer { lock.unlock() }
        return tasks.count
    }

    /// 挂一个任务；若容器已 dispose，任务会被立刻取消并返回 false。
    @discardableResult
public func attach(_ task: Task<Void, Never>) -> Bool {
        let id = UUID()
        lock.lock()
        if disposed {
            lock.unlock()
            task.cancel()
            return false
        }
        tasks[id] = task
        lock.unlock()

        Task { [weak self] in
            _ = await task.value
            self?.detach(id)
        }
        return true
    }

    /// 起一个任务并挂上（调用方不用再管 Task 字段）。
    @discardableResult
public func run(_ body: @escaping @Sendable () async -> Void) -> Bool {
        attach(Task(operation: body))
    }

    private func detach(_ id: UUID) {
        lock.lock()
        tasks[id] = nil
        lock.unlock()
    }

    /// 取消当前全部任务，但**不**进入 disposed：句柄可继续用。
    /// 视图里「换参数就重起任务」的语义靠它 —— dispose 是终态，重起会一律被拒。
public func cancelAll() {
        lock.lock()
        let all = tasks
        tasks.removeAll()
        lock.unlock()
        for (_, task) in all { task.cancel() }
    }

    /// 取消全部并进入 disposed：之后 attach 一律立刻取消。可重复调用。
public func dispose() {
        lock.lock()
        disposed = true
        let all = tasks
        tasks.removeAll()
        lock.unlock()
        for (_, task) in all { task.cancel() }
    }
}
