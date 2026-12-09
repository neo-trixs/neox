//
//  DYDiscoverRank.swift
//  「发现」的统一信息流排序：图 / 文 / 视频 / 音乐 混在一张画布上，按算法推荐。
//
//  为什么要排序而不是按来源顺序铺：混排的前提是「这一屏值得看」，
//  按 JSON 顺序铺出来就是「谁先抓到谁在前」，跟推荐没有关系。
//
//  打分只看四件事（都能从现有数据算出来，不编造用户画像）：
//   1. 新鲜度     —— 有发布日期的按日期衰减；没有的给中性分（不奖励也不惩罚）
//   2. 完整度     —— 有封面 / 有可播地址 / 有摘要，能播的点进去才不空白
//   3. 来源权重   —— 单人维护的源降权，因为它的内容通常更少更不稳定
//   4. 混排惩罚   —— 同类型连续出现要扣分，否则整屏都是图片
//
//  特意不做的事：
//   - 不引入随机数（同样的输入必须同样输出，否则测不了、也解释不清）
//   - 不用「点击率」这类要用户行为的数据（没有数据就别假装有）
//

import Foundation

/// 排序输入：把 App 里的媒体条目压成这几个数，排序逻辑就与 UI 类型无关。
public struct DYDiscoverCandidate: Equatable {
    public enum Kind: String, CaseIterable {
        case video, image, text, audio
    }

    public let id: String
    public let kind: Kind
    /// 发布时间（秒）。没有就是 nil —— 不拿「现在」冒充。
    public let publishedAt: TimeInterval?
    public let hasCover: Bool
    public let hasPlayable: Bool
    public let hasSummary: Bool
    /// 该来源的内容条数：越少说明源越单薄，权重越低
    public let sourceItemCount: Int

    public init(id: String, kind: Kind, publishedAt: TimeInterval?,
                hasCover: Bool, hasPlayable: Bool, hasSummary: Bool,
                sourceItemCount: Int) {
        self.id = id
        self.kind = kind
        self.publishedAt = publishedAt
        self.hasCover = hasCover
        self.hasPlayable = hasPlayable
        self.hasSummary = hasSummary
        self.sourceItemCount = sourceItemCount
    }
}

public enum DYDiscoverRank {
    /// 一天的时间常数：超过一天热度按天衰减
    public static let halfLife: TimeInterval = 3 * 24 * 3600

    /// 单个条目的基础分（不看邻居）
    public static func baseScore(_ c: DYDiscoverCandidate, now: TimeInterval) -> Double {
        var score = 0.0

        // 新鲜度：有日期才衰减；无日期给 0.5（中性），免得旧内容因为缺字段反而占先
        if let published = c.publishedAt, published > 0 {
            let age = max(0, now - published)
            score += 1.0 / (1.0 + age / halfLife)
        } else {
            score += 0.5
        }

        // 完整度：能播 > 有封面 > 有摘要
        if c.hasPlayable { score += 0.35 }
        if c.hasCover { score += 0.2 }
        if c.hasSummary { score += 0.1 }

        // 来源权重：条数少的源降权（1 条 = 0.05，10 条以上接近 0.5 上限）
        let weight = log2(Double(max(1, c.sourceItemCount)) + 1) / 4.0
        score += min(0.5, weight)

        return score
    }

    /// 混排：同类型连续超过 `maxRun` 时，后面的同类条目扣分直到让位
    public static let maxRun = 2
    public static let runPenalty = 0.25

    /// 排序整个画布
    /// - Parameters:
    ///   - candidates: 候选条目（已按来源合并：登录源与匿名源都在里面）
    ///   - limit: 最多返回多少条
    ///   - now: 当前时间（注入以便测试）
    public static func rank(_ candidates: [DYDiscoverCandidate],
                            limit: Int = 60,
                            now: TimeInterval) -> [DYDiscoverCandidate] {
        guard !candidates.isEmpty else { return [] }

        let base = Dictionary(uniqueKeysWithValues: candidates.map { ($0.id, baseScore($0, now: now)) })
        var remaining = candidates
        var result: [DYDiscoverCandidate] = []
        result.reserveCapacity(min(limit, candidates.count))

        while result.count < limit, !remaining.isEmpty {
            var bestIndex = 0
            var bestScore = -Double.infinity
            for (index, candidate) in remaining.enumerated() {
                var score = base[candidate.id] ?? 0
                // 与已选末尾比较：同类连续过多要扣分（惩罚随连续次数加深）
                let run = trailingRun(of: candidate.kind, in: result)
                if run >= maxRun {
                    score -= runPenalty * Double(run - maxRun + 1)
                }
                if score > bestScore {
                    bestScore = score
                    bestIndex = index
                }
            }
            result.append(remaining.remove(at: bestIndex))
        }
        return result
    }

    private static func trailingRun(of kind: DYDiscoverCandidate.Kind,
                                    in picked: [DYDiscoverCandidate]) -> Int {
        var count = 0
        for candidate in picked.reversed() {
            if candidate.kind == kind { count += 1 } else { break }
        }
        return count
    }

    /// 画布说明：给用户看的「这一屏是按什么排的」，避免黑箱
    public static func explain(_ picked: [DYDiscoverCandidate]) -> String {
        guard !picked.isEmpty else { return "没有可推荐的内容" }
        var counts: [String: Int] = [:]
        for c in picked { counts[c.kind.rawValue, default: 0] += 1 }
        let parts = DYDiscoverCandidate.Kind.allCases.compactMap { kind -> String? in
            guard let n = counts[kind.rawValue], n > 0 else { return nil }
            let name: String
            switch kind {
            case .video: name = "视频"
            case .image: name = "图片"
            case .text: name = "文字"
            case .audio: name = "音乐"
            }
            return "\(name) \(n)"
        }
        return "混排 " + parts.joined(separator: " · ")
    }
}
