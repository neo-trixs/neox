//
//  DYRemoteSource.swift
//  用户自己加的「外部信息源」：一个 URL + 一个名字。
//
//  为什么是 URL 而不是代码：能装进 App 的源不该是可执行脚本（那是插件系统的事），
//  而是**一份 JSON 列表**。这样：
//   · 用户能自己填（比如某个 GitHub 项目的 releases JSON、某个开放目录的 API）；
//   · 加源不需要重新打包；
//   · 判据 probe_sources.py 能用同一套规则去实测它到底能不能取到数据。
//
//  契约见 DYRemoteSourceStore.fetch：数组 / results / items 三种外壳都认，
//  每条里认 title / url / cover / summary / kind / date 这几个常见字段。
//  自己都不符合契约的 URL，会在「测试」那一步被判死，不会进列表。
//

import Foundation

struct DYRemoteSource: Codable, Equatable, Identifiable {
    var id: String
    var name: String
    var url: String
    /// 该源默认归到哪一类（条目自己带 kind 时以条目为准）
    var kindHint: String
    /// 内置源（不可删）
    var builtin: Bool = false
    /// 安装时固定的内容哈希（对应 DYSourceManifest.sha256）：
    /// 源内容被悄悄换掉时，哈希对不上就能发现 —— 参考 iDuanJu 的"脚本固定 SHA-256"。
    var contentHash: String?

    /// 这个源对应的清单（参考 iDuanJu：一个源 = 一份声明）
    var manifest: DYSourceManifest {
        let host = URL(string: url)?.host ?? ""
        return DYSourceManifest(id: id, name: name,
                                kind: DYSourceKind(rawValue: kindHint) ?? .text,
                                domains: host.isEmpty ? [] : [host],
                                feedURL: url, playURL: nil,
                                sha256: contentHash, signature: nil, license: nil)
    }
}
