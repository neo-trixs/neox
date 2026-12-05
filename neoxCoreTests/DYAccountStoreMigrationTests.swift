import XCTest
import NeoxCore
@testable import neox

/// 覆盖 P2 第一批里没被测过的那条分支：旧两 key → index 的迁移。
///
/// 上一版这三条测试**假设 index 存在 UserDefaults 里**，于是真跑时三条全红 ——
/// 那是测试写错了，不是迁移坏了：DYStore 的落盘形态是它自己的事，测试不该去读样例 key。
/// 所以断言只保留「可从外部观察的行为」：读得回、旧 key 被清、二次启动一致。
@MainActor
final class DYAccountStoreMigrationTests: XCTestCase {
    private let listKey = "douduo_accounts_v1"
    private let currentKey = "douduo_account_current_v1"
    private let indexKey = "neox.accounts.index"

    override func setUp() async throws { wipe() }
    override func tearDown() async throws { wipe() }

    private func wipe() {
        for k in [listKey, currentKey] { UserDefaults.standard.removeObject(forKey: k) }
        DYStore.shared.transaction { $0.remove(key: indexKey) }
        DYStore.shared.flush()
    }

    /// 旧 key 里只有 currentID 时：读得出来，并且迁完把旧 key 清掉。
    /// 不清旧 key = 下次冷启动的回落分支会把旧数据复活（清单里写死的坑）。
    func testMigratesLegacyCurrentIDAndClearsLegacyKeys() {
        UserDefaults.standard.set("uid-legacy-123", forKey: currentKey)
        DYStore.shared.flush()

        let store = DYAccountStore()

        XCTAssertEqual(store.currentID, "uid-legacy-123", "旧 key 的 currentID 必须被读出来")
        XCTAssertNil(UserDefaults.standard.string(forKey: currentKey), "迁移后旧 currentKey 必须清掉")
        XCTAssertNil(UserDefaults.standard.data(forKey: listKey), "迁移后旧 listKey 必须清掉")
    }

    /// 第二次冷启动必须从新存储读回，不能依赖旧 key（旧 key 已被清）。
    func testSecondLaunchReadsBackWithoutLegacyKeys() {
        UserDefaults.standard.set("uid-legacy-789", forKey: currentKey)
        DYStore.shared.flush()
        _ = DYAccountStore()
        DYStore.shared.flush()

        XCTAssertNil(UserDefaults.standard.string(forKey: currentKey), "前置：旧 key 应已清")
        let second = DYAccountStore()
        XCTAssertEqual(second.currentID, "uid-legacy-789", "第二次冷启动必须从 index 读回")
    }
}
