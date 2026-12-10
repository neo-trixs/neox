// nt-ui::type —— 字号阶 + 动态字体。
//
// Rust 侧 `crates/neo-design-tokens/src/nt_type_scale.rs` 给的是 9 档正典
// （caption 11 … display 32）；这里把它接到 iOS 的 Dynamic Type：
// 基准值是设计值，实际渲染按用户「文字大小」设置缩放，行高与字距同步缩放。
//
// 纪律：字号只从 NtType 取，不在视图里写字面量 size。（sloplint 同类门：
// 离档字号 = 视觉漂移源。）

import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

public enum NtType {
    /// 9 档正典（生成物）。
    public static let scale: [NtToken.TypeStep] = NtToken.Typography.scale

    /// 取档位（按名字，调试/播放器用）。
    public static func step(_ name: String) -> NtToken.TypeStep? {
        scale.first { $0.name == name }
    }

    /// 字号：按当前 Dynamic Type 缩放后的 pt 值。
    public static func size(_ step: NtToken.TypeStep, scaled: Bool = true) -> CGFloat {
        let base = CGFloat(step.size)
        guard scaled else { return base }
        return NtScaled.size(base, relativeTo: textStyle(for: step))
    }

    /// 行高：随字号同比缩放（保持设计比例，避免大字号下行距塌成一行）。
    public static func lineHeight(_ step: NtToken.TypeStep, scaled: Bool = true) -> CGFloat {
        let ratio = step.lineHeight / max(step.size, 1)
        return size(step, scaled: scaled) * CGFloat(ratio)
    }

    /// 字距：em → pt。
    public static func tracking(_ step: NtToken.TypeStep, scaled: Bool = true) -> CGFloat {
        size(step, scaled: scaled) * CGFloat(step.trackingEm)
    }

    /// SwiftUI 字体。
    public static func font(
        _ step: NtToken.TypeStep,
        weight: Font.Weight = .regular,
        scaled: Bool = true
    ) -> Font {
        .system(size: size(step, scaled: scaled), weight: weight)
    }

    /// 设计档 → 系统语义档（供 UIFontMetrics 正确定标）。
    static func textStyle(for step: NtToken.TypeStep) -> Font.TextStyle {
        switch step.size {
        case ..<12.5: return .caption2
        case ..<14: return .footnote
        case ..<15.5: return .subheadline
        case ..<17: return .callout
        case ..<19: return .body
        case ..<23: return .title3
        case ..<27: return .title2
        default: return .title
        }
    }
}

/// Dynamic Type 缩放（iOS 用 UIFontMetrics，其他平台恒等 —— 桌面不做缩放）。
public enum NtScaled {
    public static func size(_ base: CGFloat, relativeTo style: Font.TextStyle) -> CGFloat {
        #if canImport(UIKit)
        let metrics = UIFontMetrics(forTextStyle: uiTextStyle(style))
        return metrics.scaledValue(for: base)
        #else
        _ = style
        return base
        #endif
    }

    #if canImport(UIKit)
    static func uiTextStyle(_ style: Font.TextStyle) -> UIFont.TextStyle {
        switch style {
        case .largeTitle: return .largeTitle
        case .title: return .title1
        case .title2: return .title2
        case .title3: return .title3
        case .headline: return .headline
        case .subheadline: return .subheadline
        case .body: return .body
        case .callout: return .callout
        case .footnote: return .footnote
        case .caption: return .caption1
        case .caption2: return .caption2
        @unknown default: return .body
        }
    }
    #endif

    /// 字号缩放上限：正文不允许超过设计值 1.6 倍（再大就换布局，不硬撑）。
    public static func clamped(_ value: CGFloat, design: CGFloat, maxScale: CGFloat = 1.6) -> CGFloat {
        min(value, design * maxScale)
    }
}

// MARK: - 文本样式修饰器

/// 一行把字号阶、字重、颜色、行高、字距钉在一起。
///
/// 用法：`Text("hi").ntText(.body, color: theme.colors.ink)`
public struct NtTextStyleModifier: ViewModifier {
    let step: NtToken.TypeStep
    let weight: Font.Weight
    let color: NtRGBA?
    let lineSpacing: CGFloat

    public func body(content: Content) -> some View {
        content
            .font(NtType.font(step, weight: weight))
            .tracking(NtType.tracking(step))
            .lineSpacing(lineSpacing)
            .foregroundStyle(color?.color ?? .primary)
    }
}

public extension View {
    func ntText(
        _ step: NtToken.TypeStep,
        weight: Font.Weight = .regular,
        color: NtRGBA? = nil,
        lineSpacing: CGFloat = 0
    ) -> some View {
        modifier(NtTextStyleModifier(step: step, weight: weight, color: color, lineSpacing: lineSpacing))
    }
}

// MARK: - 动效（Reduce Motion 感知）

/// 动效 token → Animation。
///
/// 吸收 Telegram 的纪律：动画时长来自主题槽位，且「减弱动态」开启时
/// 一律退化为瞬时（不是缩小幅度 —— 晃动的本质是位移，缩幅度仍然动）。
public struct NtMotionKit: Sendable {
    public let theme: NtTheme

    public init(theme: NtTheme) { self.theme = theme }

    public var tap: Double { theme.motion.tapMs / 1000 }
    public var snap: Double { theme.motion.snapMs / 1000 }
    public var panel: Double { theme.motion.panelMs / 1000 }
    public var enter: Double { theme.motion.enterMs / 1000 }

    public func animation(_ duration: Double, reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .timingCurve(
            NtToken.Ease.easeOutStrong[0],
            NtToken.Ease.easeOutStrong[1],
            NtToken.Ease.easeOutStrong[2],
            NtToken.Ease.easeOutStrong[3],
            duration: duration
        )
    }

    /// 弹性：Telegram 导航 pop 的手感（欠阻尼，回弹一次即停）。
    public func spring(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : .interpolatingSpring(stiffness: 320, damping: 30)
    }
}
