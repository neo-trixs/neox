//
//  DYSourceModels.swift
//  数据源与网络路由的配置（纯数据）。视图与存储设施都不定义模型。
//

import Foundation
import NeoxCore     // DYProxyEndpoint 在这里（判据 test_module_imports.py 会核对）

// DYSourcePreference 已搬到 Models/DYSourcePreferenceStore.swift（和它的读写口在一起）

/// 代理池的用户配置
struct DYProxyConfig: Codable, Equatable {
    var allowProxy: Bool = false
    /// 用户手动改过的端点（覆盖内置清单）
    var endpoints: [DYProxyEndpoint] = []
}
