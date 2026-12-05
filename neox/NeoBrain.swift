//
//  NeoBrain.swift
//  DouDuo
//
//  Neo 作为核心大脑：把「存（DYStore）/ 算（DYRecommendEngine）/ 更新列表（DYDisplayPlan）/
//  收尾（DYCancellable）」收成一个**可注入的大脑**，而不是四个散落的单例各自被视图直取。
//
//  为什么这样切：单例被视图直取 → 测试要清全局、换源要改一片调用点、生命周期无人负责。
//  Telegram 的做法是 AccountContext 注入；neox 用 @Environment 键，默认给 shared 实现，
//  测试/预览可塞假大脑（零全局状态改动）。
//

import Foundation
import SwiftUI
import NeoxCore

/// 核心大脑接口：视图只认这四个动作，不认具体引擎。
@MainActor
protocol NeoBrain {
    /// 兴趣权重（只读快照，供调试面板与冷启动补位）
    var profile: DYInterestProfile { get }
    /// 当前选中标签
    var selectedTopic: String? { get set }

    /// 熔炼信号
    func absorbSearch(_ query: String)
    func absorbPick(_ title: String)
    func absorbBrowse(_ item: DYMediaItem, completion: Double, liked: Bool)

    /// 出结果：标签条 + 排序后的融合流
    func tabs(seed: [String]) -> [DYTopicTab]
    func rank(_ items: [DYMediaItem]) -> [DYMediaItem]

    /// 列表更新计划（Telegram Display 的判据：顺序变化只发 move）
    func plan(from old: [DYMediaItem], to new: [DYMediaItem]) -> DYDisplayPlan<String>

    /// 生命周期：谁拿大脑，谁负责在消失时收尾
    var cancels: DYCancellable { get }
}

/// 默认实现：组合四个已落地的核心件，不新增逻辑。
@MainActor
final class NeoDefaultBrain: NeoBrain {
    static let shared = NeoDefaultBrain()

    private let engine: DYRecommendEngine
    let cancels: DYCancellable

    init(engine: DYRecommendEngine = .shared, cancels: DYCancellable = DYCancellable()) {
        self.engine = engine
        self.cancels = cancels
    }

    var profile: DYInterestProfile { engine.profile }
    var selectedTopic: String? {
        get { engine.selected }
        set { engine.selected = newValue }
    }

    func absorbSearch(_ query: String) { engine.absorbSearch(query) }
    func absorbPick(_ title: String) { engine.absorbPick(title) }
    func absorbBrowse(_ item: DYMediaItem, completion: Double, liked: Bool) {
        engine.absorbBrowse(item, completion: completion, liked: liked)
    }

    func tabs(seed: [String]) -> [DYTopicTab] { engine.rankedTabs(seed: seed) }

    func rank(_ items: [DYMediaItem]) -> [DYMediaItem] {
        let topic = selectedTopic.flatMap { sel in tabs(seed: []).first { $0.id == sel } }
        return engine.rank(items, topic: topic)
    }

    func plan(from old: [DYMediaItem], to new: [DYMediaItem]) -> DYDisplayPlan<String> {
        DYDisplayPlan.make(old: old, new: new, id: \.id, isEqual: { $0 == $1 })
    }
}

// MARK: - 注入

private struct NeoBrainKey: EnvironmentKey {
    @MainActor static let defaultValue: NeoBrain = NeoDefaultBrain.shared
}

extension EnvironmentValues {
    /// 视图一律用 `@Environment(\.neoBrain)`，不要直接碰 DYRecommendEngine.shared。
    var neoBrain: NeoBrain {
        get { self[NeoBrainKey.self] }
        set { self[NeoBrainKey.self] = newValue }
    }
}
