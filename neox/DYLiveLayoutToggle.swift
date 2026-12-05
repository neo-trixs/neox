import SwiftUI
import UIKit
import Combine
import AVFoundation


// MARK: - live-layout-toggle
enum DYLiveLayoutToggleRole: Equatable {
    case hidden
    case enterImmersive
    case restoreSplit
}

struct DYLiveLayoutTogglePlacement: Equatable {
    var role: DYLiveLayoutToggleRole
    var frame: CGRect
}

enum DYLiveLayoutToggle {
    static let spacing: CGFloat = 12
    static let controlSize = CGSize(width: 72, height: 36)
    static let returnHeight: CGFloat = 40
    static let returnLeading: CGFloat = 18
    static let composerHeight: CGFloat = 44
    static let composerMaxWidth: CGFloat = 420

    /// statusHidden：进直播间后时间 / 信号已隐藏，头部贴到顶上（外屏右上的摄像头由右边距让开）
    static func returnTopInset(paneMinY: CGFloat, compact: Bool, statusHidden: Bool = false) -> CGFloat {
        if paneMinY > 24 { return 12 }
        if statusHidden { return 16 }
        return compact ? 64 : 70
    }

    /// 手动整屏只跟着当时那一种分屏。换成另一种分屏、竖屏或不支持时取消。
    static func manualApplies(active: Bool, anchored: DYLiveAdaptiveLayout, eligible: DYLiveAdaptiveLayout) -> Bool {
        active && anchored == eligible && eligible != .existing
    }

    static func place(
        eligible: DYLiveAdaptiveLayout,
        manual: Bool,
        bounds: CGRect,
        interaction: CGRect,
        compact: Bool,
        safeBottom: CGFloat,
        safeTrailing: CGFloat,
        keyboardOverlap: CGFloat,
        entered: Bool
    ) -> DYLiveLayoutTogglePlacement {
        guard eligible == .layoutA || eligible == .layoutB else {
            return DYLiveLayoutTogglePlacement(role: .hidden, frame: .zero)
        }
        if manual {
            return DYLiveLayoutTogglePlacement(
                role: .restoreSplit,
                frame: restoreFrame(bounds: bounds, compact: compact, safeBottom: safeBottom, safeTrailing: safeTrailing, keyboardOverlap: keyboardOverlap))
        }
        let frame = eligible == .layoutA
            ? layoutAFrame(interaction: interaction, compact: compact, safeTrailing: safeTrailing)
            : layoutBFrame(interaction: interaction, compact: compact, safeBottom: safeBottom, safeTrailing: safeTrailing, entered: entered)
        return DYLiveLayoutTogglePlacement(role: .enterImmersive, frame: frame)
    }

    private static func trailingInset(compact: Bool, safeTrailing: CGFloat) -> CGFloat {
        max(compact ? 82 : 18, safeTrailing)
    }

    private static func layoutAFrame(interaction: CGRect, compact: Bool, safeTrailing: CGFloat) -> CGRect {
        let trailing = trailingInset(compact: compact, safeTrailing: safeTrailing)
        return CGRect(
            x: interaction.maxX - trailing - controlSize.width,
            y: interaction.minY + spacing,
            width: controlSize.width,
            height: controlSize.height)
    }

    private static func layoutBFrame(
        interaction: CGRect,
        compact: Bool,
        safeBottom: CGFloat,
        safeTrailing: CGFloat,
        entered: Bool
    ) -> CGRect {
        guard entered else {
            return layoutBPreviewFrame(interaction: interaction, compact: compact, safeBottom: safeBottom, safeTrailing: safeTrailing)
        }
        let top = returnTopInset(paneMinY: interaction.minY, compact: compact)
        return CGRect(
            x: interaction.minX + returnLeading,
            y: interaction.minY + top + returnHeight + spacing,
            width: controlSize.width,
            height: controlSize.height)
    }

    /// 预览还没有进房「返回」。整屏改放右窗格右下，避开进入按钮。
    private static func layoutBPreviewFrame(
        interaction: CGRect,
        compact: Bool,
        safeBottom: CGFloat,
        safeTrailing: CGFloat
    ) -> CGRect {
        let trailing = trailingInset(compact: compact, safeTrailing: safeTrailing)
        let bottom = DYLiveKeyboardLayout.bottomPadding(safeBottom: safeBottom, keyboardOverlap: 0)
        var frame = CGRect(
            x: interaction.maxX - trailing - controlSize.width,
            y: interaction.maxY - bottom - controlSize.height,
            width: controlSize.width,
            height: controlSize.height)
        let entry = previewEntryFrame(interaction: interaction, safeBottom: safeBottom)
        if frame.intersects(entry) {
            frame.origin.y = entry.minY - spacing - controlSize.height
        }
        return frame
    }

    private static func previewEntryFrame(interaction: CGRect, safeBottom: CGFloat) -> CGRect {
        let bottom = max(safeBottom, 12) + 24
        let width = min(168, max(0, interaction.width - 40))
        return CGRect(
            x: interaction.minX + 20,
            y: interaction.maxY - bottom - 44,
            width: width,
            height: 44)
    }

    private static func restoreFrame(
        bounds: CGRect,
        compact: Bool,
        safeBottom: CGFloat,
        safeTrailing: CGFloat,
        keyboardOverlap: CGFloat
    ) -> CGRect {
        let trailing = trailingInset(compact: compact, safeTrailing: safeTrailing)
        let bottom = DYLiveKeyboardLayout.bottomPadding(safeBottom: safeBottom, keyboardOverlap: keyboardOverlap)
        var frame = CGRect(
            x: bounds.maxX - trailing - controlSize.width,
            y: bounds.maxY - bottom - controlSize.height,
            width: controlSize.width,
            height: controlSize.height)
        let composer = composerFrame(bounds: bounds, compact: compact, safeBottom: safeBottom, safeTrailing: safeTrailing, keyboardOverlap: keyboardOverlap)
        if frame.intersects(composer) {
            frame.origin.y = composer.minY - spacing - controlSize.height
        }
        return frame
    }

    private static func composerFrame(
        bounds: CGRect,
        compact: Bool,
        safeBottom: CGFloat,
        safeTrailing: CGFloat,
        keyboardOverlap: CGFloat
    ) -> CGRect {
        let leading = returnLeading
        let trailing = trailingInset(compact: compact, safeTrailing: safeTrailing)
        let bottom = DYLiveKeyboardLayout.bottomPadding(safeBottom: safeBottom, keyboardOverlap: keyboardOverlap)
        let available = max(0, bounds.width - leading - trailing)
        return CGRect(
            x: bounds.minX + leading,
            y: bounds.maxY - bottom - composerHeight,
            width: min(composerMaxWidth, available),
            height: composerHeight)
    }

    /// 布局 A 的模块圆钮放在下窗格右下。边距沿用分屏按钮的 12pt，再加安全区。
    /// 窗格太矮、右下角会压住「整屏」或「进入直播间」时，先上移，再改到「整屏」左侧。
    static func layoutAModuleFrame(
        interaction: CGRect,
        button: CGSize,
        compact: Bool,
        safeBottom: CGFloat,
        safeTrailing: CGFloat
    ) -> CGRect {
        let margin = spacing
        let width = max(0, button.width)
        let height = max(0, button.height)
        var frame = CGRect(
            x: interaction.maxX - max(0, safeTrailing) - margin - width,
            y: interaction.maxY - max(0, safeBottom) - margin - height,
            width: width,
            height: height)
        frame.origin.x = clamped(frame.origin.x, min: interaction.minX + margin, max: interaction.maxX - margin - width)
        frame.origin.y = clamped(frame.origin.y, min: interaction.minY + margin, max: interaction.maxY - margin - height)
        let entry = previewEntryFrame(interaction: interaction, safeBottom: safeBottom)
        if frame.intersects(entry) {
            let lifted = entry.minY - spacing - height
            if lifted >= interaction.minY + margin { frame.origin.y = lifted }
        }
        let toggle = layoutAFrame(interaction: interaction, compact: compact, safeTrailing: safeTrailing)
        if frame.intersects(toggle) {
            let lifted = toggle.minY - spacing - height
            if lifted >= interaction.minY + margin {
                frame.origin.y = lifted
            } else {
                let beside = toggle.minX - spacing - width
                if beside >= interaction.minX + margin { frame.origin.x = beside }
            }
        }
        frame.origin.x = clamped(frame.origin.x, min: interaction.minX + margin, max: interaction.maxX - margin - width)
        frame.origin.y = clamped(frame.origin.y, min: interaction.minY + margin, max: interaction.maxY - margin - height)
        return frame
    }

    private static func clamped(_ value: CGFloat, min lower: CGFloat, max upper: CGFloat) -> CGFloat {
        guard upper >= lower else { return lower }
        return min(max(value, lower), upper)
    }
}
// MARK: - live-layout-toggle-end

// MARK: - live-keyboard-layout
enum DYLiveKeyboardLayout {
    /// 只计算贴住视口底边的键盘。悬浮键盘不顶起分页。
    static func overlap(viewportMinY: CGFloat, viewportMaxY: CGFloat, keyboardMinY: CGFloat, keyboardMaxY: CGFloat) -> CGFloat {
        guard keyboardMaxY >= viewportMaxY - 1 else { return 0 }
        let covered = min(viewportMaxY, keyboardMaxY) - max(viewportMinY, keyboardMinY)
        guard covered > 0 else { return 0 }
        return min(covered, max(0, viewportMaxY - viewportMinY))
    }

    /// 键盘收起时保留原来的底部留白；弹出后评论栏贴在键盘上沿，不再叠加安全区。
    static func bottomPadding(safeBottom: CGFloat, keyboardOverlap: CGFloat) -> CGFloat {
        let resting = max(safeBottom, 12) + 12
        guard keyboardOverlap > 1 else { return resting }
        return keyboardOverlap + 12
    }
}

/// 只在键盘占用期间关掉分页 ScrollView 的自动 inset。收起后恢复系统 inset，避免平时把页面顶进状态栏。
struct DYLivePagingKeyboardLock: UIViewRepresentable {
    var locked: Bool

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        let locked = locked
        DispatchQueue.main.async { apply(locked, from: uiView) }
    }

    private func apply(_ locked: Bool, from view: UIView) {
        var ancestor = view.superview
        while let current = ancestor {
            if let scroll = current as? UIScrollView {
                let behavior: UIScrollView.ContentInsetAdjustmentBehavior = locked ? .never : .automatic
                if scroll.contentInsetAdjustmentBehavior != behavior {
                    scroll.contentInsetAdjustmentBehavior = behavior
                }
                scroll.automaticallyAdjustsScrollIndicatorInsets = !locked
                return
            }
            ancestor = current.superview
        }
    }
}
// MARK: - live-keyboard-layout-end

struct DYLiveCategories: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    let selection: DYLiveZone?
    let onSelect: (DYLiveZone?) -> Void
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130))], spacing: 14) {
                    ForEach([nil] + DYLiveZone.all.map(Optional.some), id: \.self) { zone in
                        Button { onSelect(zone) } label: {
                            HStack {
                                Text(zone?.name ?? "推荐直播").font(.subheadline)
                                if selection == zone { Image(systemName: "checkmark").font(.caption) }
                            }
                            .frame(maxWidth: .infinity).frame(height: 46)
                            .foregroundStyle(Color.primary)
                            .ddGlassCapsule()
                        }.buttonStyle(.plain)
                    }
                }.padding(20)
            }
            .navigationTitle("直播分类").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("live.categories.close")
                }
            }
        }
    }
}
