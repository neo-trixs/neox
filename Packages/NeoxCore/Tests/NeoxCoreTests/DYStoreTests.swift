import Foundation
import Testing
@testable import NeoxCore

/// DYStore 的单写者 / 事务 / 广播语义。
///
/// 只断言**可观察行为**：读得回、同 key 多写只留最后一次、一次提交只广播一次、
/// remove 之后读不到。落盘形态（UserDefaults 还是文件）是它自己的事，测试不绑实现。
///
/// 两条从 XCTest 换过来时踩到的坑（都写进代码里了，不要再踩）：
///   1) Swift Testing 默认**并行**跑用例，XCTest 是串行 —— 共用一个 key 会互相 wipe，
///      表现为「刚写完就读不到」。这里每个用例用自己的 key，并且整组 `.serialized`。
///   2) 广播是异步投递的，断言前要等一小会儿（settle），否则读到 0 是时序问题不是缺陷。
@Suite(.serialized)
struct DYStoreSuite {
    private let key = "neox.tests.store.\(UUID().uuidString)"

    /// 同一事务里对同一 key 写两次：只留最后一次，且只广播一次。
    @Test func transactionKeepsLastWriteAndPostsOnce() async throws {
        let counter = PostCounter()
        let token = NotificationCenter.default.addObserver(
            forName: DYStore.changedNotification(key), object: nil, queue: nil
        ) { _ in counter.bump() }
        defer { NotificationCenter.default.removeObserver(token) }

        DYStore.shared.transaction {
            $0.write("first", key: key)
            $0.write("last", key: key)
        }
        try await counter.settle()

        #expect(DYStore.shared.load(key, as: String.self) == "last")
        #expect(counter.posts == 1, "一个 key 一次提交只广播一次")
    }

    /// 事务里的 remove 生效：读不到，且旧值不会在下一个事务里复活。
    @Test func removeInsideTransactionClearsValue() {
        DYStore.shared.save("stale", key: key)
        DYStore.shared.flush()
        #expect(DYStore.shared.load(key, as: String.self) == "stale", "前置：先要有值")

        DYStore.shared.transaction { $0.remove(key: key) }
        DYStore.shared.flush()
        #expect(DYStore.shared.load(key, as: String.self) == nil)

        // 再来一次写入也必须干净覆盖，不带上一条的残留
        DYStore.shared.save("fresh", key: key)
        DYStore.shared.flush()
        #expect(DYStore.shared.load(key, as: String.self) == "fresh")
    }

    /// 空事务不落盘、不广播（避免「什么都没改也刷一次」）。
    @Test func emptyTransactionDoesNotPost() async throws {
        let counter = PostCounter()
        let token = NotificationCenter.default.addObserver(
            forName: DYStore.changedNotification(key), object: nil, queue: nil
        ) { _ in counter.bump() }
        defer { NotificationCenter.default.removeObserver(token) }

        DYStore.shared.transaction { _ in }
        try await counter.settle()

        #expect(counter.posts == 0, "空事务不许广播")
    }

    /// Codable 往返：结构体进出不丢字段。
    @Test func codableRoundTrip() {
        struct Sample: Codable, Equatable {
            var name: String
            var count: Int
            var flags: [String: Bool]
        }
        let value = Sample(name: "neox", count: 7, flags: ["a": true, "b": false])
        DYStore.shared.save(value, key: key)
        DYStore.shared.flush()
        #expect(DYStore.shared.load(key, as: Sample.self) == value)
    }

    /// 文件型条目（浏览记录这类大块数据）也能往返。
    /// 注意：文件落盘也排在同一条写队列上，验之前必须 flush —— 这是 DYStore 的契约，不是测试的将就。
    @Test func fileRoundTrip() {
        let name = "neox-tests-file.json"
        let payload = [1, 2, 3]
        DYStore.shared.saveFile(payload, name: name, area: .caches)
        DYStore.shared.flush()
        #expect(DYStore.shared.loadFile(name, area: .caches, as: [Int].self) == payload)
        #expect(DYStore.shared.loadText(name, area: .caches) == "[1,2,3]")
    }
}

/// 广播计数：通知在别的队列上到，用锁守住读。
private final class PostCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    var posts: Int {
        lock.lock(); defer { lock.unlock() }
        return count
    }

    func bump() {
        lock.lock(); count += 1; lock.unlock()
    }

    /// 广播是异步投递的：等一小会儿再断言条数（多投一次就会读到 2，判据不变）。
    func settle() async throws {
        try await Task.sleep(nanoseconds: 150_000_000)
    }
}
