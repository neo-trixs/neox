//
//  DYRemoteSourceStore.swift
//  外部信息源的存取、实测与取数。
//
//  三条规矩（都是从"发现页不能是摆设"推出来的）：
//   1. **加源先测**：URL 取不到东西就不许保存（用户口径：数据源要真的取到数据才能加入）。
//   2. **取不到就空**：任何一步失败都返回空并把原因记下来，绝不编造条目。
//   3. **契约宽松但明确**：外壳认 数组 / results / items，字段认 title/url/cover/summary/kind/date。
//

import Foundation

@MainActor
final class DYRemoteSourceStore: ObservableObject {
    static let shared = DYRemoteSourceStore()

    /// 内置源：probe_sources.py 实测过的（证据在 config/source-probes.json）
    static let builtins: [DYRemoteSource] = [
        DYRemoteSource(id: "gutendex", name: "古登堡计划（Gutendex）",
                       url: "https://gutendex.com/books/?page=1", kindHint: "text", builtin: true),
        // Radio Browser：全球公开电台目录，条目的 url_resolved 就是可直接播的音频流。
        // 这是「音乐源」里少见的不用 key、CBAA 授权、能真出声的。
        DYRemoteSource(id: "radio-browser", name: "Radio Browser（电台）",
                       url: "https://de1.api.radio-browser.info/json/stations/topclick/24",
                       kindHint: "audio", builtin: true),
    ]

    private static let storageKey = "neox.remote.sources.v1"

    @Published private(set) var sources: [DYRemoteSource] = []

    private init() { load() }

    // MARK: - 存取

    private func load() {
        var custom: [DYRemoteSource] = []
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([DYRemoteSource].self, from: data) {
            custom = decoded
        }
        // 内置源永远在；自定义的跟在后面（同名以自定义为准，避免重复行）
        let builtinIDs = Set(Self.builtins.map(\.id))
        sources = Self.builtins + custom.filter { !builtinIDs.contains($0.id) }
    }

    private func persist() {
        let custom = sources.filter { !$0.builtin }
        if let data = try? JSONEncoder().encode(custom) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }

    /// 装一个源：**先过清单校验**（不能"填个地址就进列表"）。
    /// 这条是三个参考实现的交集：源可插拔，但插进来前必须声明边界（域名）并由宿主校验。
    func add(name: String, url: String, kindHint: String = "text", contentHash: String? = nil) -> String? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: trimmed), parsed.scheme?.hasPrefix("http") == true else {
            return "地址要以 http(s):// 开头"
        }
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return "给它起个名字" }
        // 清单校验：域名必须声明、入口必须 https、哈希长度要对
        let probe = DYSourceManifest(id: "custom-\(abs(trimmed.hashValue))", name: cleanName,
                                     kind: DYSourceKind(rawValue: kindHint) ?? .text,
                                     domains: parsed.host.map { [$0] } ?? [],
                                     feedURL: trimmed, playURL: nil,
                                     sha256: contentHash, signature: nil, license: nil)
        if let problem = probe.validate().first { return problem }
        guard !sources.contains(where: { $0.url == trimmed }) else { return "这个地址已经有了" }
        sources.append(DYRemoteSource(id: "custom-\(abs(trimmed.hashValue))", name: cleanName,
                                      url: trimmed, kindHint: kindHint, builtin: false,
                                      contentHash: contentHash))
        persist()
        DYLiveModel.log("DDREMOTE 添加源 \(cleanName) \(trimmed)")
        return nil
    }

    func remove(_ source: DYRemoteSource) {
        guard !source.builtin else { return }
        sources.removeAll { $0.id == source.id }
        persist()
        DYLiveModel.log("DDREMOTE 删除源 \(source.name)")
    }

    // MARK: - 实测（加源时用）

    /// 拉一次并尝试解出条目：解不出 ≥1 条就算这个源不能用。
    func probe(_ url: String) async -> (ok: Bool, note: String) {
        guard let parsed = URL(string: url) else { return (false, "地址不合法") }
        do {
            var request = URLRequest(url: parsed)
            request.timeoutInterval = 12
            request.setValue("neox/1.0 (+https://github.com/neo-trixs/neox)", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200 ..< 300).contains(http.statusCode) {
                return (false, "HTTP \(http.statusCode)")
            }
            let items = Self.decodeItems(data, sourceID: "probe", sourceName: "probe", fallbackKind: .text)
            return items.isEmpty ? (false, "取到了 \(data.count) 字节，但解不出条目") : (true, "取到 \(items.count) 条")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    // MARK: - 取数

    /// 所有外部源的条目（失败的那些跳过）。给发现页用。
    func items(limitPerSource: Int = 12) async -> [DYMediaItem] {
        var out: [DYMediaItem] = []
        for source in sources where DYSourcePolicy.isLive(source.id) {
            guard let url = URL(string: source.url) else { continue }
            do {
                var request = URLRequest(url: url)
                request.timeoutInterval = 12
                request.setValue("neox/1.0 (+https://github.com/neo-trixs/neox)", forHTTPHeaderField: "User-Agent")
                let (data, _) = try await URLSession.shared.data(for: request)
                let fallback = DYMediaKind(rawValue: source.kindHint) ?? .text
                let parsed = Self.decodeItems(data, sourceID: source.id, sourceName: source.name,
                                             fallbackKind: fallback)
                out += parsed.prefix(limitPerSource)
            } catch {
                DYLiveModel.log("DDREMOTE \(source.name) 取数失败：\(error.localizedDescription)")
            }
        }
        // 内置源（不是"用户填地址"那种）：B 站官方 web 接口，不用登录就能拿到推荐流
        out += await Self.bilibili(limit: limitPerSource)
        return out.filter { DYSourcePreferenceStore.isEnabled($0.sourceID) }
    }

    static let bilibiliUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) "
        + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1"

    /// 哔哩哔哩推荐流（不登录）：`index/top/feed/rcmd` 给 bvid + cid，
    /// 再取 `player/playurl?platform=html5` 拿直链 mp4 —— 带 Referer 就能播，
    /// 跟抖音一样交给 DYStreamStore 边下边播。两个接口都要 UA + Referer，否则 412。
    static func bilibili(limit: Int) async -> [DYMediaItem] {
        guard DYSourcePolicy.isLive("bilibili"),
              DYSourcePreferenceStore.isEnabled("bilibili"),
              let url = URL(string: "https://api.bilibili.com/x/web-interface/index/top/feed/rcmd?ps=\(max(limit, 6))")
        else { return [] }
        func request(_ url: URL) -> URLRequest {
            var r = URLRequest(url: url)
            r.timeoutInterval = 12
            r.setValue(bilibiliUA, forHTTPHeaderField: "User-Agent")
            r.setValue("https://www.bilibili.com", forHTTPHeaderField: "Referer")
            return r
        }
        guard let (data, _) = try? await URLSession.shared.data(for: request(url)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = root["data"] as? [String: Any],
              let rows = payload["item"] as? [[String: Any]] else { return [] }

        var out: [DYMediaItem] = []
        for row in rows.prefix(limit) {
            guard let bvid = row["bvid"] as? String, let cid = row["cid"] as? Int else { continue }
            let play = await Self.bilibiliPlayURL(bvid: bvid, cid: cid, request: request)
            let owner = (row["owner"] as? [String: Any])?["name"] as? String
            out.append(DYMediaItem(id: "bilibili:\(bvid)", kind: .video,
                                   title: (row["title"] as? String) ?? "B 站视频",
                                   summary: owner,
                                   cover: (row["pic"] as? String)?.replacingOccurrences(of: "http://", with: "https://"),
                                   mediaURL: play,
                                   pageURL: "https://www.bilibili.com/video/\(bvid)",
                                   sourceID: "bilibili", sourceName: "哔哩哔哩",
                                   tags: (row["tname"] as? String).map { [$0] } ?? []))
        }
        if !out.isEmpty { DYLiveModel.log("DDREMOTE B站 \(out.count) 条（可播 \(out.filter { $0.mediaURL != nil }.count)）") }
        return out
    }

    private static func bilibiliPlayURL(bvid: String, cid: Int,
                                        request: (URL) -> URLRequest) async -> String? {
        guard let url = URL(string: "https://api.bilibili.com/x/player/playurl"
                            + "?bvid=\(bvid)&cid=\(cid)&qn=64&fnval=1&platform=html5&high_quality=1")
        else { return nil }
        guard let (data, _) = try? await URLSession.shared.data(for: request(url)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = root["data"] as? [String: Any],
              let durl = payload["durl"] as? [[String: Any]],
              let first = durl.first?["url"] as? String, !first.isEmpty else { return nil }
        return first
    }

    /// JSON 契约（宽松外壳 + 常见字段）。纯函数：不联网，判据可以直接喂 JSON 测。
    static func decodeItems(_ data: Data, sourceID: String, sourceName: String,
                            fallbackKind: DYMediaKind) -> [DYMediaItem] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let rows: [[String: Any]]
        if let array = root as? [[String: Any]] {
            rows = array
        } else if let object = root as? [String: Any] {
            rows = (object["results"] as? [[String: Any]])
                ?? (object["items"] as? [[String: Any]])
                ?? (object["data"] as? [[String: Any]])
                ?? []
        } else {
            rows = []
        }
        var out: [DYMediaItem] = []
        for (index, row) in rows.enumerated() {
            let title = (row["title"] as? String) ?? (row["name"] as? String)
                ?? (row["tag_name"] as? String) ?? ""
            guard !title.isEmpty else { continue }
            let link = (row["url"] as? String) ?? (row["link"] as? String) ?? (row["html_url"] as? String)
            let cover = (row["cover"] as? String) ?? (row["thumbnail"] as? String)
                ?? (row["image"] as? String) ?? (row["poster"] as? String)
            let summary = (row["summary"] as? String) ?? (row["description"] as? String)
                ?? (row["intro"] as? String)
            let kind = (row["kind"] as? String).flatMap(DYMediaKind.init(rawValue:)) ?? fallbackKind
            // 能直接播的地址（点卡片就能听/看）；认几种常见命名，取到就用
            let media = (row["mediaURL"] as? String) ?? (row["media_url"] as? String)
                ?? (row["url_resolved"] as? String) ?? (row["stream"] as? String)
                ?? (row["mp3"] as? String) ?? (row["audio"] as? String)
                ?? (row["video"] as? String)
            let date = (row["date"] as? String) ?? (row["published"] as? String)
                ?? (row["created_at"] as? String)
            out.append(DYMediaItem(id: "\(sourceID)-\(row["id"].map { "\($0)" } ?? "\(index)")",
                                   kind: kind, title: title, summary: summary, cover: cover,
                                   mediaURL: media, pageURL: link, sourceID: sourceID,
                                   sourceName: sourceName, tags: ["remote"], publishDate: date,
                                   durationText: nil, scoreText: nil))
        }
        return out
    }
}
