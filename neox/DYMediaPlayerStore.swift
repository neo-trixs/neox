//
//  DYMediaPlayerStore.swift
//  发现页里的「能播的东西」：音频/视频流用同一个播放器，切后台继续放。
//
//  为什么单独一个 store：
//   · 后台播放要**一套** AVAudioSession（每次 new 一个 AVPlayer 各自抢音频会话，切歌就断）；
//   · 迷你播放器（收起）和展开面板要读同一份进度，不能各持一个 timer；
//   · 发现页是 sheet/fullScreenCover，页面一关播放器就没了 —— 播放必须比页面活得久。
//
//  判据：scripts/test_media_player.py（要求：真实 AVPlayer、音频会话是 .playback、
//  迷你与展开两态共用同一份状态、发现页卡片媒体地址可播时走播放器而不是"全屏刷"）。
//

import AVFoundation
import Combine
import Foundation

@MainActor
final class DYMediaPlayerStore: ObservableObject {
    static let shared = DYMediaPlayerStore()

    @Published private(set) var item: DYMediaItem?
    @Published private(set) var isPlaying = false
    @Published private(set) var progress: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var failed: String?
    /// 展开面板（迷你条 → 大面板）
    @Published var expanded = false

    private var player: AVPlayer?
    private var ticker: Timer?
    private var endObserver: NSObjectProtocol?

    private init() {}

    var hasItem: Bool { item != nil }

    var title: String { item?.title ?? "" }
    var subtitle: String { item?.sourceName ?? "" }
    var coverURL: URL? { item?.cover.flatMap(URL.init(string:)) }

    /// 开始播一条（同一条再点 = 暂停/继续）
    func play(_ item: DYMediaItem) {
        if self.item?.id == item.id {
            toggle()
            return
        }
        guard let raw = item.mediaURL, let url = URL(string: raw) else {
            failed = "这条没有可直接播放的地址"
            return
        }
        failed = nil
        stop(keepItem: true)
        self.item = item
        configureAudioSession()
        let player = AVPlayer(url: url)
        self.player = player
        observeEnd(player)
        player.play()
        isPlaying = true
        progress = 0
        duration = 0
        startTicker()
        DYLiveModel.log("DDPLAYER play \(item.sourceID) \(item.id)")
    }

    func toggle() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            configureAudioSession()      // 从后台回来 / 被来电打断后重新激活
            player.play()
            isPlaying = true
        }
    }

    func seek(to seconds: Double) {
        guard let player, seconds.isFinite else { return }
        player.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600))
        progress = max(0, seconds)
    }

    func stop(keepItem: Bool = false) {
        ticker?.invalidate()
        ticker = nil
        player?.pause()
        player = nil
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        isPlaying = false
        progress = 0
        duration = 0
        if !keepItem { item = nil; expanded = false }
    }

    /// 后台播放的关键：不是 .ambient（会被静音开关掐掉），而是 .playback：
    /// 锁屏、切到别的 App 都继续出声，控制中心的播放键也能接管。
    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.allowAirPlay, .allowBluetooth])
            try session.setActive(true)
        } catch {
            DYLiveModel.log("DDPLAYER 音频会话失败：\(error.localizedDescription)")
        }
    }

    private func observeEnd(_ player: AVPlayer) {
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: player.currentItem, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.isPlaying = false
                self?.progress = self?.duration ?? 0
            }
        }
    }

    private func startTicker() {
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let player = self.player else { return }
                if let time = player.currentItem?.duration.seconds, time.isFinite, time > 0 {
                    self.duration = time
                }
                let now = player.currentTime().seconds
                if now.isFinite { self.progress = max(0, now) }
            }
        }
    }
}
