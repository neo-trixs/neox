//
//  DYDisplayPlan.swift
//  DouDuo
//
//  取自 Telegram iOS 的 Display（submodules/Display）：列表更新不是「整表重来」，
//  而是先算一份 **insert / delete / update / move 计划**，UI 只应用计划。
//
//  为什么 neox 需要：DYFeedPager 是 UIKit 偏移驱动的分页容器，换一批数据时走的是
//  「先清空再铺满」——滑到一半刷新会整列跳动、播放器全部重建、缓存下载作废。
//  Telegram 的判据是：**已有 id 的顺序变化只发 move，不发明 insert+delete**。
//
//  只依赖 Foundation + 标准库；不 import SwiftUI/UIKit，方便在 CI 的非 UI target 里编。
//

import Foundation

/// 一份列表更新计划（幂等的纯函数产物）。
public struct DYDisplayPlan<ID: Hashable> {
    public enum Operation: Equatable {
        case delete(ID)
        /// 插到 target 下标（应用顺序：先删、再插、再更新、最后 move）
        case insert(ID, at: Int)
        case update(ID)
        /// 把 id 移到 target 下标
        case move(ID, to: Int)
    }

public let operations: [Operation]

public var isEmpty: Bool { operations.isEmpty }
public var deletes: [ID] { operations.compactMap { if case let .delete(id) = $0 { return id } else { return nil } } }
public var inserts: [ID] { operations.compactMap { if case let .insert(id, _) = $0 { return id } else { return nil } } }
public var updates: [ID] { operations.compactMap { if case let .update(id) = $0 { return id } else { return nil } } }
public var moves: [(ID, Int)] { operations.compactMap { if case let .move(id, to) = $0 { return (id, to) } else { return nil } } }

    /// 算计划。`isEqual` 只比较「同一 id 的内容有没有变」；id 相等但内容变了发 update。
public static func make<Item>(
        old: [Item],
        new: [Item],
        id: (Item) -> ID,
        isEqual: (Item, Item) -> Bool
    ) -> DYDisplayPlan<ID> {
        let oldIDs = old.map(id)
        let newIDs = new.map(id)
        let oldSet = Set(oldIDs)
        let newSet = Set(newIDs)

        var ops: [Operation] = []
        // 1) 删：旧有新无
        for oid in oldIDs where !newSet.contains(oid) { ops.append(.delete(oid)) }

        // 2) 插：新有旧无（按新列表顺序，带目标下标）
        for (index, nid) in newIDs.enumerated() where !oldSet.contains(nid) {
            ops.append(.insert(nid, at: index))
        }

        // 3) 更新：两边都有但内容变了
        var oldByID: [ID: Item] = [:]
        for item in old { oldByID[id(item)] = item }
        for item in new {
            let nid = id(item)
            if let prev = oldByID[nid], !isEqual(prev, item) { ops.append(.update(nid)) }
        }

        // 4) move：先模拟「删完 + 插完」的工作列表，再逐位对齐到新列表。
        //    必须基于完整列表（含新插入项）算，否则 insert 与 move 的下标会互相错位 ——
        //    判据是「应用这份计划后的顺序必须逐位等于新列表」，见 test_display_plan.py 第 7 组。
        var working = oldIDs.filter { newSet.contains($0) }
        for (index, nid) in newIDs.enumerated() where !oldSet.contains(nid) {
            working.insert(nid, at: min(index, working.count))
        }
        for (targetIndex, nid) in newIDs.enumerated() {
            guard let cur = working.firstIndex(of: nid) else { continue }
            if cur != targetIndex {
                working.remove(at: cur)
                working.insert(nid, at: min(targetIndex, working.count))
                ops.append(.move(nid, to: targetIndex))
            }
        }
        return DYDisplayPlan(operations: ops)
    }
}

public extension DYDisplayPlan where ID: Comparable {
    /// 调试用：一行摘要（日志/门里核对）
public var summary: String {
        "del=\(deletes.count) ins=\(inserts.count) upd=\(updates.count) mov=\(moves.count)"
    }
}
