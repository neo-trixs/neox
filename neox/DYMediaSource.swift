//
//  DYMediaSource.swift
//  DouDuo
//
//  Neo 媒体源（2026-12）：把 guoapp 站源模块（manifest.json + main.js）
//  提取成一份**纯数据 JSON**，App 侧只负责读与展示，不在设备上跑 JS。
//
//  为什么不在 iOS 里跑模块 JS：guoapp 的站源用 goja（Go）跑，宿主 API 面
//  （host.fetch / parseHtml / prepareWebMedia / 登录态…）是一整套；在 JavaScriptCore
//  里重放这一面等于重写半个宿主，且各站风控一改就要跟着改。提取成数据后：
//  - App 只依赖一份 JSON 契约（本文件），换源只换 JSON；
//  - 抓取/解析跑在 scripts/extract_guoapp_sources.mjs（Node），可在 Mac / CI 上跑；
//  - 四分类（图/文/视频/音频）由提取器映射，App 侧零业务判断。
//
//  数据落点（优先级从高到低）：
//  1. Documents/media_feed.json（用户/调试可覆盖，不参与签名）
//  2. Bundle 内置 media_feed.json（随包发布）
//

import Foundation
import SwiftUI

/// 条目类型：图 / 文 / 视频 / 音频（瓜果标签下的四个分类）。
enum DYMediaKind: String, Codable, CaseIterable, Identifiable {
    case image
    case text
    case video
    case audio

    var id: String { rawValue }

    var title: String {
        switch self {
        case .image: "图"
        case .text: "文"
        case .video: "视频"
        case .audio: "音频"
        }
    }

    var symbol: String {
        switch self {
        case .image: "photo.on.rectangle"
        case .text: "doc.text"
        case .video: "play.rectangle"
        case .audio: "waveform"
        }
    }
}

/// 一条媒体条目。字段刻意留宽：不同站源能给的字段差异很大，缺省即不展示。
struct DYMediaItem: Identifiable, Codable, Hashable {
    let id: String
    let kind: DYMediaKind
    let title: String
    var summary: String?
    var cover: String?
    /// 视频 / 音频的播放地址（http(s) 或 m3u8）。
    var mediaURL: String?
    /// 详情页 / 原站地址。
    var pageURL: String?
    var sourceID: String
    var sourceName: String
    var tags: [String] = []
    var publishDate: String?
    var durationText: String?
    var scoreText: String?
}

/// 一个站源（guoapp 的一个模块仓库，或 Neo 登记表里的一个合规目录）。
struct DYMediaSource: Identifiable, Codable, Hashable {
    let id: String
    let name: String
    var baseURL: String?
    var adult: Bool = false
    var capabilities: [String] = []
    /// 许可标识（Neo 登记表原样带过来，如 public-domain / per-file-cc / platform-terms）。
    /// 可选：老产物没有这几个键也要能解（合成 Codable 不吃默认值，所以必须显式 Optional）。
    var license: String? = nil
    /// 接口/文档地址（登记表的 doc 字段）
    var doc: String? = nil
    /// 登记来源：neo-registry / guoapp …
    var category: String? = nil
    /// 是否需要 API key（登记表 requires_key）
    var requiresKey: Bool? = nil
    var priority: Int? = nil
}

/// 整份媒体源数据。
struct DYMediaFeed: Codable {
    var version: Int = 1
    var generatedAt: String?
    var sources: [DYMediaSource] = []
    var items: [DYMediaItem] = []

    func items(kind: DYMediaKind, source: String?, query: String) -> [DYMediaItem] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return items.filter { item in
            guard item.kind == kind else { return false }
            if let source, item.sourceID != source { return false }
            guard !q.isEmpty else { return true }
            let hay = ([item.title, item.summary ?? "", item.sourceName] + item.tags).joined(separator: " ").lowercased()
            return hay.contains(q)
        }
    }
}

/// 哪些源现在真的能用。
///
/// 这一层是**实测结论**，不是猜的：装到真机上的 build 里，除抖音外其它源的数据
/// 加载失败（列表能出来、点进去播不了/拉不到详情）。与其让用户点到坏条目，
/// 不如先只上架验证过的那一个源，其它源保留登记但不下发内容。
///
/// 放回一个源的条件（写在这里，避免“想起来了就加”）：
///   1. `media_feed.json` 里它的条目 mediaURL 能直出（不是网页地址）；
///   2. 真机实测能播/能看，且失败时能给出可读的原因；
///   3. 同时补一条判据，证明它在清单里且契约完整。
///
/// 判据见 scripts/test_source_center.py（DYSourcePolicy.live 必须含抖音，且其余源不参与下发）。
enum DYSourcePolicy {
    /// 小写 sourceID。准入条件只有一个：**实测过能取到真数据**。
    ///  · douyin  —— App 自己的原生链路，不依赖 media_feed.json（真机日志验证）
    ///  · hackernews —— 官方 Firebase JSON 接口，scripts/probe_sources.py 实测取到条目
    ///  · gutendex  —— 古登堡计划公开 JSON（公有领域书籍），实测响应体含 results/title
    ///  · radio-browser —— 公开电台目录，条目的 url_resolved 是能直接播的音频流
    /// 证据在 config/source-probes.json，判据 scripts/test_source_liveness.py 会拒绝没有证据的源。
    static let live: Set<String> = ["douyin", "hackernews", "gutendex", "radio-browser", "bilibili"]

    /// 知道、但还没接通的源（界面上要**说清原因**，而不是让它看起来"点了没反应"）
    static let unwired: [String: String] = [
        "xiaohongshu": "小红书要 x-s/x-t 签名（前端 JS 现算），无签名 web_api 一律 400；"
            + "直接取 explore 页（桌面 UA 200）里 __INITIAL_STATE__.feed.noteIds 是空数组 —— "
            + "内容靠 JS 现拉，静态取不到。所以它现在**不进推荐流**，等接入签名器。",
    ]

    static func isLive(_ sourceID: String) -> Bool {
        live.contains(sourceID.lowercased())
    }

    /// 下架原因（界面上要说清楚，而不是留一片空白）
    static let parkedReason = "其余数据源暂时下架（数据加载失败/未实测），实测通过后再逐个放回"
}

/// 推荐流收哪几家：用户口径是「抖音 / B 站 / 小红书」，且**只推能加载的**。
/// 名单之外的内容（公版书 / 电台 / 资讯）不再进推荐流 —— 它们留在数据源里按需浏览。
enum DYRecommendSources {
    static let allowed: Set<String> = ["douyin", "bilibili", "xiaohongshu"]

    /// 能不能真的播/打开。视频音频必须有直链；图/文必须有原站地址。
    /// 抖音条目例外：它的播放地址是运行时由 bridge 拿的，这里没有 mediaURL 不代表不能播。
    static func isLoadable(_ item: DYMediaItem) -> Bool {
        if item.sourceID.lowercased() == "douyin" { return true }
        switch item.kind {
        case .video, .audio:
            guard let url = item.mediaURL, !url.isEmpty else { return false }
            return url.hasPrefix("http")
        case .image, .text:
            let page = item.pageURL ?? ""
            return page.hasPrefix("http") || (item.cover ?? "").hasPrefix("http")
        }
    }

    static func accepts(_ item: DYMediaItem) -> Bool {
        allowed.contains(item.sourceID.lowercased()) && isLoadable(item)
    }
}

/// 读取媒体源数据（Documents 覆盖包内）。
enum DYMediaStore {
    static let fileName = "media_feed.json"

    static func load() -> DYMediaFeed {
        for (url, isOverride) in [(documentsURL(), true), (bundledURL(), false)] {
            guard let url else { continue }
            do {
                let data = try Data(contentsOf: url)
                var feed = try JSONDecoder().decode(DYMediaFeed.self, from: data)
                // 放行名单只约束**随包下发**的数据（那是我们替用户选的）。
                // Documents 覆盖是显式注入的（QA 夹具 / 用户自己加的源），
                // 它本来就该原样生效 —— 否则"我自己填的源"永远加载不出来。
                let parked = feed.items.filter { !DYSourcePolicy.isLive($0.sourceID) }
                if !isOverride {
                    feed.items = feed.items.filter { DYSourcePolicy.isLive($0.sourceID) }
                }
                // 用户在「数据源」里关掉的源，必须在这里就不出数据。
                // 以前开关只写进偏好、没有任何地方读它 —— 所以"关了还在"。
                let off = feed.items.filter { !DYSourcePreferenceStore.isEnabled($0.sourceID) }
                feed.items = feed.items.filter { DYSourcePreferenceStore.isEnabled($0.sourceID) }
                if !off.isEmpty {
                    DYMangoLog.record("已按偏好关闭 \(Set(off.map(\.sourceID)).sorted()) 共 \(off.count) 条")
                }
                DYMangoLog.record("媒体源加载：\(url.lastPathComponent) 源 \(feed.sources.count) "
                                  + "条目 \(feed.items.count) 已下架 \(parked.count)"
                                  + (isOverride ? "（覆盖注入，按原样生效）" : ""))
                return feed
            } catch {
                DYMangoLog.record("媒体源解析失败 \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        return DYMediaFeed()
    }

    static func documentsURL() -> URL? {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?
            .appendingPathComponent(fileName)
    }

    static func bundledURL() -> URL? {
        Bundle.main.url(forResource: "media_feed", withExtension: "json")
    }
}

/// 媒体源日志（走既有日志通道，拿不到就静默）。
enum DYMangoLog {
    static func record(_ message: String) {
        DYLiveModel.log("MANGO \(message)")
    }
}

/// 瓜果页是否处于前台（用于暂停推荐流播放器等跨页联动）。
private struct DYMangoActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// iOS 16 兼容：不用 `@Entry` 宏，手写 EnvironmentKey。
    var dyMangoActive: Bool {
        get { self[DYMangoActiveKey.self] }
        set { self[DYMangoActiveKey.self] = newValue }
    }
}
