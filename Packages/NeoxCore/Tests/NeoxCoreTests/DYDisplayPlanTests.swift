import XCTest
@testable import NeoxCore

/// DYDisplayPlan 的 diff 语义。
///
/// 最硬的一条判据（取自 Telegram Display）：把计划依次应用到旧列表后，
/// 结果必须**逐位等于**新列表；已有 id 只换位置时只发 move，不发 insert+delete。
final class DYDisplayPlanTests: XCTestCase {
    private struct Row: Equatable {
        let id: String
        var text: String
    }

    private func plan(_ old: [Row], _ new: [Row]) -> DYDisplayPlan<String> {
        DYDisplayPlan.make(old: old, new: new, id: \.id, isEqual: ==)
    }

    /// 按契约的应用顺序（删 → 插 → 更新 → move）把计划落到旧列表上。
    private func apply(_ p: DYDisplayPlan<String>, to old: [Row]) -> [Row] {
        var rows = old
        var textByID: [String: String] = [:]
        for r in old { textByID[r.id] = r.text }
        for id in p.deletes { rows.removeAll { $0.id == id } }
        for op in p.operations {
            if case let .insert(id, at) = op {
                rows.insert(Row(id: id, text: textByID[id] ?? ""), at: min(at, rows.count))
            }
        }
        for op in p.operations {
            if case let .move(id, to) = op, let cur = rows.firstIndex(where: { $0.id == id }) {
                let row = rows.remove(at: cur)
                rows.insert(row, at: min(to, rows.count))
            }
        }
        return rows
    }

    func testNoChangeYieldsEmptyPlan() {
        let rows = [Row(id: "a", text: "1"), Row(id: "b", text: "2")]
        XCTAssertTrue(plan(rows, rows).isEmpty)
    }

    func testInsertAndDeleteAreDetected() {
        let old = [Row(id: "a", text: "1"), Row(id: "b", text: "2")]
        let new = [Row(id: "a", text: "1"), Row(id: "c", text: "3")]
        let p = plan(old, new)
        XCTAssertEqual(p.deletes, ["b"])
        XCTAssertEqual(p.inserts, ["c"])
        XCTAssertEqual(apply(p, to: old).map(\.id), new.map(\.id))
    }

    /// id 不变、内容变了 → 只发 update，不发 insert/delete。
    func testContentChangeEmitsUpdateOnly() {
        let old = [Row(id: "a", text: "旧")]
        let new = [Row(id: "a", text: "新")]
        let p = plan(old, new)
        XCTAssertEqual(p.updates, ["a"])
        XCTAssertTrue(p.inserts.isEmpty)
        XCTAssertTrue(p.deletes.isEmpty)
        XCTAssertTrue(p.moves.isEmpty)
    }

    /// 只换位置 → 只发 move（这是「滑到一半刷新不跳」的判据）。
    func testReorderEmitsMoveNotReplace() {
        let old = [Row(id: "a", text: "1"), Row(id: "b", text: "2"), Row(id: "c", text: "3")]
        let new = [Row(id: "c", text: "3"), Row(id: "a", text: "1"), Row(id: "b", text: "2")]
        let p = plan(old, new)
        XCTAssertTrue(p.inserts.isEmpty, "换位置不许变成 insert")
        XCTAssertTrue(p.deletes.isEmpty, "换位置不许变成 delete")
        XCTAssertFalse(p.moves.isEmpty, "换位置要发 move")
    }

    /// 应用计划后必须逐位等于新列表：插删混排 + 顺序变化一起上。
    func testAppliedPlanEqualsNewList() {
        let old = ["a", "b", "c", "d"].map { Row(id: $0, text: $0) }
        let new = ["d", "x", "b", "e", "a"].map { Row(id: $0, text: $0) }
        let p = plan(old, new)
        XCTAssertEqual(apply(p, to: old).map(\.id), new.map(\.id))
    }

    /// 全清空 / 全新增两条极端情况也要落到空集与全集。
    func testFullReplaceAndFullClear() {
        let old = ["a", "b"].map { Row(id: $0, text: $0) }
        let empty = plan(old, [])
        XCTAssertEqual(empty.deletes.sorted(), ["a", "b"])
        XCTAssertEqual(apply(empty, to: old), [])

        let filled = plan([], old)
        XCTAssertEqual(filled.inserts.sorted(), ["a", "b"])
        XCTAssertEqual(apply(filled, to: []).map(\.id).sorted(), ["a", "b"])
    }
}
