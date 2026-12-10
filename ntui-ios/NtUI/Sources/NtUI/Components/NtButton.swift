// nt-ui::components::button —— 五级按钮。
//
// 与 Rust `crates/nt-ui/src/controls.rs::ButtonVariant` 一一对应：
// primary（主行动，每屏至多一个）/ secondary / tertiary / ghost / text / danger。
// 桌面端用 CSS 渐变 + 内高光做「凸起键」；iOS 端同语义换成材质与描边，
// 触摸目标最小 44pt（HIG），禁用态降不透明度并锁触觉。

import SwiftUI

public struct NtButton: View {
    public enum Variant: Sendable {
        case primary
        case secondary
        case tertiary
        case ghost
        case text
        case danger
    }

    let title: String
    let variant: Variant
    let icon: String?
    let isEnabled: Bool
    let action: () -> Void
    @Environment(\.ntTheme) private var theme

    public init(
        _ title: String,
        variant: Variant = .primary,
        icon: String? = nil,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.variant = variant
        self.icon = icon
        self.isEnabled = isEnabled
        self.action = action
    }

    public var body: some View {
        Button {
            guard isEnabled else { return }
            NtHaptics.play(.light)
            action()
        } label: {
            HStack(spacing: theme.geometry.space2) {
                if let icon {
                    Image(systemName: icon).font(NtType.font(bodyStep, weight: .semibold))
                }
                Text(title).ntText(bodyStep, weight: .semibold, color: textColor)
            }
            .frame(maxWidth: variant == .text ? nil : .infinity)
            .frame(minHeight: 44)
            .padding(.horizontal, horizontalPadding)
        }
        .buttonStyle(NtPressableStyle(theme: theme, fill: .row))
        .background(background)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(border)
        .opacity(isEnabled ? 1 : 0.42)
        .accessibilityLabel(title)
        .accessibilityAddTraits(variant == .primary ? .isButton : [])
        .disabled(!isEnabled)
    }

    // MARK: - 槽位

    private var bodyStep: NtToken.TypeStep { NtToken.Typography.body }

    private var textColor: NtRGBA {
        switch variant {
        case .primary: return theme.contrastText(on: theme.colors.accent)
        case .secondary, .tertiary: return theme.colors.ink
        case .ghost: return theme.colors.inkMuted
        case .text: return theme.accentText(on: theme.colors.surface)
        case .danger: return theme.contrastText(on: theme.colors.stateDanger)
        }
    }

    private var background: some View {
        Group {
            switch variant {
            case .primary:
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(theme.colors.accent.color)
            case .secondary:
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(theme.colors.surfaceRaised.color)
            case .tertiary:
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(theme.colors.hover.color)
            case .ghost, .text:
                Color.clear
            case .danger:
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(theme.colors.stateDanger.color)
            }
        }
    }

    private var border: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(
                variant == .secondary || variant == .tertiary
                    ? theme.colors.hairline.color
                    : .clear,
                lineWidth: theme.geometry.hairline
            )
    }

    private var cornerRadius: CGFloat {
        switch variant {
        case .text: return 0
        default: return theme.geometry.radiusButtonMd
        }
    }

    private var horizontalPadding: CGFloat {
        switch variant {
        case .text: return 0
        case .ghost: return theme.geometry.space2
        default: return theme.geometry.space4
        }
    }
}

/// 圆形图标按钮（导航栏、输入栏用）。触摸目标 44pt。
public struct NtIconButton: View {
    let systemName: String
    let accessibilityLabel: String
    let tint: NtRGBA?
    let size: CGFloat
    /// 测试标识
    let identifier: String?
    let action: () -> Void
    @Environment(\.ntTheme) private var theme

    public init(
        _ systemName: String,
        label: String,
        tint: NtRGBA? = nil,
        size: CGFloat = 20,
        identifier: String? = nil,
        action: @escaping () -> Void
    ) {
        self.systemName = systemName
        self.accessibilityLabel = label
        self.tint = tint
        self.size = size
        self.identifier = identifier
        self.action = action
    }

    public var body: some View {
        Button {
            NtHaptics.play(.light)
            action()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle((tint ?? theme.colors.ink).color)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(NtPressableStyle(theme: theme, fill: .row))
        .accessibilityLabel(accessibilityLabel)
        .accessibilityIdentifier(identifier ?? "")
    }
}
