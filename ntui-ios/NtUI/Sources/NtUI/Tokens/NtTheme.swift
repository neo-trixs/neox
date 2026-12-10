// nt-ui::theme —— Semantic 层（iOS）。
//
// 对应 Rust `crates/nt-ui/src/theme.rs`：那边把 `neo-design-tokens` 的语义
// 槽位纯投射成桌面端 Theme；这边把同一份 `design-tokens.json`（生成物
// NtToken）投射成 SwiftUI 可消费的 NtTheme。
//
// 两层模型不变：NtToken = Primitive，NtTheme = Semantic。组件只碰 NtTheme。
//
// 吸收 Telegram-iOS `PresentationTheme` 的三件事（都在本文件落地）：
// 1. **主题是数据**（Codable）：主题可被用户覆盖、可随壁纸推导，而非编译期常量；
// 2. **一档主题 = 一整套槽位**：颜色/几何/动效在一个结构体里整体替换，
//    SwiftUI 侧靠 EnvironmentKey 下发，不散落 @AppStorage；
// 3. **surface 之外还有 message/nav/input 等分区**：分区语义比单个颜色名稳，
//    换皮肤时改分区不改组件。

import SwiftUI

/// 主题档：跟随系统 / 亮 / 暗。
public enum NtThemeMode: String, Sendable, CaseIterable, Codable {
    case system
    case light
    case dark

    public var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

public struct NtTheme: Sendable, Equatable {
    // MARK: - 语义色

    public struct Colors: Sendable, Equatable {
        public let surface: NtRGBA
        public let surfaceRaised: NtRGBA
        public let ink: NtRGBA
        public let inkMuted: NtRGBA
        public let accent: NtRGBA
        public let accentActive: NtRGBA
        public let clayAccent: NtRGBA
        public let hairline: NtRGBA
        public let hover: NtRGBA
        public let stateSuccess: NtRGBA
        public let stateDanger: NtRGBA
        public let stateWarning: NtRGBA
        public let stateInfo: NtRGBA
        public let stateAttention: NtRGBA
        public let focusRing: NtRGBA
        public let overlayScrim: NtRGBA

        /// 逐槽位字典：L1 门（TokenParityTests）用它对齐 JSON，避免漏槽。
        public var byToken: [String: NtRGBA] {
            [
                "surface": surface,
                "ink": ink,
                "accent": accent,
                "clay_accent": clayAccent,
                "accent_active": accentActive,
                "hairline": hairline,
                "hover": hover,
                "state_success": stateSuccess,
                "state_danger": stateDanger,
                "state_warning": stateWarning,
                "state_info": stateInfo,
                "state_attention": stateAttention,
                "focus_ring": focusRing,
                "overlay_scrim": overlayScrim,
                "surface_raised": surfaceRaised,
                "ink_muted": inkMuted,
            ]
        }
    }

    // MARK: - 几何

    public struct Geometry: Sendable, Equatable {
        public let radiusFrame: CGFloat
        public let radiusBubble: CGFloat
        public let radiusPanel: CGFloat
        public let radiusButtonSm: CGFloat
        public let radiusButtonMd: CGFloat
        public let radiusButtonLg: CGFloat
        /// 结构分隔线：0.5pt（retina 上 = 1 物理 px）
        public let hairline: CGFloat

        public let space1: CGFloat
        public let space2: CGFloat
        public let space4: CGFloat
        public let space6: CGFloat
        public let space8: CGFloat
        public let space12: CGFloat
    }

    // MARK: - 动效

    public struct Motion: Sendable, Equatable {
        /// 按压反馈时长 ms
        public let tapMs: Double
        /// 面板/导航快照 ms
        public let snapMs: Double
        /// 浮层展开 ms
        public let panelMs: Double
        /// 登录/入场 ms
        public let enterMs: Double
    }

    // MARK: - 分区（Telegram 式：颜色按用途分区，组件读分区不读色名）

    /// 聊天区语义：气泡/画布/元信息/输入栏。换皮肤时只改这里。
    public struct Chat: Sendable, Equatable {
        public let canvas: NtRGBA
        /// 对方（incoming）气泡底色与文字色
        public let incomingBubble: NtRGBA
        public let incomingText: NtRGBA
        /// 自己（outgoing）气泡底色与文字色
        public let outgoingBubble: NtRGBA
        public let outgoingText: NtRGBA
        /// 气泡内时间戳/已读等元信息
        public let incomingMeta: NtRGBA
        public let outgoingMeta: NtRGBA
        /// 日期分隔胶囊
        public let dateSeparator: NtRGBA
        public let dateSeparatorText: NtRGBA
        /// 输入栏、附件按钮、发送键
        public let inputBackground: NtRGBA
        public let inputField: NtRGBA
        public let inputText: NtRGBA
        public let inputPlaceholder: NtRGBA
        public let sendButton: NtRGBA
        public let sendButtonDisabled: NtRGBA
        /// 未读角标
        public let unreadBadge: NtRGBA
        public let unreadBadgeText: NtRGBA
        /// 正在输入 / 在线点
        public let presenceOnline: NtRGBA
    }

    public let scheme: NtThemeMode
    public let colors: Colors
    public let geometry: Geometry
    public let motion: Motion
    public let chat: Chat
    /// 品牌三色渐变（模式无关）
    public let nucleusGradient: [NtRGBA]

    // MARK: - 构造

    public init(
        scheme: NtThemeMode,
        colors: Colors,
        geometry: Geometry,
        motion: Motion,
        chat: Chat,
        nucleusGradient: [NtRGBA]
    ) {
        self.scheme = scheme
        self.colors = colors
        self.geometry = geometry
        self.motion = motion
        self.chat = chat
        self.nucleusGradient = nucleusGradient
    }

    /// 正典主题：全部槽位来自生成物 NtToken（无第二套值）。
    public static func core(_ mode: NtThemeMode) -> NtTheme {
        let isDark = mode == .dark
        let palette = isDark ? darkColors : lightColors
        let geometry = Geometry(
            radiusFrame: CGFloat(NtToken.Radius.frame),
            radiusBubble: CGFloat(NtToken.Radius.bubble),
            radiusPanel: CGFloat(NtToken.Radius.panel),
            radiusButtonSm: CGFloat(NtToken.Radius.button_sm),
            radiusButtonMd: CGFloat(NtToken.Radius.button_md),
            radiusButtonLg: CGFloat(NtToken.Radius.button_lg),
            hairline: CGFloat(NtToken.Radius.hairline),
            space1: CGFloat(NtToken.Space.s1),
            space2: CGFloat(NtToken.Space.s2),
            space4: CGFloat(NtToken.Space.s4),
            space6: CGFloat(NtToken.Space.s6),
            space8: CGFloat(NtToken.Space.s8),
            space12: CGFloat(NtToken.Space.s12)
        )
        let motion = Motion(
            tapMs: NtToken.Motion.tap_ms,
            snapMs: NtToken.Motion.snap_ms,
            panelMs: NtToken.Motion.panel_ms,
            enterMs: NtToken.Motion.login_enter_ms
        )
        let badge = isDark ? NtRGBA.token("#4D9BFF") : NtRGBA.token("#0B6DD3")
        let chat = Chat(
            canvas: palette.surface,
            incomingBubble: isDark ? NtRGBA.token("#232323") : NtRGBA.token("#F2F2F2"),
            incomingText: palette.ink,
            outgoingBubble: isDark ? NtRGBA.token("#0B5FA5") : NtRGBA.token("#1C1C1C"),
            outgoingText: isDark ? NtRGBA.token("#F5F5F5") : NtRGBA.token("#FFFFFF"),
            incomingMeta: palette.inkMuted,
            // 0.85 而非 0.72：暗色下 0.72 在 outgoing 蓝底上只有 3.9:1，不到正文 AA
            outgoingMeta: (isDark ? NtRGBA.token("#F5F5F5") : NtRGBA.token("#FFFFFF")).withAlpha(0.85),
            dateSeparator: palette.surfaceRaised,
            dateSeparatorText: palette.inkMuted,
            inputBackground: palette.surface,
            inputField: palette.surfaceRaised,
            inputText: palette.ink,
            inputPlaceholder: palette.inkMuted,
            sendButton: palette.accent,
            sendButtonDisabled: palette.inkMuted.withAlpha(0.35),
            unreadBadge: badge,
            // 白字在浅蓝 (#4D9BFF) 上只有 2.8:1 —— 按底色取最优前景
            unreadBadgeText: NtRGBA.bestForeground(on: badge),
            presenceOnline: palette.stateSuccess
        )
        return NtTheme(
            scheme: mode,
            colors: palette,
            geometry: geometry,
            motion: motion,
            chat: chat,
            nucleusGradient: NtToken.Gradient.nucleus.map(NtRGBA.token)
        )
    }

    public static let light = NtTheme.core(.light)
    public static let dark = NtTheme.core(.dark)

    /// 按系统外观取档。
    public static func automatic(for colorScheme: ColorScheme) -> NtTheme {
        colorScheme == .dark ? .dark : .light
    }

    // MARK: - 便捷派生（组件内部用，避免各行自己 mixed/withAlpha）

    /// 卡片/单元格按下态底色。
    public var pressedFill: NtRGBA { colors.ink.withAlpha(0.06) }

    /// 在任意底色上取对比度最高的前景（白 or 近黑）。
    /// 用途：条形按钮/角标内的文字，不靠「浅色皮肤就白字」这种假设。
    public func contrastText(on background: NtRGBA) -> NtRGBA {
        NtRGBA.bestForeground(on: background)
    }

    /// clay 强调色作为**文字**用时的安全档：正典 clay (#D97757) 在白底只有
    /// 3.1:1（图形达标、正文不达标）。正文场景一律走本函数，自动压暗到 AA。
    public func accentText(on background: NtRGBA) -> NtRGBA {
        NtA11y.bestEffortForeground(colors.clayAccent, background: background, use: .body)
    }

    /// 分隔线（在 surface 上合成后的实色，用于非 SwiftUI 绘制路径）。
    public var hairlineOnSurface: NtRGBA { colors.hairline.composited(over: colors.surface) }

    public var isDark: Bool { scheme == .dark }
}

// MARK: - 亮/暗静态槽位（从生成物解析，一次）

public extension NtTheme {
    static let lightColors = NtTheme.Colors(
        surface: NtRGBA.token(NtToken.Palette.Light.surface),
        surfaceRaised: NtRGBA.token(NtToken.Palette.Light.surface_raised),
        ink: NtRGBA.token(NtToken.Palette.Light.ink),
        inkMuted: NtRGBA.token(NtToken.Palette.Light.ink_muted),
        accent: NtRGBA.token(NtToken.Palette.Light.accent),
        accentActive: NtRGBA.token(NtToken.Palette.Light.accent_active),
        clayAccent: NtRGBA.token(NtToken.Palette.Light.clay_accent),
        hairline: NtRGBA.token(NtToken.Palette.Light.hairline),
        hover: NtRGBA.token(NtToken.Palette.Light.hover),
        stateSuccess: NtRGBA.token(NtToken.Palette.Light.state_success),
        stateDanger: NtRGBA.token(NtToken.Palette.Light.state_danger),
        stateWarning: NtRGBA.token(NtToken.Palette.Light.state_warning),
        stateInfo: NtRGBA.token(NtToken.Palette.Light.state_info),
        stateAttention: NtRGBA.token(NtToken.Palette.Light.state_attention),
        focusRing: NtRGBA.token(NtToken.Palette.Light.focus_ring),
        overlayScrim: NtRGBA.token(NtToken.Palette.Light.overlay_scrim)
    )

    static let darkColors = NtTheme.Colors(
        surface: NtRGBA.token(NtToken.Palette.Dark.surface),
        surfaceRaised: NtRGBA.token(NtToken.Palette.Dark.surface_raised),
        ink: NtRGBA.token(NtToken.Palette.Dark.ink),
        inkMuted: NtRGBA.token(NtToken.Palette.Dark.ink_muted),
        accent: NtRGBA.token(NtToken.Palette.Dark.accent),
        accentActive: NtRGBA.token(NtToken.Palette.Dark.accent_active),
        clayAccent: NtRGBA.token(NtToken.Palette.Dark.clay_accent),
        hairline: NtRGBA.token(NtToken.Palette.Dark.hairline),
        hover: NtRGBA.token(NtToken.Palette.Dark.hover),
        stateSuccess: NtRGBA.token(NtToken.Palette.Dark.state_success),
        stateDanger: NtRGBA.token(NtToken.Palette.Dark.state_danger),
        stateWarning: NtRGBA.token(NtToken.Palette.Dark.state_warning),
        stateInfo: NtRGBA.token(NtToken.Palette.Dark.state_info),
        stateAttention: NtRGBA.token(NtToken.Palette.Dark.state_attention),
        focusRing: NtRGBA.token(NtToken.Palette.Dark.focus_ring),
        overlayScrim: NtRGBA.token(NtToken.Palette.Dark.overlay_scrim)
    )
}

// MARK: - Environment 下发

private struct NtThemeKey: EnvironmentKey {
    static let defaultValue = NtTheme.light
}

private struct NtThemeModeKey: EnvironmentKey {
    static let defaultValue = NtThemeMode.system
}

public extension EnvironmentValues {
    var ntTheme: NtTheme {
        get { self[NtThemeKey.self] }
        set { self[NtThemeKey.self] = newValue }
    }

    var ntThemeMode: NtThemeMode {
        get { self[NtThemeModeKey.self] }
        set { self[NtThemeModeKey.self] = newValue }
    }
}

public extension View {
    /// 显式指定主题（预览/截图/单测用）。
    func ntTheme(_ theme: NtTheme) -> some View {
        environment(\.ntTheme, theme)
    }

    /// 按用户档位自动解析主题：system 跟随 colorScheme，light/dark 强制。
    /// 这是 App 根部唯一入口，子视图不要各自再算一遍。
    func ntThemed(_ mode: NtThemeMode = .system) -> some View {
        modifier(NtThemeAutoModifier(mode: mode))
    }
}

private struct NtThemeAutoModifier: ViewModifier {
    let mode: NtThemeMode
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let resolved: NtTheme = {
            switch mode {
            case .system: return NtTheme.automatic(for: colorScheme)
            case .light: return .light
            case .dark: return .dark
            }
        }()
        content
            .environment(\.ntTheme, resolved)
            .environment(\.ntThemeMode, mode)
            .preferredColorScheme(mode == .system ? nil : (mode == .dark ? .dark : .light))
    }
}
