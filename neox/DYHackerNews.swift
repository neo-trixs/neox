//
//  DYHackerNews.swift
//  Hacker News 作为「信息源」：官方 Firebase API，纯 JSON，不需要 key、不解析网页。
//
//  为什么用官方 API 而不是抓 https://news.ycombinator.com/news：
//  那个页面是 HTML 表格，抓下来要写解析器，模板一改就全废；官方 API 直接给 id 列表 + 条目字段。
//  页面地址仍然保留 —— 点进某条时打开原站，而不是在 App 里仿一个 HN 阅读器。
//
//  一条纪律（用户口径）：**源要被验证过能真的取到数据才算收录**。
//  所以这里只做「取到结构化条目」这一件事，取不到就返回空并在日志里说明原因，
//  绝不返回占位条目 —— 空列表在界面上是「这个源现在没数据」，占位条目是撒谎。
//  证据文件：config/source-probes.json（由 scripts/probe_sources.py 实测写入），
//  判据：scripts/test_source_liveness.py。
//

import Foundation

/// Hacker News（只读公开接口）。
enum DYHackerNews {
    static let sourceID = "hackernews"
    static let sourceName = "Hacker News"

    /// 原站首页（点条目时打开的就是具体条目的原地址，这个只用于「去站点看看」）
    static let siteURL = "https://news.ycombinator.com/news"
    static let topStoriesURL = URL(string: "https://hacker-news.firebaseio.com/v0/topstories.json")!
    static func itemURL(_ id: Int) -> URL {
        URL(string: "https://hacker-news.firebaseio.com/v0/item/\(id).json")!
    }

    private struct Story: Decodable {
        let id: Int
        let title: String?
        let url: String?
        let by: String?
        let time: Int?
        let score: Int?
        let descendants: Int?
        let type: String?
        let dead: Bool?
        let deleted: Bool?
    }

    /// 取推荐列表。失败一律返回空（并记日志），不编造条目。
    static func fetchTop(limit: Int = 20, timeout: TimeInterval = 12) async -> [DYMediaItem] {
        let ids: [Int]
        do {
            ids = try await fetchJSON(topStoriesURL, as: [Int].self, timeout: timeout)
        } catch {
            DYLiveModel.log("HN topstories 失败：\(error.localizedDescription)")
            return []
        }
        guard !ids.isEmpty else {
            DYLiveModel.log("HN topstories 返回空列表")
            return []
        }

        // 并发取条目，但限制在飞数量：一次 200 个请求既慢也容易被限流
        var items: [DYMediaItem] = []
        for batch in stride(from: 0, to: min(ids.count, limit * 2), by: 6).map({ start in
            Array(ids[start ..< min(start + 6, min(ids.count, limit * 2))])
        }) {
            let stories = await withTaskGroup(of: Story?.self) { group -> [Story] in
                for id in batch {
                    group.addTask {
                        try? await fetchJSON(itemURL(id), as: Story.self, timeout: timeout)
                    }
                }
                var collected: [Story] = []
                for await story in group {
                    if let story { collected.append(story) }
                }
                return collected
            }
            items += stories.compactMap { map($0) }
            if items.count >= limit { break }
        }

        let sorted = items.sorted { (Int($0.scoreText ?? "0") ?? 0) > (Int($1.scoreText ?? "0") ?? 0) }
        DYLiveModel.log("HN 取到 \(sorted.count) 条（id \(ids.count) 个候选）")
        return Array(sorted.prefix(limit))
    }

    private static func map(_ story: Story) -> DYMediaItem? {
        guard (story.type ?? "story") == "story", story.dead != true, story.deleted != true,
              let title = story.title, !title.isEmpty else { return nil }
        let link = story.url ?? "https://news.ycombinator.com/item?id=\(story.id)"
        let score = story.score ?? 0
        let comments = story.descendants ?? 0
        let by = story.by ?? ""
        let published = story.time.map { ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval($0))) }
        return DYMediaItem(
            id: "hn-\(story.id)",
            kind: .text,
            title: title,
            summary: "\(score) 分 · \(comments) 评论 · @\(by)",
            cover: nil,
            mediaURL: nil,
            pageURL: link,
            sourceID: sourceID,
            sourceName: sourceName,
            tags: ["news", "hn"],
            publishDate: published,
            durationText: nil,
            scoreText: String(score)
        )
    }

    private static func fetchJSON<T: Decodable>(_ url: URL, as type: T.Type,
                                                timeout: TimeInterval) async throws -> T {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue("neox/1.0 (+https://github.com/neo-trixs/neox)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
            throw URLError(.badServerResponse, userInfo: [NSLocalizedDescriptionKey: "HTTP \(http.statusCode)"])
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
