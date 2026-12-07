import SwiftUI
import UIKit
import Combine
import AVFoundation


extension View {
    @ViewBuilder
    func onLiveHingeChange(_ apply: @escaping (DYLiveHingeStatus) -> Void) -> some View {
        #if NEOX_DUO_APIS   // 只有 Xcode 27（iOS 27.1 SDK）能编译，CI 的 Xcode 26 编译不过
        if #available(iOS 27.1, *) {
            onHingeChange { _, context in apply(dyLiveHingeStatus(context.hinge)) }
        } else {
            self
        }
        #else
        // 未定义 NEOX_DUO_APIS：读不到铰链 ⇒ 不挂回调，原样返回（缺它会吞掉整个直播间画面）。
        self
        #endif
    }

    func placed(in pane: CGRect) -> some View {
        frame(width: pane.width, height: pane.height)
            .position(x: pane.midX, y: pane.midY)
    }
}

func livePane(_ requested: CGRect, fallback: CGSize) -> CGRect {
    let rect = requested.standardized
    guard rect.width > 1, rect.height > 1 else { return CGRect(origin: .zero, size: fallback) }
    return rect
}

/// 预览和直播间共用同一个 drawable / VLC，不用网页开第二套播放器。
/// 直播画面的挂载点：挂的是当前这一路自己的画面视图（不是每次新建）。
/// 换到预加载好的下一间时，那一路的视图已经在出画，直接搬进来，不用重新挂 drawable、不用重连。
/// 其余行为同 VLCPlayerSurface：drawable 丢了才补挂，页面拆掉时摘掉 drawable。
struct DYLiveVideoHost: UIViewRepresentable {
    let controller: VLCPlayerController
    let view: VLCPlayerUIView
    var fillWidth: Bool = true
    var letterbox: UIColor? = nil

    func makeUIView(context: Context) -> UIView {
        let box = UIView()
        box.clipsToBounds = true
        box.backgroundColor = .clear
        box.isUserInteractionEnabled = false
        mount(in: box)
        return box
    }

    func updateUIView(_ box: UIView, context: Context) { mount(in: box) }

    private func mount(in box: UIView) {
        if view.superview !== box {
            for old in box.subviews { old.removeFromSuperview() }
            view.removeFromSuperview()
            view.frame = box.bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            box.addSubview(view)
        }
        view.controller = controller
        view.fillWidth = fillWidth
        view.backgroundColor = letterbox ?? .black
        view.isUserInteractionEnabled = false
        controller.boundSurface = view
        if !controller.blocksSurfaceAttachment, controller.mediaPlayer.drawable == nil {
            controller.mediaPlayer.drawable = view
            controller.drawableAttached()   // drawable 就绪后才真正 play，避免「有声无画」
        }
        view.applyFill()
    }

    static func dismantleUIView(_ box: UIView, coordinator: ()) {
        for case let v as VLCPlayerUIView in box.subviews {
            if let c = v.controller, c.mediaPlayer.drawable as? UIView === v { c.mediaPlayer.drawable = nil }
            if v.controller?.boundSurface === v { v.controller?.boundSurface = nil }
            v.removeFromSuperview()
        }
    }
}

// MARK: - live-close-placement
enum DYLiveChromePlacement {
    /// 只有完全展开的内屏（regular 且折痕未激活）把关闭按钮放到右下。
    /// 外屏是 compact；半折叠时折痕激活，两者都保持左上。
    static func closeOnBottomTrailing(regularWidth: Bool, foldActive: Bool) -> Bool {
        regularWidth && !foldActive
    }
}

/// 进房后的横滑（官方直播间同款）：右滑一次清屏，清屏后再右滑退出直播间，左滑恢复界面。
enum DYLiveRoomSwipe {
    enum Action: Equatable { case none, clean, leave, restore }
    /// 横向且够长才算（不跟上滑换台抢）
    static let minDistance: CGFloat = 70
    static func isHorizontal(width: CGFloat, height: CGFloat) -> Bool {
        abs(width) > minDistance && abs(width) > abs(height) * 1.2
    }
    static func action(width: CGFloat, clean: Bool) -> Action {
        if width > 0 { return clean ? .leave : .clean }
        return clean ? .restore : .none
    }
}
// MARK: - live-close-placement-end
