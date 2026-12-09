//
//  DYSourceModels.swift
//  数据源与网络路由的配置（纯数据）。视图与存储设施都不定义模型。
//

import Foundation
import NeoxCore

/// 单个数据源的用户配置：是否启用、优先用哪套身份
struct DYSourcePreference: Codable, Equatable {
    var enabled: Bool = true
    /// 优先匿名取（口令式内容才需要账号）
    var preferAnonymous: Bool = true
}

/// 代理池的用户配置
struct DYProxyConfig: Codable, Equatable {
    var allowProxy: Bool = false
    /// 用户手动改过的端点（覆盖内置清单）
    var endpoints: [DYProxyEndpoint] = []
}
