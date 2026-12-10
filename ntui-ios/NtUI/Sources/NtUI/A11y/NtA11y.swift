// nt-ui::a11y —— 无障碍门（The Floor 的 iOS 落点）。
//
// 吸收 hallmark「The Floor 永不放行」+ Telegram 的无障碍实践：
// 1. **对比度**：正文 ≥ 4.5，大字（≥18.66pt 加粗 / ≥24pt 常规）≥ 3.0，
//    图形/焦点环 ≥ 3.0。token 组合在 TokenParityTests / ContrastTests 里逐对断言；
// 2. **触摸目标**：可点元素 ≥ 44×44pt（HIG）；
// 3. **减弱动态**：位移类动画关掉（不是缩小）；
// 4. **动态字体**：字号只从 NtType 取，随系统缩放，正文上限 1.6×；
// 5. **朗读顺序**：气泡合成一个元素（作者 + 内容 + 时间 + 状态），
//    不让 VoiceOver 逐个念时间戳和勾。

import SwiftUI

public enum NtA11y {
    /// HIG 最小触摸目标
    public static let minimumTarget: CGFloat = 44

    /// 正文 AA 阈值
    public static let bodyContrastAA: Double = 4.5
    /// 大字 AA 阈值
    public static let largeTextContrastAA: Double = 3.0
    /// 图形/焦点环阈值
    public static let graphicContrastAA: Double = 3.0

    public enum Use: Sendable {
        case body
        case largeText
        case graphic

        public var threshold: Double {
            switch self {
            case .body: return NtA11y.bodyContrastAA
            case .largeText, .graphic: return NtA11y.largeTextContrastAA
            }
        }
    }

    /// 前台色压在某背景上（先做 alpha 合成）后是否达标。
    public static func passes(foreground: NtRGBA, background: NtRGBA, use: Use = .body) -> Bool {
        foreground.composited(over: background).contrastRatio(with: background) >= use.threshold
    }

    public static func ratio(foreground: NtRGBA, background: NtRGBA) -> Double {
        foreground.composited(over: background).contrastRatio(with: background)
    }

    /// 让前景尽量达标：不够就朝「更黑/更白」推，最多 12 次二分。
    public static func bestEffortForeground(
        _ foreground: NtRGBA,
        background: NtRGBA,
        use: Use = .body
    ) -> NtRGBA {
        guard !passes(foreground: foreground, background: background, use: use) else {
            return foreground
        }
        let anchor: NtRGBA = background.relativeLuminance > 0.5
            ? NtRGBA(r: 0, g: 0, b: 0, a: foreground.a)
            : NtRGBA(r: 1, g: 1, b: 1, a: foreground.a)
        var candidate = foreground
        for step in 1...12 {
            let t = Double(step) / 12.0
            candidate = foreground.mixed(with: anchor, t: t)
            if passes(foreground: candidate, background: background, use: use) {
                return candidate
            }
        }
        return anchor
    }
}

// MARK: - 视图辅助

public extension View {
    /// 保证最小触摸目标（视觉尺寸可以小，命中区不能小）。
    func ntMinimumTarget(_ size: CGFloat = NtA11y.minimumTarget) -> some View {
        frame(minWidth: size, minHeight: size)
            .contentShape(Rectangle())
    }

    /// 把若干子元素合成一个 VoiceOver 元素，并给一个整句标签。
    func ntAccessibilityGroup(_ label: String) -> some View {
        accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
    }
}

// MARK: - 空状态

/// 空状态：Telegram 空列表不用插画，用「一句说明 + 一个动作」。
public struct NtEmptyState: View {
    let systemImage: String
    let title: String
    let message: String
    let actionTitle: String?
    let action: (() -> Void)?
    /// 动作按钮的测试标识
    let actionIdentifier: String?
    @Environment(\.ntTheme) private var theme

    public init(
        systemImage: String,
        title: String,
        message: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil,
        actionIdentifier: String? = nil
    ) {
        self.systemImage = systemImage
        self.title = title
        self.message = message
        self.actionTitle = actionTitle
        self.action = action
        self.actionIdentifier = actionIdentifier
    }

    public var body: some View {
        VStack(spacing: theme.geometry.space4) {
            Image(systemName: systemImage)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(theme.colors.inkMuted.color)
                .accessibilityHidden(true)

            VStack(spacing: theme.geometry.space1) {
                Text(title)
                    .ntText(NtToken.Typography.heading3, weight: .semibold, color: theme.colors.ink)
                Text(message)
                    .ntText(NtToken.Typography.bodySm, color: theme.colors.inkMuted)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("empty-state-message")
            }

            if let actionTitle, let action {
                NtButton(actionTitle, variant: .secondary, action: action)
                    .frame(maxWidth: 220)
                    .accessibilityIdentifier(actionIdentifier ?? "")
            }
        }
        .padding(theme.geometry.space8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
