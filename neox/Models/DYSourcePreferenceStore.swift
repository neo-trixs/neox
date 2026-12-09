//
//  DYSourcePreferenceStore.swift
//  数据源偏好（开 / 关、匿名 / 账号）的唯一读写口。
//
//  为什么从视图文件里搬出来：这个 store 是**非 UI 的事实**——
//  DYMediaStore.load() 要靠它决定"关掉的源不许出数据"。
//  它原来住在 DYSourceCenterScreen.swift 里，于是任何不链接 SwiftUI 的判据/夹具
//  一用到"关掉就真的不出数据"就编不过（test_hashtags 就是这样红的）。
//  放在 Models/ 下：只依赖 Foundation，谁都能用。
//

import Foundation

/// 单个数据源的用户配置：是否启用、优先用哪套身份。
/// 跟 store 放在一起：这是"开关"这一件事的两半，分开就会出现"定义了没人读"。
struct DYSourcePreference: Codable, Equatable {
    var enabled: Bool = true
    /// 优先匿名取（口令式内容才需要账号）
    var preferAnonymous: Bool = true
}

enum DYSourcePreferenceStore {
    private static let prefix = "neox.sources.pref."

    static func load(_ id: String) -> DYSourcePreference {
        guard let data = UserDefaults.standard.data(forKey: prefix + id),
              let pref = try? JSONDecoder().decode(DYSourcePreference.self, from: data) else {
            return DYSourcePreference()
        }
        return pref
    }

    /// 这个源是否开启（默认开 —— 新装的源不该默认被关掉）。
    /// 这是「关掉的数据源必须真的不出数据」的唯一判据入口：DYMediaStore.load() 用它过滤。
    static func isEnabled(_ id: String) -> Bool {
        load(id).enabled
    }

    static func save(_ pref: DYSourcePreference, for id: String) {
        if let data = try? JSONEncoder().encode(pref) {
            UserDefaults.standard.set(data, forKey: prefix + id)
        }
    }
}
