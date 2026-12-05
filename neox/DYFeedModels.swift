// DouDuo：抖音第三方客户端。数据走抖音网页端接口，界面 / 播放全原生。
// - 一个看不见的 WKWebView（电脑版 UA）挂在抖音页面上，只当「签名代理」：在页面里发 XHR，
//   抖音自己的安全 SDK 自动补 a_bogus 等签名，签名算法跟着官方更新走，我们不用逆向。
// - 登录态与「网页版」共用 WKWebsiteDataStore.default()，在网页版登录后原生模式即带账号。
// - 推荐流：GET /aweme/v1/web/tab/feed/（网页首页「推荐」竖屏流，不用精选 module/feed）；
//   播放用 /aweme/v1/play/ 链接（302 到 CDN mp4，不需要 cookie，系统播放器直接播）。
// - 评论：GET /aweme/v1/web/comment/list/。

// MARK: - 数据

import QuartzCore
import SwiftUI
import Combine
import WebKit
import AVFoundation
import PhotosUI
import NeoxCore


/// 点赞/收藏的结果：成功 / 没登录 / 其它失败（带原因）
enum DYActionResult {
    case ok
    case notLoggedIn
    case failed(String)
}

// BEGIN DYDiggEvaluation
struct DYActionResp: Decodable {
    let status: Int
    let statusCode: Int?
    let msg: String?
    var hooked: Bool? = nil
    var verify: String? = nil
    var bdt: Int? = nil
}

enum DYDiggOutcome: Equatable {
    case ok
    case notLoggedIn
    case needsVerify(String)
    case needsRearm(String)
    case failed(String)
}

enum DYDiggEvaluator {
    /// 严格校验点赞回执：拒绝「HTTP 200 空回执 / 缺 status_code」被误判为成功，并识别挂钩缺失 / 风控验证
    static func evaluate(_ r: DYActionResp) -> DYDiggOutcome {
        if r.statusCode == 8 || (r.msg ?? "").contains("未登录") {
            return .notLoggedIn
        }
        if r.status == 200, r.statusCode == 0 {
            return .ok
        }
        if let decision = r.verify?.trimmingCharacters(in: .whitespacesAndNewlines), !decision.isEmpty {
            return .needsVerify(decision)
        }
        if (r.bdt ?? 0) != 0 {
            let reason = r.msg?.isEmpty == false ? r.msg! : "需要完成安全验证，请先在网页版完成验证后重试"
            return .failed(reason)
        }
        if r.hooked == false || r.status == 403 {
            let reason = r.msg?.isEmpty == false ? r.msg! : "HTTP \(r.status)"
            return .needsRearm(reason)
        }
        if let msg = r.msg, !msg.isEmpty {
            return .failed(msg)
        }
        if r.status == 200 && r.statusCode == nil {
            return .failed("抖音返回空响应，点赞未确认生效")
        }
        return .failed("HTTP \(r.status) / code \(r.statusCode ?? -1)")
    }
}
// END DYDiggEvaluation

struct DYComment: Identifiable, Decodable, Equatable {
    let id: String
    let text: String
    let name: String
    let avatar: String?
    let digg: Int
    let time: Double
    let replies: Int
    let ip: String?
    /// 评论作者的 sec_uid，用来认出「这条是我发的」（能删）。缺字段时为空。
    var sec: String? = nil
    /// 这条评论在账号里是否已赞。缺字段当未赞。
    var userDigged: Int? = nil
    /// 评论配图（image_list）与表情包贴纸（sticker），缺字段为空
    var images: [DYCommentImage]? = nil
    var sticker: DYCommentImage? = nil
    /// 定位评论时接口随一级评论一起带回的楼中楼（只在 insert_ids 请求里有）
    var pinned: [DYComment]? = nil
    /// 楼中楼被 insert_ids 直接顶到一级列表时，它所属的一级评论 cid（回复它要用）
    var parent: String? = nil
    /// 稳定作者 UID 与精确被回复目标；缺字段时不得猜测送达。
    var uid: String? = nil
    var replyTo: String? = nil
}

/// 评论里的一张图：缩略图用于列表，原图用于点开全屏
struct DYCommentImage: Decodable, Equatable, Hashable {
    let thumb: String
    let full: String
    let w: Double
    let h: Double
}

struct DYLiveRoom: Identifiable, Decodable, Equatable {
    let id: String
    let webRid: String
    let title: String
    let owner: String
    let avatar: String?
    let cover: String?
    let viewers: String
    var hls: [String: String]      // FULL_HD1 / HD1 / SD1 / SD2
    var flv: [String: String]? = nil
    let portrait: Bool
    var def: String? = nil
    /// 主播 sec_uid / uid / 关注状态：直播间顶部「关注」和点主播进主页用。旧数据没有就是 nil。
    var ownerSec: String? = nil
    var ownerUID: String? = nil
    var ownerFollow: Int? = nil

    /// 直播间主播当作作者用：打开原生主页、关注都走视频作者同一套。没有 sec_uid 时返回 nil。
    var ownerAuthor: DYAweme.Author? {
        guard let sec = ownerSec, !sec.isEmpty else { return nil }
        return DYAweme.Author(name: owner, avatar: avatar, secUid: sec,
                              uid: ownerUID?.isEmpty == false ? ownerUID : nil, follow: ownerFollow)
    }

    /// 有没有 VLC 能快速起播的 H.264 FLV（compatibleLiveFLV 只留明确标成 H.264 的）
    var hasFLV: Bool { !(flv ?? [:]).isEmpty }

    var isAudioOnly: Bool {
        let urls = Array(hls.values) + Array((flv ?? [:]).values)
        return !urls.isEmpty && urls.allSatisfy { $0.contains("/radio/") }
    }

    var bestHLS: URL? {
        for k in ["HD1", "FULL_HD1", "SD2", "SD1"] { if let s = hls[k], let u = URL(string: s) { return u } }
        return hls.values.first.flatMap(URL.init(string:))
    }
    var webURL: URL { URL(string: "https://live.douyin.com/\(webRid)")! }
}

extension DYLiveRoom {
    var followMetadata: DYFollowMetadata {
        DYFollowMetadata(id: id, webRid: webRid, title: title, owner: owner, avatar: avatar, cover: cover, viewers: viewers, portrait: portrait,
                         ownerSec: ownerSec, ownerUID: ownerUID, ownerFollow: ownerFollow)
    }

    init(_ metadata: DYFollowMetadata) {
        self.init(id: metadata.id, webRid: metadata.webRid, title: metadata.title, owner: metadata.owner,
                  avatar: metadata.avatar, cover: metadata.cover, viewers: metadata.viewers, hls: [:], portrait: metadata.portrait,
                  ownerSec: metadata.ownerSec, ownerUID: metadata.ownerUID, ownerFollow: metadata.ownerFollow)
    }

    init(playback resolved: DYLiveRoom, fallback: DYLiveRoom) {
        let meta = resolved.followMetadata.fillingEmpty(from: fallback.followMetadata)
        self.init(id: meta.id, webRid: meta.webRid, title: meta.title, owner: meta.owner, avatar: meta.avatar,
                  cover: meta.cover, viewers: meta.viewers, hls: resolved.hls, flv: resolved.flv, portrait: meta.portrait, def: resolved.def,
                  ownerSec: meta.ownerSec, ownerUID: meta.ownerUID, ownerFollow: meta.ownerFollow)
    }
}

struct DYFollowLiveResult: Equatable {
    var kind: DYFollowLiveKind
    var items: [DYLiveRoom]
    var status: Int
    var stats: DYFollowLiveStats?
    var fromCache = false
    var stale = false
}

/// 直播专区（网页版「游戏」下的专区；id 取自 live.douyin.com/categorynew/4_103_1_<id>）
/// shortcut: 写死网页版游戏页上的几个专区，网页改版/要别的分类时再从页面里抓
struct DYLiveZone: Hashable {
    let id: String, type: String, name: String
    static let all: [DYLiveZone] = [
        ("1010017", "无畏契约"), ("1011032", "三角洲行动"), ("1010045", "王者荣耀"), ("1010014", "英雄联盟"),
        ("1010032", "和平精英"), ("1010037", "穿越火线"), ("1010026", "绝地求生"), ("1010146", "QQ飞车端游"),
    ].map { DYLiveZone(id: $0.0, type: "1", name: $0.1) }
}

enum DYError: LocalizedError {
    case notReady, blocked(String), bad(String)
    var errorDescription: String? {
        switch self {
        case .notReady: "抖音页面还没加载好"
        case .blocked(let m): "抖音拦截了请求（\(m)），在「网页版」里过一下验证或登录后重试"
        case .bad(let m): m
        }
    }
}

// MARK: - 签名代理（隐藏网页）

struct DYWebTarget: Identifiable { let id = UUID(); let url: URL }

enum DYFormat {
    private static let dateTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    static func dateTime(_ date: Date) -> String {
        dateTimeFormatter.string(from: date)
    }

    static func clock(_ t: Double) -> String {
        guard t.isFinite, t >= 0 else { return "0:00" }
        let i = Int(t.rounded(.down))
        return i >= 3600 ? String(format: "%d:%02d:%02d", i / 3600, i % 3600 / 60, i % 60) : String(format: "%d:%02d", i / 60, i % 60)
    }
    static func count(_ n: Int) -> String {
        if n >= 100_000_000 { return String(format: "%.1f亿", Double(n) / 1e8) }
        if n >= 10_000 { return String(format: "%.1fw", Double(n) / 1e4) }
        return "\(n)"
    }
    static func time(_ ts: Double) -> String {
        let d = Date().timeIntervalSince1970 - ts
        if d < 3600 { return "\(max(1, Int(d / 60)))分钟前" }
        if d < 86400 { return "\(Int(d / 3600))小时前" }
        if d < 86400 * 30 { return "\(Int(d / 86400))天前" }
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date(timeIntervalSince1970: ts))
    }
}

// MARK: - 评论
