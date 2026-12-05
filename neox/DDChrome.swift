import QuartzCore
import SwiftUI
import Combine
import WebKit
import AVFoundation
import PhotosUI


/// 右侧功能栏的几何：进度环外径 = 玻璃胶囊宽（50pt）；入口到胶囊的间距沿用胶囊到「更多」的间距（actionGroupSpacing）。
/// 简洁/极简入口外圈的视频进度环。独立订阅 DDRailProgress，进度变化只重画这颗环。
struct DDRailProgressRing: View {
    @Environment(\.appTheme) private var theme
    let show: Bool
    let fg: Color
    @ObservedObject private var railProgress = DDRailProgress.shared

    var body: some View {
        // 简洁 / 极简的推荐页、关注页画进度环；直播没有进度，不画——但占位恒定，切模块时入口位置不动。
        let d = DDRailMetrics.entryDiameter
        let lw = theme.media.progressRingWidth
        return ZStack {
            if show {
                Circle().stroke(fg.opacity(theme.media.progressRingTrackOpacity), lineWidth: lw)
                // 进度弧交给 Core Animation 画：每 0.25s 只改一次 strokeEnd，中间的补间在渲染服务里跑，
                // 不占 App 主线程。以前用 SwiftUI .animation 补间 = 每帧整棵视图重算，
                // 真机分析占主线程约 1/4～1/3。
                DDRingArc(fraction: max(railProgress.fraction, 0.004), color: UIColor(fg), lineWidth: lw)
            }
        }
        .padding(lw / 2)
        .frame(width: d, height: d)
        .allowsHitTesting(false)
        // 里面有 UIKit 视图（进度弧），不合并的话辅助功能/测试只看到内部视图、找不到这颗环
        .accessibilityElement(children: .ignore)
        .accessibilityIdentifier("douyin.module.ring")
        .accessibilityValue(show ? "\(Int(railProgress.fraction * 100))%" : "")
        .accessibilityHidden(!show)
    }
}

enum DDRailMetrics {
    static let entryDiameter: CGFloat = DYRailCapsule.width
}

/// 按住 ≥ threshold 秒算「长按」，抬手前一直保持；不满 threshold 抬手算「单击」。
/// 用 DragGesture(minimumDistance: 0) 自己计时：系统的 onLongPressGesture 达到时长后会自动结束，
/// 无法做到「按住期间一直显示、抬手才消失」。
struct DDPressHold: ViewModifier {
    let threshold: Double
    /// 按满 threshold 秒进入长按（true），长按后抬起（false）
    var onHoldChanged: (Bool) -> Void = { _ in }
    /// 按下 / 抬起（按下立即回调 true，抬起回调 false）
    let onPressChanged: (Bool) -> Void
    /// 按下不满 threshold 秒就抬起（且基本没移动）
    let onTap: () -> Void
    @State private var startedAt: Date?
    @State private var holding = false
    @State private var timer: Task<Void, Never>?

    func body(content: Content) -> some View {
        content.gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard startedAt == nil else { return }
                    startedAt = Date()
                    onPressChanged(true)
                    timer = Task { @MainActor in
                        try? await Task.sleep(nanoseconds: UInt64(threshold * 1_000_000_000))
                        guard !Task.isCancelled, startedAt != nil else { return }
                        holding = true
                        onHoldChanged(true)
                    }
                }
                .onEnded { value in
                    timer?.cancel(); timer = nil
                    let wasHolding = holding
                    let moved = abs(value.translation.width) >= 20 || abs(value.translation.height) >= 20
                    startedAt = nil; holding = false
                    if wasHolding { onHoldChanged(false) }
                    if !wasHolding, !moved {
                        onTap()          // 先开菜单（它会接管标题的显示），再回调抬起
                    }
                    onPressChanged(false)
                })
    }
}

/// 默认模式的顶栏贴物理屏最上沿：整层忽略顶部和左右安全区。
struct DDClassicTopInset: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        if active { content.ignoresSafeArea(edges: [.top, .horizontal]) } else { content }
    }
}

/// 界面模式（更多 → 界面模式）：
/// - classic 默认：顶部「关注/推荐/直播」文字页签 + 原有右侧按钮栏
/// - rail 简洁：页签收进右侧功能栏的圆形模块入口，搜索进该入口的菜单
/// - minimal 极简：同简洁，并且隐藏作者和标题
enum DDChromeMode: String, CaseIterable, Identifiable {
    case classic, rail, minimal, duoClassic
    static let key = "douyin_chrome_mode_v1"
    var id: String { rawValue }
    var title: String {
        switch self { case .classic: "默认"; case .rail: "简洁"; case .minimal: "极简"; case .duoClassic: "经典" }
    }
    var symbol: String {
        switch self { case .classic: "rectangle.topthird.inset.filled"; case .rail: "sidebar.right"; case .minimal: "rectangle"; case .duoClassic: "play.rectangle.on.rectangle" }
    }
    var usesRail: Bool { self == .rail || self == .minimal }
    static var availableCases: [Self] {
        if #available(iOS 27.1, *) { return allCases }
        return [.classic, .rail, .minimal]
    }
    var hidesInfo: Bool { self == .minimal }
}

/// 当前安装的版本号与构建号，读自 Info.plist。
enum DDAppVersion {
    static var display: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "?"
        let b = info?["CFBundleVersion"] as? String ?? "?"
        return "\(v) (\(b))"
    }
}

enum DYTab: CaseIterable { case follow, recommend, live, mango
    /// 首页可见页签（2026-12 用户裁决）：关注 / 直播下线，只留「推荐」，并新增「瓜果」。
    /// follow / live 的 case 保留 —— 关注流与直播间的取数、播放逻辑仍被其它入口复用，
    /// 删 case 会连带改一大片；这里只收敛「首页可见的入口」。
    static let visibleChannels: [DYTab] = [.recommend, .mango]

    var symbol: String {
        switch self {
        case .follow: "heart.fill"
        case .recommend: "play.rectangle"
        case .live: "dot.radiowaves.left.and.right"
        case .mango: "sun.max.fill"
        }
    }

    var title: String {
        switch self {
        case .follow: "关注"
        case .recommend: "推荐"
        case .live: "直播"
        case .mango: "瓜果"
        }
    }

    /// 页签无障碍 id 用（不能再用三元表达式，否则 mango 会落成 live）。
    var accessibilitySlug: String {
        switch self {
        case .follow: "follow"
        case .recommend: "recommend"
        case .live: "live"
        case .mango: "mango"
        }
    }
}

// MARK: - classic-channel-navigation

/// 关注流回来时按作品 ID 恢复，ID 不在当前列表里才落到第一条。
enum DYFollowFeedSelection {
    static func restored(preserved: String?, ids: [String]) -> String? {
        if let preserved, ids.contains(preserved) { return preserved }
        return ids.first
    }
}

/// 经典频道横向拖动。fraction 相对当前页宽度：负值是顺序中的下一频道，正值是上一频道。
struct DYClassicChannelDrag: Equatable {
    var fraction: CGFloat
    var neighbor: DYTab?
    var authorEdge: Bool

    /// 只给经典模式用。枚举本身仍是关注、推荐、直播，避免改到简洁和极简。
    static let order: [DYTab] = [.follow, .live, .recommend]

    static func update(tab: DYTab, translation: CGFloat, width: CGFloat, order: [DYTab] = DYClassicChannelDrag.order) -> DYClassicChannelDrag {
        let width = max(width, 1)
        let raw = translation / width
        let neighbor = Self.neighbor(of: tab, toward: raw, order: order)
        let authorEdge = neighbor == nil && tab == order.last && raw < 0
        let fraction = neighbor == nil ? raw * 0.2 : min(1, max(-1, raw))
        return DYClassicChannelDrag(fraction: fraction, neighbor: neighbor, authorEdge: authorEdge)
    }

    static func neighbor(of tab: DYTab, toward fraction: CGFloat, order: [DYTab] = DYClassicChannelDrag.order) -> DYTab? {
        guard let index = order.firstIndex(of: tab) else { return nil }
        if fraction < 0, index + 1 < order.count { return order[index + 1] }
        if fraction > 0, index > 0 { return order[index - 1] }
        return nil
    }

    /// 松手切页要拖动的最远距离（pt）。手指要滑多远是手的尺度，不该跟着屏幕变宽：
    /// 以前按半屏算，折叠屏外屏（约 466pt 宽）要 233pt，展开内屏（约 950pt 宽）就要 475pt，翻了一倍。
    /// 220pt ≈ 外屏 / Pro Max 竖屏的半屏，窄屏仍按半屏。
    static let maxCommitDistance: CGFloat = 220

    /// 位移或预测落点过半屏（宽屏上限 maxCommitDistance）才切页。预测落点用来接快速轻扫。
    static func commits(translation: CGFloat, predicted: CGFloat, width: CGFloat) -> Bool {
        let threshold = min(max(width, 1) * 0.5, maxCommitDistance)
        return abs(translation) >= threshold || abs(predicted) >= threshold
    }

    /// 推荐页右缘的左滑达到切页距离（同 commits）才打开作者。没达到或被取消时保持原页。
    static func opensAuthor(authorEdge: Bool, translation: CGFloat, predicted: CGFloat, width: CGFloat, cancelled: Bool) -> Bool {
        !cancelled && authorEdge && translation < 0 && commits(translation: translation, predicted: predicted, width: width)
    }
}

// MARK: - classic-channel-navigation-end

// MARK: - 单页

/// 铺满/还原：两枚对角框，统一圆头笔画，不使用粗箭头。
struct DYFitCornerGlyph: Shape {
    var inward: Bool
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let a = rect.width * 0.17, b = rect.width * 0.83
        let leg = rect.width * 0.29
        if inward {
            p.move(to: CGPoint(x: a, y: a + leg)); p.addLine(to: CGPoint(x: a + leg, y: a + leg)); p.addLine(to: CGPoint(x: a + leg, y: a))
            p.move(to: CGPoint(x: b, y: b - leg)); p.addLine(to: CGPoint(x: b - leg, y: b - leg)); p.addLine(to: CGPoint(x: b - leg, y: b))
        } else {
            p.move(to: CGPoint(x: a, y: a + leg)); p.addLine(to: CGPoint(x: a, y: a)); p.addLine(to: CGPoint(x: a + leg, y: a))
            p.move(to: CGPoint(x: b - leg, y: b)); p.addLine(to: CGPoint(x: b, y: b)); p.addLine(to: CGPoint(x: b, y: b - leg))
        }
        return p
    }
}

/// 签名未完成时的提示：带倒计时，让用户知道大概还要等几秒
struct DYSignWaitHint: View {
    @ObservedObject var bridge: DouyinBridge
    let color: Color
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            HStack(spacing: 5) {
                ProgressView().controlSize(.mini)
                Text(Self.text(left: bridge.signSecondsLeft(now: ctx.date)))
                    .font(.caption2).foregroundStyle(color)
                    .monospacedDigit()
            }
        }
        .accessibilityElement(children: .combine)
    }

    static func text(left: Int?) -> String {
        if let left { return "等待签名完成才可以发送评论，约 \(left) 秒后再点发送" }
        return "等待签名完成才可以发送评论，马上就好"
    }
}

/// 进度弧：CAShapeLayer + 隐式动画（补间在渲染服务里跑，不占主线程）
private struct DDRingArc: UIViewRepresentable {
    let fraction: Double
    let color: UIColor
    let lineWidth: CGFloat
    func makeUIView(context: Context) -> DDRingArcView { DDRingArcView() }
    func updateUIView(_ v: DDRingArcView, context: Context) {
        v.shape.strokeColor = color.cgColor
        v.shape.lineWidth = lineWidth
        v.set(fraction)
    }
}

final class DDRingArcView: UIView {
    let shape = CAShapeLayer()
    private var last: Double = -1
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
        backgroundColor = .clear
        shape.fillColor = UIColor.clear.cgColor
        shape.lineCap = .round
        shape.strokeStart = 0
        shape.strokeEnd = 0
        layer.addSublayer(shape)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        shape.frame = bounds
        let r = min(bounds.width, bounds.height) / 2
        // 从 12 点方向顺时针
        shape.path = UIBezierPath(arcCenter: CGPoint(x: bounds.midX, y: bounds.midY), radius: r,
                                  startAngle: -.pi / 2, endAngle: 1.5 * .pi, clockwise: true).cgPath
        CATransaction.commit()
    }
    func set(_ f: Double) {
        let v = CGFloat(max(0, min(1, f)))
        guard Double(v) != last else { return }
        // 往回跳（换条 / 拖动 / 循环）直接到位；往前走 0.25s 线性补间（跟进度更新间隔一致，看起来连续）
        let back = last >= 0 && Double(v) < last
        last = Double(v)
        CATransaction.begin()
        if back { CATransaction.setDisableActions(true) }
        else { CATransaction.setAnimationDuration(0.25); CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .linear)) }
        shape.strokeEnd = v
        CATransaction.commit()
    }
}
