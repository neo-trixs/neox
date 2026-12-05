#if !canImport(VLCKitSPM)
//
//  VLCStubMac.swift
//  只在 **Mac Catalyst / macOS 构建**里编译（`canImport(VLCKitSPM) == false`）。
//
//  为什么需要：VLCKit 的 xcframework 只有 iOS slice（还链 OpenGLES），Mac 上装不进去。
//  桌面版因此没有 VLC 软解/直播兜底 —— 这是明确的降级，不是意外。为了不给整套视图代码
//  加几十处平台分支，这里提供一套与 `VLCPlayerBridge` **同名同签名**的惰性替身：
//  播放器永远停在 .stopped，没有画面、没有声音，但每个调用点都能编过、也不会崩。
//
//  判据（Mac 上）：推荐页短视频走 AVPlayer 正常播放；直播间进去是黑屏 + 无音频；
//  `VLCPlayerCensus.releaseBacklog` 恒为 0（没有 VLC 实例，就没有释放积压）。
//

import UIKit
import SwiftUI

// MARK: - VLCKit 类型的惰性替身

final class VLCTime {
    var intValue: Int64 = 0
    var stringValue: String = "00:00"
}

final class VLCMediaStatistics {
    var readBytes: UInt64 = 0
    var decodedVideo: UInt64 = 0
    var displayedPictures: UInt64 = 0
}

final class VLCMedia {
    var length: VLCTime = VLCTime()
    var statistics: VLCMediaStatistics = VLCMediaStatistics()
    var url: URL?
    init(url: URL? = nil) { self.url = url }
}

final class VLCMediaPlayerAudio {
    var isMuted = false
    var volume: Int32 = 100
    var trackIndexes: [Any] = []
}

enum VLCMediaPlayerState: Int {
    case stopped = 0, opening, buffering, playing, paused, ended, error, esAdded
}

final class VLCMediaPlayer {
    var media: VLCMedia?
    var state: VLCMediaPlayerState = .stopped
    var time: VLCTime = VLCTime()
    var position: Float = 0
    var videoSize: CGSize = .zero
    var hasVideoOut = false
    var isPlaying = false
    var rate: Float = 1
    var scaleFactor: Float = 1
    var drawable: Any?
    var audio: VLCMediaPlayerAudio? = VLCMediaPlayerAudio()
    var currentAudioTrackIndex: Int32 = -1
    var audioTrackIndexes: [Any] = []
    func play() {}
    func pause() {}
    func stop() {}
}

final class VLCLibrary {
    init(options: [String] = []) {}
}

// MARK: - 渲染层与控制器（与真实现对位）

struct VLCPlayerSurface: UIViewRepresentable {
    let controller: VLCPlayerController
    var fillWidth: Bool = true
    var letterbox: UIColor? = nil
    var alwaysFill: Bool = false

    func makeUIView(context: Context) -> VLCPlayerUIView {
        let v = VLCPlayerUIView()
        v.controller = controller
        v.fillWidth = fillWidth
        v.alwaysFill = alwaysFill
        return v
    }

    static func dismantleUIView(_ uiView: VLCPlayerUIView, coordinator: ()) {
        uiView.controller = nil
    }

    func updateUIView(_ uiView: VLCPlayerUIView, context: Context) {
        uiView.controller = controller
        uiView.fillWidth = fillWidth
        uiView.alwaysFill = alwaysFill
    }
}

final class VLCPlayerUIView: UIView {
    weak var controller: VLCPlayerController?
    var handedOff = false
    var fillWidth = true
    var alwaysFill = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 没有 VLC 就没有 videoSize 可对齐，铺满逻辑退化成「不动」。
    func applyFill() {}
}

@MainActor
final class VLCPlayerController: NSObject, ObservableObject {
    /// 与真实现同样用隐式解包：调用点里 `guard let mp = c.mediaPlayer` 要能编过。
    private(set) var mediaPlayer: VLCMediaPlayer! = VLCMediaPlayer()
    @Published var current: Double = 0
    @Published var duration: Double = 0
    @Published var isPlaying = false
    @Published var videoSize: CGSize = .zero

    var onProgress: ((Double) -> Void)?
    var onVideoSize: ((CGSize) -> Void)?
    var onEnd: (() -> Void)?
    var onError: (() -> Void)?
    var onMediaAssigned: (() -> Void)?
    var onInterruptionPlayerReady: (() -> Void)?
    var onInterruptionRebuildFailed: (() -> Void)?
    var outputMuted = false
    weak var boundSurface: UIView?
    var blocksSurfaceAttachment: Bool { false }
    var lastAdvanceAge: TimeInterval? { nil }

    func play(url: URL, autoplay: Bool = true, headers: [String: String] = [:],
              cachingMs: Int32 = 1500, replacementOwner: Int? = nil) {
        // 桌面上没有 VLC：立刻按「放不了」处理，让上层走 AVPlayer / 显示占位。
        onError?()
    }

    func replace(url: URL, headers: [String: String] = [:], cachingMs: Int32 = 1500) {
        onError?()
    }

    func reopenAudioOutput() {}
    func pause() { isPlaying = false }
    func resume() { isPlaying = false }
    func togglePlay() {}
    func setKnownDuration(_ d: Double) { duration = d }
    func seekTo(_ pos: Double) {}
    func setRate(_ rate: Float) {}
    func stop() { isPlaying = false; current = 0 }
    func drawableAttached() {}
    func rebuildPlayerAfterInterruption() { onInterruptionRebuildFailed?() }
    func cancelInterruptionRebuild() {}
}

// MARK: - 实例账本（Mac 恒为空）

enum VLCPlayerCensus {
    static func library(_ options: [String]) -> VLCLibrary { VLCLibrary(options: options) }
    static func created() {}
    static func releaseStarted() {}
    static func releaseFinished() {}
    static var snapshot: (created: Int, releasing: Int) { (0, 0) }
    static var releaseBacklog: Int { 0 }
}

// MARK: - 直播环境光（需要 VLC 截图，Mac 上退化成纯色压暗）

struct DYLiveAmbientBackdrop: UIViewRepresentable {
    let controller: VLCPlayerController
    var active: Bool
    var dim: Double
    var fillWidth: Bool

    func makeUIView(context: Context) -> DYLiveAmbientView {
        DYLiveAmbientView(controller: controller)
    }

    func updateUIView(_ v: DYLiveAmbientView, context: Context) {
        v.active = active
        v.dim = dim
        v.fillWidth = fillWidth
    }
}

final class DYLiveAmbientView: UIView {
    weak var controller: VLCPlayerController?
    private let dimView = UIView()

    var active = false { didSet { dimView.isHidden = !active } }
    var dim: Double = 0.6 { didSet { dimView.backgroundColor = UIColor.black.withAlphaComponent(dim) } }
    var fillWidth = true

    init(controller: VLCPlayerController) {
        self.controller = controller
        super.init(frame: .zero)
        backgroundColor = .black
        isUserInteractionEnabled = false
        dimView.backgroundColor = UIColor.black.withAlphaComponent(dim)
        addSubview(dimView)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        dimView.frame = bounds
    }
}

#endif
