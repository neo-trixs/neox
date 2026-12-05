import XCTest
@testable import NeoxCore

/// DYStore 的单写者 / 事务 / 广播语义。
///
/// 只断言**可观察行为**：读得回、同 key 多写只留最后一次、一次提交只广播一次、
/// remove 之后读不到。落盘形态（UserDefaults 还是文件）是它自己的事，测试不绑实现。
final class DYStoreTests: XCTestCase {
    private let key = "neox.tests.store"

    override func setUp() {
        super.setUp()
        DYStore.shared.transaction { $0.remove(key: key) }
        DYStore.shared.flush()
    }

    override func tearDown() {
        DYStore.shared.transaction { $0.remove(key: key) }
        DYStore.shared.flush()
        super.tearDown()
    }

    /// 同一事务里对同一 key 写两次：只留最后一次，且只广播一次。
    func testTransactionKeepsLastWriteAndPostsOnce() {
        let changed = expectation(description: "changed")
        changed.assertForOverFulfill = true   // 广播两次会让这条测试红（判据：一次提交一次广播）
        var posts = 0
        let token = NotificationCenter.default.addObserver(
            forName: DYStore.changedNotification(key), object: nil, queue: nil
        ) { _ in
            posts += 1
            changed.fulfill()
        }
        defer { NotificationCenter.default.removeObserver(token) }

        DYStore.shared.transaction {
            $0.write("first", key: key)
            $0.write("last", key: key)
        }

        wait(for: [changed], timeout: 3)
        XCTAssertEqual(DYStore.shared.load(key, as: String.self), "last")
        XCTAssertEqual(posts, 1, "一个 key 一次提交只广播一次")
    }

    /// 事务里的 remove 生效：读不到，且旧值不会在下一个事务里复活。
    func testRemoveInsideTransactionClearsValue() {
        DYStore.shared.save("stale", key: key)
        DYStore.shared.flush()
        XCTAssertEqual(DYStore.shared.load(key, as: String.self), "stale", "前置：先要有值")

        DYStore.shared.transaction { $0.remove(key: key) }
        DYStore.shared.flush()
        XCTAssertNil(DYStore.shared.load(key, as: String.self))

        // 再来一次写入也必须干净覆盖，不带上一条的残留
        DYStore.shared.save("fresh", key: key)
        DYStore.shared.flush()
        XCTAssertEqual(DYStore.shared.load(key, as: String.self), "fresh")
    }

    /// 空事务不落盘、不广播（避免「什么都没改也刷一次」）。
    func testEmptyTransactionDoesNotPost() {
        let inverted = expectation(description: "不该有广播")
        inverted.isInverted = true
        let token = NotificationCenter.default.addObserver(
            forName: DYStore.changedNotification(key), object: nil, queue: nil
        ) { _ in inverted.fulfill() }
        defer { NotificationCenter.default.removeObserver(token) }

        DYStore.shared.transaction { _ in }
        wait(for: [inverted], timeout: 0.5)
    }

    /// Codable 往返：结构体进出不丢字段。
    func testCodableRoundTrip() {
        struct Sample: Codable, Equatable {
            var name: String
            var count: Int
            var flags: [String: Bool]
        }
        let value = Sample(name: "neox", count: 7, flags: ["a": true, "b": false])
        DYStore.shared.save(value, key: key)
        DYStore.shared.flush()
        XCTAssertEqual(DYStore.shared.load(key, as: Sample.self), value)
    }

    /// 文件型条目（浏览记录这类大块数据）也能往返。
    /// 注意：文件落盘也排在同一条写队列上，验之前必须 flush —— 这是 DYStore 的契约，不是测试的将就。
    func testFileRoundTrip() {
        let name = "neox-tests-file.json"
        let payload = [1, 2, 3]
        DYStore.shared.saveFile(payload, name: name, area: .caches)
        DYStore.shared.flush()
        XCTAssertEqual(DYStore.shared.loadFile(name, area: .caches, as: [Int].self), payload)
        XCTAssertEqual(DYStore.shared.loadText(name, area: .caches), "[1,2,3]")
    }
}
