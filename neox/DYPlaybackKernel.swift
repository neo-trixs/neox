//
//  DYPlaybackKernel.swift
//  播放内核的「谁来播」规则：一条 URL 先用谁、失败了退给谁。
//
//  参考 iDuanJu 的做法：AVPlayer 能吃 HLS/MP4，MPV/VLC 能吃更多（FLV、MKV、RTMP…），
//  失败时自动换内核，而不是"播不了就报错"。我们把这条规则从散落的 if 里抽出来，
//  让它**可测**：给定 URL 与上次结果，返回该用哪个内核。
//
//  判据：scripts/test_playback_kernel.py
//

import Foundation

enum DYPlaybackKernel: String, CaseIterable {
    case av      // AVPlayer：系统核，HLS/MP4 最稳、最省电
    case vlc     // libVLC/MPV 系：格式更全（flv/mkv/rtmp），但更重

    var title: String { self == .av ? "系统内核" : "VLC 内核" }
}

enum DYPlaybackKernelPolicy {
    /// 直链后缀里 AVPlayer 吃得稳的（其余默认优先 VLC，避免"点了不出画面"）
    private static let avFriendly: Set<String> = ["mp4", "m4v", "mov", "m3u8", "ts"]

    /// 首播内核：按 URL 形态决定，不做"先试 AV 再试 VLC"的两倍起播延迟。
    static func preferred(for url: String) -> DYPlaybackKernel {
        let lower = url.lowercased()
        if lower.hasPrefix("rtmp://") || lower.contains(".flv") || lower.contains(".mkv") {
            return .vlc
        }
        if lower.contains(".m3u8") { return .av }
        let ext = lower.split(separator: "?").first?.split(separator: ".").last.map(String.init) ?? ""
        return avFriendly.contains(ext) ? .av : .vlc
    }

    /// 失败回退：谁失败了就换另一个；两个都失败才认输（返回 nil）。
    static func fallback(after failed: DYPlaybackKernel) -> DYPlaybackKernel? {
        failed == .av ? .vlc : nil      // VLC 都播不了，就不再折腾系统核
    }

    /// 一次播放尝试的完整顺序（首播 + 最多一次回退）
    static func sequence(for url: String) -> [DYPlaybackKernel] {
        let first = preferred(for: url)
        return [first] + (fallback(after: first).map { [$0] } ?? [])
    }
}
