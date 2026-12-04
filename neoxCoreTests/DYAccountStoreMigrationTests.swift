import XCTest
@testable import neox

/// 覆盖 P2 第一批里**没有被任何测试碰过**的那条分支：旧两 key → index 的迁移。
/// 不构造 DYSavedAccount（形状不该被测试绑死），只用 currentID 触发迁移路径：
/// persist() 的条件是 `!accounts.isEmpty || currentID != nil`，所以一个 currentID 就够。
@MainActor
final class DYAccountStoreMigrationTests: XCTestCase {
    private let listKey = "douduo_accounts_v1"
    private let currentKey = "douduo_account_current_v1"
    private let indexKey = "neox.accounts.index"

    override func setUp() async throws {
        for k in [listKey, currentKey, indexKey] {
            UserDefaults.standard.removeObject(forKey: k)
        }
    }

    override func tearDown() async throws {
        for k in [listKey, currentKey, indexKey] {
            UserDefaults.standard.removeObject(forKey: k)
        }
    }

    /// 旧 key 里只有 currentID 时：读得出来，并且迁完就把旧 key 清掉。
    /// 不清旧 key = 下次冷启动的回落分支会把旧数据复活（这是清单里写死的坑）。
    func testMigratesLegacyCurrentIDAndClearsLegacyKeys() {
        UserDefaults.standard.set("uid-legacy-123", forKey: currentKey)

        let store = DYAccountStore()

        XCTAssertEqual(store.currentID, "uid-legacy-123", "旧 key 的 currentID 必须被读出来")
        XCTAssertNil(UserDefaults.standard.string(forKey: currentKey), "迁移后旧 currentKey 必须清掉")
        XCTAssertNil(UserDefaults.standard.data(forKey: listKey), "迁移后旧 listKey 必须清掉")
    }

    /// 迁完之后 index 必须真的写进去了（否则「清了旧 key 又没写新 key」= 数据全丢）。
    func testMigrationWritesIndex() {
        UserDefaults.standard.set("uid-legacy-456", forKey: currentKey)

        _ = DYAccountStore()

        let raw = UserDefaults.standard.data(forKey: indexKey) ?? Data()
        let text = String(decoding: raw, as: UTF8.self)
        XCTAssertFalse(text.isEmpty, "index 必须有内容 —— 清旧 key 前必须先落新 key")
        XCTAssertTrue(text.contains("uid-legacy-456"), "index 里要能找回 currentID")
    }

    /// 冷启动两次不许丢：第二次构造读的是 index，不是回落分支。
    func testSecondLaunchReadsIndexNotLegacyFallback() {
        UserDefaults.standard.set("uid-legacy-789", forKey: currentKey)
        _ = DYAccountStore()

        let second = DYAccountStore()
        XCTAssertEqual(second.currentID, "uid-legacy-789", "第二次冷启动必须从 index 读回")
    }
}
