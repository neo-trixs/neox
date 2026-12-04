//
//  DYAweme.swift
//  DouDuo
//
//  领域模型：一条抖音内容。只依赖 Foundation —— 不 import SwiftUI/UIKit/Combine，
//  这样改界面不会被模型牵动，也方便在 CI 上用非 UI target 编它。
//
//  从 DouyinFeedView.swift 下沉而来（原本模型和 4000 行视图同文件）。
//

import Foundation

struct DYAweme: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let desc: String
    let width: Double
    let height: Double
    let duration: Double
    let play: String?
    /// 抖音默认清晰度的地址（play 选了更高一档时才有）；高清起不来时备用
    var playAlt: String? = nil
    /// 秒开用的低码率地址（冷启动先放它，高清好了再换）
    var playFast: String? = nil
    /// 省流量档：≥540p 里码率最低的一档（多为 H.265，约为高清的一半），用流量时边下边播用它
    var playSaver: String? = nil
    var gears: [Gear]? = nil
    struct Gear: Codable, Equatable, Sendable {
        let res: Int
        let url: String
    }
    /// 选中的清晰度说明（调试日志用）
    var q: String? = nil
    let cover: String?
    let images: [String]
    let author: Author
    let stats: Stats
    let music: String
    /// 图文作品的背景音乐地址（视频作品不用它）
    var musicURL: String? = nil
    /// 背景音乐 id（收藏音乐用）、所属合集（收藏合集 / 看全集用）。旧缓存缺字段为空
    var musicID: String? = nil
    var mixID: String? = nil
    var mixName: String? = nil
    /// 该视频在你账号里是否已点赞 / 已收藏（未登录时一般没有这些字段）
    var userDigged: Int?
    let isCollect: Int?
    /// 0=视频 68=图文；上报观看时要带
    var awemeType: Int? = nil
    /// 抖音 digg / 批量取消接口的 item_type：107 = 西瓜视频 → 1，其余 0
    var diggItemType: Int { awemeType == 107 ? 1 : 0 }
    /// 作品原始发布时间（Unix 秒）；可选以兼容已保存的旧播放会话。
    var publishedAt: TimeInterval? = nil
    /// Optional work-level fields; old sessions remain decodable.
    var publicationCityCode: String? = nil
    var publicationCountry: String? = nil
    /// 保留平台返回的 AI 声明原文；没有标记不代表非 AI。
    var aiDeclaration: String? = nil
    /// Optional for compatibility with sessions saved before hashtag support.
    var hashtagNames: [String]? = nil
    /// 网页推荐里的广告（is_ads / raw_ad_data）。以前直接丢，现在保留并在简介下方标「广告」，设置可关（DYFeedExtras.adKey）
    var isAd: Bool? = nil
    /// 推荐流里混进来的直播间卡片（cell_room）。有值时这一页是直播，不是视频。
    var live: FeedLive? = nil
    struct FeedLive: Codable, Hashable, Sendable {
        let roomID: String
        var webRid: String = ""
        let title: String
        let owner: String
        var avatar: String? = nil
        var cover: String? = nil
        var viewers: String = ""
        var hls: [String: String] = [:]
        var flv: [String: String] = [:]
        var portrait: Bool = true
        var def: String? = nil
        var ownerSec: String? = nil
        var ownerUID: String? = nil
        var ownerFollow: Int? = nil
    }
    /// 视频挂的商品（小黄车）。来自 anchor_info.extra；没有商品为 nil。可选以兼容旧会话。
    var product: Product? = nil
    struct Product: Codable, Hashable, Sendable {
        let id: String
        let title: String
        var image: String? = nil
        var sales: Int? = nil
        /// 抖音 App 打开商品页用的 promotion_id（多数情况等于 product_id）
        var promotionId: String? = nil
        /// 抖音官方商品详情页（ecom.douyin.com），网页能直接下单
        let detailURL: String
    }

    func publicationText(now: Date = Date()) -> String? {
        guard let publishedAt, publishedAt.isFinite, publishedAt > 0,
              publishedAt <= now.timeIntervalSince1970 else { return nil }
        let age = now.timeIntervalSince1970 - publishedAt
        if age < 60 { return "刚刚发布" }
        if age < 3600 { return "\(Int(age / 60))分钟前发布" }
        if age < 86400 { return "\(Int(age / 3600))小时前发布" }
        if age < 604800 { return "\(Int(age / 86400))天前发布" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: Date(timeIntervalSince1970: publishedAt)) + " 发布"
    }

    func metadataText(now: Date = Date()) -> String? {
        let parts = [isAd == true ? "广告" : nil, publicationText(now: now), aiDeclaration?.trimmingCharacters(in: .whitespacesAndNewlines)]
            .compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    struct Author: Codable, Hashable { let name: String; let avatar: String?; let secUid: String?; var uid: String? = nil; var follow: Int? = nil; var follower: Int? = nil }
    struct Stats: Codable, Equatable { let digg: Int; let comment: Int; let collect: Int; let share: Int; var play: Int? = nil }

    /// 视频画面高宽比，不是界面方向。界面布局看容器尺寸 / size class。
    var isTallFrame: Bool { height > width * 1.05 }
    var videoAspect: Double {
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return 0 }
        return width / height
    }
    var webURL: URL { URL(string: "https://www.douyin.com/video/\(id)")! }
}
