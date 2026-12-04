//
//  DYRecommendEngine.swift
//  DouDuo
//
//  neox 核心推荐（2026-12）：把「用户浏览选择」和「搜索 X」熔炼成一份标签权重，
//  再用它给融合媒体源（图 / 文 / 视频 / 音频）排序，并把同一份权重反过来生成推荐页顶部的标签条。
//
//  为什么放在 App 侧而不是服务端：媒体源是一份静态 JSON（见 DYMediaSource.swift），
//  没有后端可按人算分；兴趣只能落在本机。整条链路是纯函数 + 一份可读的权重表：
//     浏览 / 搜索 / 点标签  →  absorb*()  →  profile.weights
//     profile.weights        →  rankedTabs()  →  标签条
//     profile.weights        →  rank(items)    →  融合流顺序
//
//  权重纪律：
//  - 衰减：每次吸收先对所有标签乘 0.97，避免半年前看的两条把今天的推荐压死；
//  - 量级：点标签 +3.0 > 搜索 +2.0 > 看完一条 +1.5 > 划到过 +0.3，显式选择永远压过隐式行为；
//  - 上限：单标签 24、总标签 400，超出按权重淘汰（本机存储，不能无限长）。
//

import Foundation
import SwiftUI

/// 一个推荐标签：推荐页顶部标签条的一项。
struct DYTopicTab: Identifiable, Hashable {
    enum Origin: String, Hashable, Codable {
        case pick      // 用户在标签条上点过
        case search    // 搜索词熔炼而来
        case browse    // 浏览/看过的内容带的标签
        case source    // 源里的标签（冷启动兜底）

        var label: String {
            switch self {
            case .pick: "你选的"
            case .search: "搜过"
            case .browse: "看过"
            case .source: "源标签"
            }
        }
    }

    /// 归一化后的 key（小写、去 #、去空白）
    let id: String
    /// 展示名（保留原样，可能是 #话题）
    let title: String
    /// 熔炼后的权重
    let weight: Double
    /// 主要来源（可解释性：标签条上点开能看到为什么会出现在这里）
    let origin: Origin

    /// 在融合源里筛这个标签用
    func matches(_ item: DYMediaItem) -> Bool {
        item.tags.contains { DYRecommendEngine.key($0) == id }
    }
}

/// 一份兴趣画像。weights 的 key 是归一化标签。
struct DYInterestProfile: Codable, Equatable {
    var weights: [String: Double] = [:]
    /// key → 展示名（保留用户看到的样子）
    var display: [String: String] = [:]
    /// key → 主要来源
    var origins: [String: DYTopicTab.Origin] = [:]
    var updatedAt: Date = Date()

    func weight(_ tag: String) -> Double { weights[DYRecommendEngine.key(tag)] ?? 0 }
}

/// neox 核心推荐：标签权重表 + 排序。
@MainActor
final class DYRecommendEngine: ObservableObject {
    static let shared = DYRecommendEngine()

    /// 标签条上限（再多的标签条也放不下，也没意义）
    static let tabLimit = 10
    /// 上标签条的最低权重：低于它说明只是「划过一条」，不该占一格
    static let tabThreshold = 0.9
    /// 单标签权重上限 / 总标签数上限
    static let tagCap = 24.0
    static let tagCountCap = 400
    static let decay = 0.97

    @Published private(set) var profile: DYInterestProfile
    /// 当前选中的标签（nil = 推荐混排）
    @Published var selected: String?

    private let defaultsKey = "neox.recommend.profile.v1"

    private init() {
        profile = DYRecommendEngine.loadProfile(key: defaultsKey)
    }

    // MARK: - 吸收信号

    /// 用户在标签条上显式点选：最强信号。
    func absorbPick(_ title: String) {
        absorb([title: 3.0], origin: .pick)
    }

    /// 搜索词 X：整串 + 拆出来的词都进画像，越具体的串权重略高。
    func absorbSearch(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard q.count >= 1 else { return }
        var signals: [String: Double] = [q: 2.0]
        for token in DYRecommendEngine.tokens(q) where token != q {
            signals[token] = max(signals[token] ?? 0, 1.4)
        }
        absorb(signals, origin: .search)
    }

    /// 浏览信号：划到过 / 看完 / 收藏。
    /// - Parameters:
    ///   - tags: 内容自带的标签（#话题、分类）
    ///   - kind: 内容形态（图/文/视频/音频），也作为一个隐式标签
    ///   - completion: 观看完成度 0...1（划到没看约 0.2，看完 1.0）
    ///   - liked: 点赞/收藏，额外加权
    func absorbBrowse(tags: [String], kind: DYMediaKind?, completion: Double, liked: Bool = false) {
        let base = 0.3 + 0.9 * min(max(completion, 0), 1) + (liked ? 0.6 : 0)
        var signals: [String: Double] = [:]
        for t in tags { signals[t] = base }
        if let kind { signals[kind.title] = max(signals[kind.title] ?? 0, base * 0.6) }
        absorb(signals, origin: .browse)
    }

    /// 直接喂一条融合源条目：浏览时用。
    func absorbBrowse(_ item: DYMediaItem, completion: Double = 0.6, liked: Bool = false) {
        absorbBrowse(tags: item.tags + [item.sourceName], kind: item.kind, completion: completion, liked: liked)
    }

    /// 直接喂一条抖音内容（desc 里的 #话题）。
    func absorbBrowseAweme(desc: String, knownHashtags: [String] = [], completion: Double = 0.6) {
        let tags = DYHashtag.names(in: desc, knownNames: knownHashtags)
        absorbBrowse(tags: tags, kind: .video, completion: completion)
    }

    private func absorb(_ signals: [String: Double], origin: DYTopicTab.Origin) {
        guard !signals.isEmpty else { return }
        for k in profile.weights.keys { profile.weights[k, default: 0] *= DYRecommendEngine.decay }
        for (raw, delta) in signals {
            let k = DYRecommendEngine.key(raw)
            guard !k.isEmpty else { continue }
            profile.weights[k] = min((profile.weights[k] ?? 0) + delta, DYRecommendEngine.tagCap)
            profile.display[k] = profile.display[k] ?? raw
            // 来源取「更强」的那个：pick > search > browse > source
            profile.origins[k] = DYRecommendEngine.stronger(profile.origins[k], origin)
        }
        evictIfNeeded()
        profile.updatedAt = Date()
        save()
    }

    // MARK: - 标签条

    /// 生成标签条：画像里够格的标签（按权重），不足时用源里的标签补齐冷启动。
    /// - Parameter seed: 融合源里出现频次最高的标签，用作冷启动补位。
    func rankedTabs(seed: [String] = []) -> [DYTopicTab] {
        var out: [DYTopicTab] = []
        var seen = Set<String>()

        let ranked = profile.weights
            .filter { $0.value >= DYRecommendEngine.tabThreshold }
            .sorted { $0.value > $1.value }
        for (k, w) in ranked where !seen.contains(k) {
            seen.insert(k)
            out.append(DYTopicTab(id: k, title: profile.display[k] ?? k, weight: w,
                                  origin: profile.origins[k] ?? .browse))
            if out.count >= DYRecommendEngine.tabLimit { return out }
        }

        for s in seed {
            let k = DYRecommendEngine.key(s)
            guard !k.isEmpty, !seen.contains(k) else { continue }
            seen.insert(k)
            out.append(DYTopicTab(id: k, title: profile.display[k] ?? s,
                                  weight: profile.weights[k] ?? 0, origin: .source))
            if out.count >= DYRecommendEngine.tabLimit { break }
        }
        return out
    }

    /// 从一批融合条目里统计最高频标签（冷启动补位用）。
    nonisolated static func seedTags(from items: [DYMediaItem], limit: Int = 8) -> [String] {
        var count: [String: (name: String, n: Int)] = [:]
        for item in items {
            for t in item.tags {
                let k = key(t)
                guard !k.isEmpty else { continue }
                let cur = count[k]
                count[k] = (cur?.name ?? t, (cur?.n ?? 0) + 1)
            }
        }
        return count.values
            .sorted { $0.n > $1.n }
            .prefix(limit)
            .map(\.name)
    }

    // MARK: - 排序

    /// 用画像给融合条目打分并排序。
    /// - Parameters:
    ///   - items: 已经过 kind / source / query 过滤的条目
    ///   - topic: 选中的标签（nil = 混排）
    ///   - now: 便于测试注入
    func rank(_ items: [DYMediaItem], topic: DYTopicTab? = nil, now: Date = Date()) -> [DYMediaItem] {
        let filtered = topic.map { t in items.filter { t.matches($0) } } ?? items
        guard !filtered.isEmpty else { return [] }

        // 来源多样性：先算每个来源当前出现次数，排序时对「同一个来源连着来」做惩罚
        var scored: [(item: DYMediaItem, score: Double)] = filtered.map { item in
            var s = 0.0
            for t in item.tags { s += profile.weights[DYRecommendEngine.key(t)] ?? 0 }
            s += (profile.weights[DYRecommendEngine.key(item.sourceName)] ?? 0) * 0.5
            // 形态偏好也算一点：看过视频多，视频略前；但权重上不压过标签
            s += (profile.weights[DYRecommendEngine.key(item.kind.title)] ?? 0) * 0.4
            // 新鲜度：日期越近越前（没有日期就当中间值，不奖励也不罚）
            s += DYRecommendEngine.recencyBonus(item.publishDate, now: now)
            // 稳定抖动：同一份数据每次打开顺序不变（用 id 的哈希），避免「每次都不一样」的假活跃
            s += DYRecommendEngine.jitter(item.id)
            return (item, s)
        }
        scored.sort { $0.score > $1.score }
        return DYRecommendEngine.diversify(scored.map(\.item), maxRun: 2)
    }

    /// 同一来源最多连排 maxRun 条，超出就往后并与最近的不同来源交换。
    nonisolated static func diversify(_ items: [DYMediaItem], maxRun: Int) -> [DYMediaItem] {
        guard items.count > maxRun else { return items }
        var out: [DYMediaItem] = []
        var pending = items
        while !pending.isEmpty {
            var pickIndex = 0
            if out.count >= maxRun, Set(out.suffix(maxRun).map(\.sourceID)).count == 1 {
                let lastSource = out.last?.sourceID
                if let alt = pending.firstIndex(where: { $0.sourceID != lastSource }) { pickIndex = alt }
            }
            out.append(pending.remove(at: pickIndex))
        }
        return out
    }

    // MARK: - 工具

    nonisolated static func key(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .lowercased()
    }

    /// 搜索词切词：中文按 2 字滑窗 + 空格/标点切分，英文按词。
    nonisolated static func tokens(_ q: String) -> [String] {
        var out: [String] = []
        let parts = q.split(whereSeparator: { " \t\n,，。;；/|、".contains($0) }).map(String.init)
        for p in parts where !p.isEmpty {
            out.append(p)
            let chars = Array(p)
            if chars.count >= 4, chars.allSatisfy({ $0.unicodeScalars.first.map { $0.value > 0x2E80 } ?? false }) {
                for i in 0...(chars.count - 2) { out.append(String(chars[i...i+1])) }
            }
        }
        return out
    }

    nonisolated static func stronger(_ a: DYTopicTab.Origin?, _ b: DYTopicTab.Origin) -> DYTopicTab.Origin {
        func rank(_ o: DYTopicTab.Origin) -> Int {
            switch o {
            case .pick: 3
            case .search: 2
            case .browse: 1
            case .source: 0
            }
        }
        guard let a else { return b }
        return rank(a) >= rank(b) ? a : b
    }

    /// 日期越近加分越多，最多 +1.2；解析不了给 0。
    nonisolated static func recencyBonus(_ date: String?, now: Date) -> Double {
        guard let date else { return 0 }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        for fmt in ["yyyy-MM-dd", "yyyy-MM-dd'T'HH:mm:ssZ", "yyyy/MM/dd"] {
            f.dateFormat = fmt
            if let d = f.date(from: date) {
                let days = max(0, now.timeIntervalSince(d) / 86_400)
                return 1.2 / (1 + days / 7)
            }
        }
        return 0
    }

    /// 确定性抖动：同一 id 永远同一个值，范围 ±0.25。
    nonisolated static func jitter(_ id: String) -> Double {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in id.utf8 { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01b3 }
        return Double(h % 1000) / 1000 * 0.25
    }

    private func evictIfNeeded() {
        guard profile.weights.count > DYRecommendEngine.tagCountCap else { return }
        let keep = profile.weights.sorted { $0.value > $1.value }.prefix(DYRecommendEngine.tagCountCap)
        profile.weights = Dictionary(keep.map { ($0.key, $0.value) }, uniquingKeysWith: { a, _ in a })
        profile.display = profile.display.filter { profile.weights[$0.key] != nil }
        profile.origins = profile.origins.filter { profile.weights[$0.key] != nil }
    }

    // MARK: - 持久化

    private static func loadProfile(key: String) -> DYInterestProfile {
        guard let data = UserDefaults.standard.data(forKey: key),
              let p = try? JSONDecoder().decode(DYInterestProfile.self, from: data) else {
            return DYInterestProfile()
        }
        return p
    }

    private func save() {
        let snapshot = profile
        DispatchQueue.main.async { [defaultsKey] in
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    /// 调试/「清空兴趣」用
    func reset() {
        profile = DYInterestProfile()
        selected = nil
        save()
    }
}

// MARK: - 标签条

/// 推荐页顶部的标签条：第一格永远是「推荐」（混排），后面是熔炼出来的标签。
struct DYTopicBar: View {
    let tabs: [DYTopicTab]
    @Binding var selected: String?
    var onPick: (DYTopicTab) -> Void

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                chip(title: "推荐", id: nil, weight: nil, origin: nil)
                ForEach(tabs) { t in
                    chip(title: t.title, id: t.id, weight: t.weight, origin: t.origin)
                }
            }
            .padding(.vertical, 2)
        }
        .scrollIndicators(.hidden)
    }

    private func chip(title: String, id: String?, weight: Double?, origin: DYTopicTab.Origin?) -> some View {
        let on = selected == id
        return Button {
            if let id, let weight, let origin {
                onPick(DYTopicTab(id: id, title: title, weight: weight, origin: origin))
            } else {
                selected = nil
            }
        } label: {
            HStack(spacing: 4) {
                Text(title).font(.footnote.weight(on ? .semibold : .regular))
                if let weight, weight > 0 {
                    Text(String(format: "%.1f", weight))
                        .font(.system(size: 9).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(on ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.10)))
            .foregroundStyle(on ? Color.accentColor : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("neox.recommend.topic.\(id ?? "all")")
        .accessibilityValue(on ? "已选择" : "")
        .accessibilityHint(origin.map { "来源：\($0.label)" } ?? "不筛标签，混排全部来源")
    }
}
