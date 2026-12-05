
import SwiftUI
import UIKit
import Combine
import AVFoundation
import NeoxCore


/// 进房接口（webcast/room/web/enter）只用来换 H.264 播放线路：匿名直连，不经过隐藏网页、不带登录 cookie。
/// 2026-11-28 实测：经隐藏网页（带登录 + 页面签名）发出去回 200 空包；只带一个匿名 ttwid 直连则稳定返回，约 0.4 秒。
/// 只拿流地址，不碰账号，所以就算被风控也牵连不到登录。
@MainActor
enum DYLiveEnterClient {
    private static var ttwid: String?
    private static var ttwidTask: Task<String?, Never>?

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 6
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    private static var statsCache: [String: (like: Int?, viewers: String?, total: String?)] = [:]
    /// 进房接口说已经下播的房间（推荐列表是早先拉的，划到时主播可能已经下播）
    private static var endedRooms = Set<String>()
    static func isEnded(webRid: String) -> Bool { !webRid.isEmpty && endedRooms.contains(webRid) }
    static func cachedStats(webRid: String) -> (like: Int?, viewers: String?, total: String?)? { statsCache[webRid] }
    static func stats(webRid: String) async -> (like: Int?, viewers: String?, total: String?)? {
        if let c = statsCache[webRid] { return c }
        guard let s = await streams(webRid: webRid) else { return nil }
        let v = (like: s.likeCount, viewers: s.viewers, total: s.totalViewers)
        statsCache[webRid] = v
        if statsCache.count > 60 { statsCache.removeAll() ; statsCache[webRid] = v }
        return v
    }

    static func streams(webRid: String) async -> DYLiveEnterStreams? {
        guard !webRid.isEmpty else { return nil }
        for attempt in 0..<2 {
            guard let tt = await anonymousTTWID(fresh: attempt > 0) else { return nil }
            var q = URLComponents(string: "https://live.douyin.com/webcast/room/web/enter/")!
            q.queryItems = [("aid", "6383"), ("app_name", "douyin_web"), ("live_id", "1"), ("device_platform", "web"),
                            ("language", "zh-CN"), ("enter_from", "web_live"), ("cookie_enabled", "true"),
                            ("screen_width", "1440"), ("screen_height", "900"), ("browser_language", "zh-CN"),
                            ("browser_platform", "MacIntel"), ("browser_name", "Safari"), ("browser_version", "26.0"),
                            ("channel", "channel_pc_web"), ("enter_source", ""), ("web_rid", webRid)]
                .map { URLQueryItem(name: $0.0, value: $0.1) }
            guard let url = q.url else { return nil }
            var r = URLRequest(url: url)
            r.setValue(DouyinWeb.userAgent, forHTTPHeaderField: "User-Agent")
            r.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
            r.setValue("https://live.douyin.com/\(webRid)", forHTTPHeaderField: "Referer")
            r.setValue("ttwid=\(tt)", forHTTPHeaderField: "Cookie")
            guard let (data, resp) = try? await session.data(for: r) else { return nil }
            let http = (resp as? HTTPURLResponse)?.statusCode ?? -1
            if let s = DYLiveEnterStreams.parse(data) { return s }
            let status = DYLiveEnterStreams.roomStatus(data)
            if status == 4 { endedRooms.insert(webRid) }
            DYLiveModel.log("DDLIVE_H264 why=enter-miss http=\(http) bytes=\(data.count) attempt=\(attempt) status=\(status.map(String.init) ?? "-")")
            // 空包多半是这个 ttwid 被限了：换一个再试一次；有内容但不是在播的房间就不用再试
            if !data.isEmpty { return nil }
        }
        return nil
    }

    /// 匿名 ttwid：对直播首页发一次 HEAD 就会下发，进程内复用
    private static func anonymousTTWID(fresh: Bool) async -> String? {
        if fresh { ttwid = nil; ttwidTask = nil }
        if let ttwid { return ttwid }
        if let ttwidTask { return await ttwidTask.value }
        let task = Task<String?, Never> {
            var r = URLRequest(url: URL(string: "https://live.douyin.com/")!)
            r.httpMethod = "HEAD"
            r.setValue(DouyinWeb.userAgent, forHTTPHeaderField: "User-Agent")
            guard let (_, resp) = try? await session.data(for: r), let h = resp as? HTTPURLResponse, let url = h.url else { return nil }
            var fields: [String: String] = [:]
            for (k, v) in h.allHeaderFields { fields["\(k)"] = "\(v)" }
            return HTTPCookie.cookies(withResponseHeaderFields: fields, for: url).first { $0.name == "ttwid" }?.value
        }
        ttwidTask = task
        let value = await task.value
        ttwidTask = nil
        ttwid = value
        if value == nil { DYLiveModel.log("DDLIVE_H264 why=no-ttwid") }
        return value
    }
}

enum DDLogWriter {
    static let queue = DispatchQueue(label: "douduo.log", qos: .utility)
    /// 带月-日：问题反馈附带日志时能和提交时间对上（以前只有时分秒，跨天分不清）
    nonisolated(unsafe) static let formatter: DateFormatter = { let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm:ss"; return f }()
    nonisolated(unsafe) private static var handle: FileHandle?
    /// 储存空间页「清理缓存」：删掉诊断日志 ddlog.txt，下次写日志时重建
    static func clear() async -> Bool {
        await withCheckedContinuation { continuation in
            queue.async {
                try? handle?.close()
                handle = nil
                let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("ddlog.txt")
                continuation.resume(returning: DYStorageFiles.removeIfPresent(url))
            }
        }
    }

    static func append(_ line: String) {
        if handle == nil, let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            let url = dir.appendingPathComponent("ddlog.txt")
            if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
            handle = try? FileHandle(forWritingTo: url)
            handle?.seekToEndOfFile()
        }
        handle?.write(Data(line.utf8))
    }
}
