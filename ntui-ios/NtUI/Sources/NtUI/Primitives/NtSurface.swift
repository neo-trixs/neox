// nt-ui::surface —— 表面/描边/投影/按压态。
//
// 对应 Rust `crates/nt-ui/src/surface.rs`（桌面走 CSS 五层材质）。iOS 侧
// 用同一套语言但换成 SwiftUI 原语：
//   ① 填充（surface / surfaceRaised）
//   ② 0.5pt hairline 描边（= 桌面 --hairline-px）
//   ③ 接触影（1pt）+ 弥散影（8pt），暗色下减半（暗背景上阴影不可见，只有晕）
//   ④ 按压态：底色换成 ink 6% 叠层 + 轻微缩放（Telegram 列表按压是 0.96）
//
// 反 AI-slop 纪律（与桌面 sloplint 门同源）：不使用渐变玻璃/彩色投影；
// 层级靠 hairline + 极小阴影表达。

import SwiftUI

public struct NtSurfaceStyle: Sendable {
    public enum Level: Sendable {
        /// 页面底：无描边无影，就是 surface
        case canvas
        /// 卡片/面板：raised 底 + hairline
        case panel
        /// 浮层（弹窗/菜单）：panel + 投影
        case floating
        /// 输入框/搜索条：raised 底，无描边（Telegram 输入框处理）
        case field
    }

    public let level: Level
    public let cornerRadius: CGFloat
    public let theme: NtTheme

    public init(level: Level, cornerRadius: CGFloat? = nil, theme: NtTheme) {
        self.level = level
        self.theme = theme
        self.cornerRadius = cornerRadius ?? theme.geometry.radiusPanel
    }

    public var fill: Color {
        switch level {
        case .canvas, .panel, .floating: return theme.colors.surfaceRaised.color
        case .field: return theme.colors.hover.color
        }
    }

    public var strokeColor: Color {
        switch level {
        case .canvas, .field: return .clear
        default: return theme.colors.hairline.color
        }
    }

    public var strokeWidth: CGFloat {
        switch level {
        case .canvas, .field: return 0
        default: return theme.geometry.hairline
        }
    }
}

/// 面板底：填充 + 描边 + 阴影（一层封装，避免每个卡片手写 4 行修饰器）。
public struct NtPanelBackground: ViewModifier {
    let style: NtSurfaceStyle

    public func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                    .fill(style.fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
                    .strokeBorder(style.strokeColor, lineWidth: style.strokeWidth)
            )
            .shadow(
                color: .black.opacity(style.level == .floating ? (style.theme.isDark ? 0.28 : 0.10) : 0),
                radius: style.level == .floating ? 18 : 0,
                x: 0,
                y: style.level == .floating ? 6 : 0
            )
    }
}

public extension View {
    func ntPanel(
        _ level: NtSurfaceStyle.Level = .panel,
        radius: CGFloat? = nil,
        theme: NtTheme
    ) -> some View {
        modifier(NtPanelBackground(style: NtSurfaceStyle(level: level, cornerRadius: radius, theme: theme)))
    }

    /// 结构分隔线：0.5pt，按 token 上色（不是 Color.gray.opacity(...)）。
    func ntHairline(theme: NtTheme, axis: Axis = .horizontal) -> some View {
        overlay(alignment: axis == .horizontal ? .bottom : .leading) {
            Rectangle()
                .fill(theme.colors.hairline.color)
                .frame(
                    width: axis == .vertical ? theme.geometry.hairline : nil,
                    height: axis == .horizontal ? theme.geometry.hairline : nil
                )
        }
    }
}

// MARK: - 按压态

/// 按压反馈：底色叠层 + 缩放。Telegram 列表按压是缩放 0.96 + 高亮，
/// 这里把两者都做成 theme 驱动（减弱动态时只保留高亮，不缩放）。
public struct NtPressableStyle: ButtonStyle {
    public enum Fill: Sendable {
        /// 整行/整卡片按压：ink 6% 叠层
        case row
        /// 独立实体（气泡、媒体）：缩放
        case lift
    }

    let theme: NtTheme
    let fill: Fill
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(theme: NtTheme, fill: Fill = .row) {
        self.theme = theme
        self.fill = fill
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                Rectangle()
                    .fill(configuration.isPressed && fill == .row ? theme.pressedFill.color : .clear)
            )
            .scaleEffect(configuration.isPressed && fill == .lift && !reduceMotion ? 0.97 : 1)
            .animation(
                reduceMotion
                    ? nil
                    : .timingCurve(0.22, 1, 0.36, 1, duration: theme.motion.tapMs / 1000),
                value: configuration.isPressed
            )
    }
}

// MARK: - 触觉反馈

/// 触觉反馈：iOS 用 UIFeedbackGenerator；其他平台无声（无 #if 分支的调用点）。
///
/// 吸收 Telegram `Display/HapticFeedback.swift` 的分级：
/// selection（滚动档位/开关）· light（按压）· medium（发送/到达）·
/// success/warning/error（结果态）。
public enum NtHaptics {
    public enum Kind: Sendable {
        case selection
        case light
        case medium
        case heavy
        case success
        case warning
        case error
    }

    /// @MainActor：UIKit 的反馈生成器在新 SDK 里是 MainActor 隔离的。
    @MainActor
    public static func play(_ kind: Kind) {
        #if canImport(UIKit) && os(iOS)
        switch kind {
        case .selection:
            UISelectionFeedbackGenerator().selectionChanged()
        case .light:
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        case .medium:
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        case .heavy:
            UIImpactFeedbackGenerator(style: .heavy).impactOccurred()
        case .success:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warning:
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .error:
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        }
        #else
        _ = kind
        #endif
    }
}
