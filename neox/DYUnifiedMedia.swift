import Foundation

/// 统一媒体源：把「瓜果（guoapp 站源）」和「抖音推荐」两种数据合成一条流。
///
/// 为什么要合成：两种数据本来就是同一件事 —— 一条能看的东西。分开维护的结果是
/// 瓜果的视频进不了播放器（只能点开网页）、推荐流不知道瓜果有哪些片、去重各做一半。
/// 这里只做三件事，都是纯函数（无 UI、无网络，可在 CI 上单测）：
///
///   1. **映射**：`DYMediaItem` → `DYAweme`（宽高比缺省 9:16，播放全程走现有播放器/VLC）；
///   2. **过滤**：放不出来的直接不进流 —— 视频没有 http(s) 地址、图集没有封面；
///   3. **去重**：同一地址（去掉查询串）或同一 id 只留第一条（先到先得，推荐在前）。
enum DYUnifiedMedia {
    /// 瓜果条目 → 推荐流条目。放不出来的返回 nil（「去除无法播放的」就是这一句）。
    static func aweme(from item: DYMediaItem) -> DYAweme? {
        let cover = item.cover?.trimmingCharacters(in: .whitespacesAndNewlines)
        let playable = item.mediaURL.flatMap(validURL)
        switch item.kind {
        case .video, .audio:
            // 没地址就没法播：不进流
            guard let playable else { return nil }
            return make(item: item, play: playable.absoluteString, images: [], cover: cover, gallery: false)
        case .image:
            // 图集：至少要有一张能显示的图
            guard let cover, validURL(cover) != nil else { return nil }
            return make(item: item, play: nil, images: [cover], cover: cover, gallery: true)
        case .text:
            // 纯文本没有画面，混进竖滑流只会是一屏黑，交给详情页
            return nil
        }
    }

    private static func make(item: DYMediaItem, play: String?, images: [String],
                             cover: String?, gallery: Bool) -> DYAweme {
        DYAweme(
            id: "mango-\(item.id)",
            desc: [item.title, item.summary ?? ""].filter { !$0.isEmpty }.joined(separator: "\n"),
            // 站源不给真实宽高：竖屏流按 9:16 排版，播放器起播后用真实轨尺寸校正
            width: 1080,
            height: 1920,
            duration: seconds(item.durationText),
            play: play,
            cover: cover,
            images: images,
            author: DYAweme.Author(name: item.sourceName, avatar: nil, secUid: nil),
            stats: DYAweme.Stats(digg: 0, comment: 0, collect: 0, share: 0),
            music: "",
            isCollect: nil,
            awemeType: gallery ? 68 : 0,
            hashtagNames: item.tags,
            // 站源来的条目不是抖音作品：不要把点赞/收藏打到它们的 id 上
            isAd: nil
        )
    }

    private static func validURL(_ text: String) -> URL? {
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        return url
    }

    /// "24:33" / "1:02:03" / "45 分" → 秒；解析不出来给 0（播放器用真实时长兜底）
    static func seconds(_ text: String?) -> Double {
        guard let text else { return 0 }
        let digits = text.split(whereSeparator: { !$0.isNumber && $0 != ":" })
        let parts = digits.first.map { $0.split(separator: ":") } ?? []
        guard !parts.isEmpty else { return 0 }
        var total: Double = 0
        for part in parts { total = total * 60 + (Double(part) ?? 0) }
        return total
    }

    /// 两条流合并：先来的留，后来的同地址/同 id 丢掉。
    static func merge(_ first: [DYAweme], _ second: [DYAweme]) -> [DYAweme] {
        var seenKeys = Set<String>()
        var seenIDs = Set<String>()
        var out: [DYAweme] = []
        for item in first + second {
            let key = dedupeKey(item)
            guard !seenIDs.contains(item.id), !seenKeys.contains(key) else { continue }
            seenIDs.insert(item.id)
            seenKeys.insert(key)
            out.append(item)
        }
        return out
    }

    /// 去重键：优先用播放地址（去查询串，抖音同一视频有多个签名 URL），没有地址就用封面 + 标题。
    static func dedupeKey(_ item: DYAweme) -> String {
        if let play = item.play, let url = URL(string: play), let host = url.host {
            return "u:" + host + url.path
        }
        if let cover = item.cover, let url = URL(string: cover) {
            return "c:" + url.absoluteString.split(separator: "?").first.map(String.init)! + "|" + item.desc.prefix(40)
        }
        return "i:" + item.id
    }

    /// 瓜果整份数据 → 一段可以插进推荐流的条目
    static func awemes(from feed: DYMediaFeed) -> [DYAweme] {
        feed.items.compactMap(aweme(from:))
    }
}
