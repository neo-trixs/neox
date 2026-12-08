//
//  DYIMMediaPipeline.swift
//  聊天里的媒体统一走这里（吸收 Telegram-iOS 的 MediaBox 判断：媒体与消息解耦，本地优先）
//
//  三条规矩：
//  1. **本地优先**：视频附件先问 DYVideoCache 有没有缓存文件，有就直接播本地的，
//     没有才回远程地址 —— 和 Telegram「先本地存储再下载」一个意思。
//  2. **一个入口**：图片/视频/文件都经由 `resolve(_:)` 返回一个可播放/可显示的来源，
//     视图不自己拼 URL、不自己判断缓存。
//  3. **状态可观测**：返回 `DYIMMediaResolved.origin`（local / remote / missing），
//     界面上「秒开」还是「转圈」就是它说了算，不靠猜。
//

import Foundation

enum DYIMMediaOrigin: String {
    case local      // 已经在本机缓存里
    case remote     // 要从网上下
    case missing    // 什么都没有（附件被清理过）
}

struct DYIMMediaResolved {
    var origin: DYIMMediaOrigin
    var url: URL?
    /// 视频类附件是否走我们的播放器（ShortVideoPlayer / DYListPlayer）
    var playable: Bool
    var note: String
}

enum DYIMMediaPipeline {
    /// 解析一个附件到底该从哪取。纯查表，不做网络请求 —— 下载由调用方触发。
    static func resolve(_ attachment: DYIMChatAttachment) -> DYIMMediaResolved {
        if let local = attachment.localPath, FileManager.default.fileExists(atPath: local) {
            return DYIMMediaResolved(origin: .local, url: URL(fileURLWithPath: local),
                                     playable: attachment.source == .video, note: "命中本地缓存")
        }
        switch attachment.source {
        case .video:
            // 视频附件复用视频管线：DYVideoCache 里按 id 存的文件就是本地副本
            if let remote = attachment.remoteURL, let id = videoID(from: remote),
               let cached = DYVideoCache.localURL(id) {
                return DYIMMediaResolved(origin: .local, url: cached, playable: true,
                                         note: "视频缓存命中 \(id)")
            }
            if let remote = attachment.remoteURL, let url = URL(string: remote) {
                return DYIMMediaResolved(origin: .remote, url: url, playable: true, note: "需要下载")
            }
        case .image, .file:
            if let remote = attachment.remoteURL, let url = URL(string: remote) {
                return DYIMMediaResolved(origin: .remote, url: url, playable: false, note: "需要下载")
            }
        }
        return DYIMMediaResolved(origin: .missing, url: nil, playable: false, note: "附件缺失")
    }

    /// 视频地址 → 缓存 id。我们的缓存按 id 命名（`<id>.mp4`），所以从 URL 里取最后一段去查询。
    static func videoID(from remote: String) -> String? {
        guard let url = URL(string: remote) else { return nil }
        let name = url.lastPathComponent
        return name.isEmpty ? nil : (name as NSString).deletingPathExtension
    }

    /// 附件在列表里的短标签（列表预览与气泡角标共用，别再各写一遍）
    static func badge(for attachment: DYIMChatAttachment) -> String? {
        switch attachment.source {
        case .video:
            guard let duration = attachment.duration else { return "[视频]" }
            let seconds = Int(duration.rounded())
            return String(format: "[视频 %d:%02d]", seconds / 60, seconds % 60)
        case .image: return "[图片]"
        case .file: return "[文件]"
        }
    }
}
