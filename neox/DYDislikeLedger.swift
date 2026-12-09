//
//  DYDislikeLedger.swift
//  「不感兴趣」学到的东西要留下，否则下次还是同一批。
//
//  为什么单独一层：抖音的「不感兴趣」接口只在**登录态**下真的影响账号侧推荐，
//  没登录时那条请求是白发；而且它只作用于服务端下一次下发，本地已经排好的列表、
//  本地缓存的推荐、以及"同一个作者换一条新视频"都还会照旧出现。
//  所以本地要自己记一份负反馈，并在**入列表之前**过滤掉。
//
//  记什么（都从视频本身取，不猜）：
//   · 视频 id —— 踩过的那条永不再出现；
//   · 作者 —— 同一个作者被踩到 2 次才屏蔽（踩一条就封作者太狠，误伤成本高）；
//   · 话题标签 —— 同一个标签被踩到 2 次才屏蔽（同理，单个标签命中也可能是巧合）。
//  过期：90 天后失效（兴趣会变，"我三个月前不喜欢猫"不代表现在也不喜欢）。
//
//  判据：scripts/test_interest_profile.py（要求：写入落盘、入列表前过滤、条数有上限）。
//

import Foundation

enum DYDislikeLedger {
    static let storageKey = "neox.interest.dislikes.v1"
    /// 上限：再多也只留最近这些（UserDefaults 不是数据库，别无限长）
    static let maxRecords = 200
    /// 作者/标签要踩到几次才屏蔽
    static let authorThreshold = 2
    static let tagThreshold = 2
    /// 信号的保质期
    static let ttl: TimeInterval = 90 * 24 * 3600

    private static func defaults() -> UserDefaults { .standard }

    // MARK: - 写

    /// 记一次「不感兴趣」。同一视频重复踩只更新时间，不重复占位。
    static func record(_ item: DYAweme, now: Date = Date()) {
        let authorID = item.author.secUid ?? item.author.uid ?? ""
        let tags = normalize(item.hashtagNames ?? [])
        var signals = load(now: now).filter { $0.videoID != item.id }
        signals.append(DYDislikeSignal(videoID: item.id,
                                       authorID: authorID,
                                       authorName: item.author.name,
                                       hashtags: tags,
                                       at: now))
        if signals.count > maxRecords { signals = Array(signals.suffix(maxRecords)) }
        save(signals)
        DYLiveModel.log("DDINTEREST 记下不感兴趣 id=\(item.id) 作者=\(authorID.prefix(8)) 标签=\(tags.prefix(3))")
    }

    /// 撤销某条视频的负反馈（「撤销优于确认」：先执行，再给 3 秒反悔，不弹窗拦人）。
    /// 返回是否真的撤销了东西 —— 没有记录就不该让界面假装撤销成功。
    @discardableResult
    static func undo(videoID: String, now: Date = Date()) -> Bool {
        var signals = load(now: now)
        let before = signals.count
        signals.removeAll { $0.videoID == videoID }
        guard signals.count != before else { return false }
        save(signals)
        return true
    }

    static func reset() {
        defaults().removeObject(forKey: storageKey)
        DYLiveModel.log("DDINTEREST 已清空负反馈")
    }

    // MARK: - 读

    /// 有效期内的信号（按时间正序）
    static func load(now: Date = Date()) -> [DYDislikeSignal] {
        guard let data = defaults().data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([DYDislikeSignal].self, from: data) else { return [] }
        return decoded.filter { now.timeIntervalSince($0.at) <= ttl }.sorted { $0.at < $1.at }
    }

    static var count: Int { load().count }

    /// 这条该不该拦。规则都在文件头写着，这里只做判定。
    static func blocks(_ item: DYAweme, now: Date = Date()) -> Bool {
        let signals = load(now: now)
        guard !signals.isEmpty else { return false }
        if signals.contains(where: { $0.videoID == item.id }) { return true }

        let authorID = item.author.secUid ?? item.author.uid ?? ""
        if !authorID.isEmpty,
           signals.filter({ $0.authorID == authorID }).count >= authorThreshold { return true }

        let tags = Set(normalize(item.hashtagNames ?? []))
        guard !tags.isEmpty else { return false }
        var hit: [String: Int] = [:]
        for signal in signals {
            for tag in Set(signal.hashtags) where tags.contains(tag) {
                hit[tag, default: 0] += 1
            }
        }
        return hit.values.contains { $0 >= tagThreshold }
    }

    // MARK: - 落盘

    private static func save(_ signals: [DYDislikeSignal]) {
        guard let data = try? JSONEncoder().encode(signals) else { return }
        defaults().set(data, forKey: storageKey)
    }

    /// 话题归一化：去 #、去空白、小写；空串丢掉（同一个话题不同写法不该算两条）
    static func normalize(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in tags {
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "#", with: "")
                .lowercased()
            guard !value.isEmpty, seen.insert(value).inserted else { continue }
            out.append(value)
        }
        return out
    }
}
