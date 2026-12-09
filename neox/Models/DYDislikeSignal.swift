//
//  DYDislikeSignal.swift
//  「不感兴趣」的一次信号（纯数据，只依赖 Foundation）。
//
//  放在 Models/ 而不是视图文件旁：领域模型不许住视图层（判据 test_layer_boundary）。
//

import Foundation

struct DYDislikeSignal: Codable, Equatable {
    var videoID: String
    /// 作者标识（secUid 优先，退回 uid）
    var authorID: String
    var authorName: String
    /// 归一化后的话题标签
    var hashtags: [String]
    var at: Date
}
