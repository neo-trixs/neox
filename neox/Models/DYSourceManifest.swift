//
//  DYSourceManifest.swift
//  源协议：一个源要在 App 里「存在」，必须先过一份清单。
//
//  这三份参考实现（小果影视 guoapp / i短剧 iDuanJu / one-api）交集其实是同一件事：
//   **源是可插拔的，但插进来之前必须自己声明清楚边界，并由宿主校验。**
//    · guoapp：站源以模块形式安装，「我的 › 模块」里装卸；发现页按站源切换。
//    · iDuanJu：单文件 JS 插件 + manifest，**只能访问 manifest 声明的域名**，
//      脚本固定 SHA-256，可选 Ed25519 签名；App 是空壳，导入什么才出现什么板块。
//    · one-api：把很多渠道收敛成一套接口，密钥/额度/故障转移集中管。
//
//  我们取的交集（也正好对上 neox 现在缺的部分）：
//    1. 声明式清单：id / 名称 / 类型 / 允许的域名 / 取数入口；
//    2. 内容固定：脚本或 JSON 有 sha256，换内容就换哈希（防悄悄改源）；
//    3. 域名白名单：源只能碰自己声明的域（不越界）；
//    4. 无源无板块：没有装任何源，界面上就不该出现对应的分区。
//
//  判据：scripts/test_source_protocol.py
//

import Foundation

enum DYSourceKind: String, Codable, CaseIterable {
    case video      // 视频流（抖音 / B 站）
    case shortdrama // 短剧
    case audio      // 音频
    case text       // 图文
    case live       // 直播
}

struct DYSourceManifest: Codable, Equatable {
    var id: String
    var name: String
    var kind: DYSourceKind
    /// 这个源允许访问的域名（host 精确匹配；子域要在 manifest 里写清）
    var domains: [String]
    /// 取数入口（JSON 列表地址）与可选的分集/播放入口
    var feedURL: String?
    var playURL: String?
    /// 内容哈希：换内容就换哈希，宿主据此拒绝"悄悄换掉"的源
    var sha256: String?
    /// 可选作者签名（Ed25519，参考 iDuanJu 的做法；我们只存与校验长度）
    var signature: String?
    var license: String?

    /// 一个源能不能装：四件事缺一不可。
    func validate() -> [String] {
        var problems: [String] = []
        if id.isEmpty { problems.append("缺 id") }
        if name.isEmpty { problems.append("缺名称") }
        if domains.isEmpty { problems.append("没有声明任何域名：源不许随便联网") }
        for domain in domains where domain.contains("/") || domain.contains(" ") {
            problems.append("域名写错了：\(domain)（只要 host，不要路径/空格）")
        }
        if let sha = sha256, sha.count != 64 {
            problems.append("sha256 长度不是 64（现在 \(sha.count)）")
        }
        if let sig = signature, sig.isEmpty {
            problems.append("签名给了空串：要么不写，要么写全")
        }
        if let url = feedURL, !url.hasPrefix("https://") {
            problems.append("取数入口必须是 https")
        }
        return problems
    }

    /// 请求前检查：这个 URL 的 host 在不在白名单里（子域按后缀匹配）。
    func allows(_ url: String) -> Bool {
        guard let host = URL(string: url)?.host?.lowercased() else { return false }
        return domains.contains { domain in
            let d = domain.lowercased()
            return host == d || host.hasSuffix("." + d)
        }
    }
}
