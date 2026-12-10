// NtGeneratedTokens.swift —— 生成物，勿手改。
//
// 真源：crates/neo-design-tokens (Rust) → app/macos/desktop/neox/design-tokens.json
// 再生成：python3 app/ios/mobile/scripts/gen_tokens.py --write
// 对账：  python3 app/ios/mobile/scripts/gen_tokens.py --check
//      + NtUITests/TokenParityTests（逐槽位断言）
//
// 纪律（与 Rust 侧 L1 门同源）：本文件是 Primitive 层。组件只许消费
// `NtTheme`（Semantic 层）；直引本文件即第二套值，判红。

import Foundation

public enum NtToken {
    /// design-tokens.json 的 schema 版本
    public static let schema = 1
    /// canonical json 的 sha256（对账锚点）
    public static let digest = "66394132b475b4c0"

    // MARK: - Primitive · 语义色（路由到 NtTheme 后才可用）

    public enum Palette {
        public enum Light {
            public static let surface = "#FFFFFF"
            public static let ink = "#1C1C1C"
            public static let accent = "#1C1C1C"
            public static let clay_accent = "#D97757"
            public static let accent_active = "#1C1C1C"
            public static let hairline = "#1C1C1C1F"
            public static let hover = "#1C1C1C0F"
            public static let state_success = "#00854A"
            public static let state_danger = "#CD2834"
            public static let state_warning = "#AA6300"
            public static let state_info = "#0B6DD3"
            public static let state_attention = "#B83A0A"
            public static let focus_ring = "#1E86FC"
            public static let overlay_scrim = "#00000080"
            public static let surface_raised = "#F2F2F2"
            public static let ink_muted = "#1C1C1CAD"
        }

        public enum Dark {
            public static let surface = "#0A0A0A"
            public static let ink = "#F5F5F5"
            public static let accent = "#F5F5F5"
            public static let clay_accent = "#D97757"
            public static let accent_active = "#F5F5F5"
            public static let hairline = "#F5F5F51A"
            public static let hover = "#F5F5F50A"
            public static let state_success = "#00BA69"
            public static let state_danger = "#FF6463"
            public static let state_warning = "#E28600"
            public static let state_info = "#4D9BFF"
            public static let state_attention = "#F47A3F"
            public static let focus_ring = "#1884FC"
            public static let overlay_scrim = "#000000B2"
            public static let surface_raised = "#232323"
            public static let ink_muted = "#F5F5F5A8"
        }
    }

    // MARK: - Primitive · 品牌渐变（模式无关）

    public enum Gradient {
        public static let nucleus: [String] = ["#E8F0FA", "#0071E3", "#0056B3"]
    }

    // MARK: - Primitive · 几何 / 间距 / 动效

    public enum Radius {
        public static let frame: Double = 12
        public static let bubble: Double = 22
        public static let panel: Double = 12
        public static let button_sm: Double = 8
        public static let button_md: Double = 10
        public static let button_lg: Double = 12
        /// 结构分隔线（retina 上 = 1 物理 px）
        public static let hairline: Double = 0.5
    }

    public enum Space {
        public static let s1: Double = 4
        public static let s2: Double = 8
        public static let s4: Double = 16
        public static let s6: Double = 24
        public static let s8: Double = 32
        public static let s12: Double = 48
    }

    public enum Motion {
        public static let tap_ms: Double = 70
        public static let snap_ms: Double = 120
        public static let panel_ms: Double = 300
        public static let login_enter_ms: Double = 400
        public static let ball_breath_ms: Double = 2400
        public static let ball_orbit_ms: Double = 9000
        public static let ball_scale: Double = 1.06
        public static let ball_hue_deg: Double = 12
    }

    // MARK: - Primitive · 字号阶 / 缓动

    public struct TypeStep: Sendable, Equatable {
        public let name: String
        public let size: Double
        public let lineHeight: Double
        public let trackingEm: Double
    }

    public enum Typography {
        public static let caption = TypeStep(name: "caption", size: 11, lineHeight: 16, trackingEm: 0)
        public static let label = TypeStep(name: "label", size: 12, lineHeight: 16, trackingEm: 0)
        public static let bodySm = TypeStep(name: "body-sm", size: 13, lineHeight: 18, trackingEm: 0)
        public static let body = TypeStep(name: "body", size: 14, lineHeight: 20, trackingEm: 0)
        public static let bodyLg = TypeStep(name: "body-lg", size: 15, lineHeight: 22, trackingEm: 0)
        public static let heading3 = TypeStep(name: "heading3", size: 17, lineHeight: 24, trackingEm: -0.008)
        public static let heading2 = TypeStep(name: "heading2", size: 22, lineHeight: 28, trackingEm: -0.012)
        public static let heading1 = TypeStep(name: "heading1", size: 26, lineHeight: 32, trackingEm: -0.015)
        public static let display = TypeStep(name: "display", size: 32, lineHeight: 40, trackingEm: -0.02)
        public static let scale: [TypeStep] = [caption, label, bodySm, body, bodyLg, heading3, heading2, heading1, display]
    }

    /// cubic-bezier 控制点（x1, y1, x2, y2）。消费方：NtMotion.animation(for:)
    public enum Ease {
        public static let easeOut: [Double] = [0, 0, 0.2, 1]
        public static let easeOutStrong: [Double] = [0.22, 1, 0.36, 1]
        public static let easeIn: [Double] = [0.4, 0, 1, 1]
        public static let easeInOut: [Double] = [0.4, 0, 0.2, 1]
        public static let easeSpring: [Double] = [0.34, 1.56, 0.64, 1]
    }
}
