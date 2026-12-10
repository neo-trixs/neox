// nt-ui::color —— 颜色原语。
//
// 对应 Rust `crates/neo-design-tokens/src/nt_color.rs`：那边是 hex 常量 +
// 对比度断言，这边是 hex → 可运算的 RGBA。SwiftUI 的 Color 不能做混合、
// 合成、对比度计算，所以所有 token 先落到 NtRGBA 再转 Color。
//
// 支持 CSS 八位写法 `#RRGGBBAA`（设计 token 里 hairline/overlayScrim 就是
// 这种），以及六位 `#RRGGBB`。

import SwiftUI

/// sRGB 颜色值（0...1 线性存浮点）。`Sendable`：可跨 actor 传。
public struct NtRGBA: Sendable, Equatable, Hashable {
    public let r: Double
    public let g: Double
    public let b: Double
    public let a: Double

    public init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = Self.clamp(r)
        self.g = Self.clamp(g)
        self.b = Self.clamp(b)
        self.a = Self.clamp(a)
    }

    /// 解析 `#RRGGBB` / `#RRGGBBAA` / `RRGGBB` / `RRGGBBAA`。
    /// 非法输入返回 nil —— 不静默兜底成黑色（兜底会把 token 打错变成看不见的 bug）。
    public init?(hex raw: String) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6 || s.count == 8, s.allSatisfy({ $0.isHexDigit }),
              let value = UInt64(s, radix: 16)
        else { return nil }
        if s.count == 6 {
            self.init(
                r: Double((value >> 16) & 0xFF) / 255,
                g: Double((value >> 8) & 0xFF) / 255,
                b: Double(value & 0xFF) / 255,
                a: 1
            )
        } else {
            self.init(
                r: Double((value >> 24) & 0xFF) / 255,
                g: Double((value >> 16) & 0xFF) / 255,
                b: Double((value >> 8) & 0xFF) / 255,
                a: Double(value & 0xFF) / 255
            )
        }
    }

    /// 生成物里的 token 一定是合法的；非法时用洋红暴露，而不是黑。
    public static func token(_ hex: String) -> NtRGBA {
        NtRGBA(hex: hex) ?? NtRGBA(r: 1, g: 0, b: 1, a: 1)
    }

    private static func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }

    // MARK: - 运算

    /// alpha 合成：`self` 压在 `backdrop` 上（CSS 的 source-over）。
    /// 半透明 hairline / scrim 必须在背景上算实色，否则对比度门算的是空气。
    public func composited(over backdrop: NtRGBA) -> NtRGBA {
        let outA = a + backdrop.a * (1 - a)
        guard outA > 0 else { return NtRGBA(r: 0, g: 0, b: 0, a: 0) }
        return NtRGBA(
            r: (r * a + backdrop.r * backdrop.a * (1 - a)) / outA,
            g: (g * a + backdrop.g * backdrop.a * (1 - a)) / outA,
            b: (b * a + backdrop.b * backdrop.a * (1 - a)) / outA,
            a: outA
        )
    }

    /// 线性插值（t=0 self，t=1 other）。
    public func mixed(with other: NtRGBA, t: Double) -> NtRGBA {
        let k = Self.clamp(t)
        return NtRGBA(
            r: r + (other.r - r) * k,
            g: g + (other.g - g) * k,
            b: b + (other.b - b) * k,
            a: a + (other.a - a) * k
        )
    }

    public func withAlpha(_ alpha: Double) -> NtRGBA {
        NtRGBA(r: r, g: g, b: b, a: alpha)
    }

    // MARK: - WCAG

    /// 相对亮度（WCAG 2.x 公式）。
    public var relativeLuminance: Double {
        func channel(_ c: Double) -> Double {
            c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(r) + 0.7152 * channel(g) + 0.0722 * channel(b)
    }

    /// 对比度比值（1...21）。正文 AA 门 = 4.5，大字/图形 = 3.0。
    public func contrastRatio(with other: NtRGBA) -> Double {
        let l1 = relativeLuminance
        let l2 = other.relativeLuminance
        let hi = max(l1, l2)
        let lo = min(l1, l2)
        return (hi + 0.05) / (lo + 0.05)
    }

    // MARK: - 输出

    public var color: Color {
        Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }

    /// 在给定底色上对比度最高的黑/白前景（保留输入 alpha）。
    /// 用于「色块上的文字」这类无法预先写死前景色的场景（角标、按钮）。
    public static func bestForeground(on background: NtRGBA, alpha: Double = 1) -> NtRGBA {
        let white = NtRGBA(r: 1, g: 1, b: 1, a: alpha)
        let nearBlack = NtRGBA(r: 0.11, g: 0.11, b: 0.11, a: alpha)
        return background.contrastRatio(with: white) >= background.contrastRatio(with: nearBlack)
            ? white
            : nearBlack
    }

    /// 调试/快照用：`#RRGGBBAA`（大写入库，与 token 写法一致）。
    public var hex: String {
        let ri = Int((r * 255).rounded())
        let gi = Int((g * 255).rounded())
        let bi = Int((b * 255).rounded())
        let ai = Int((a * 255).rounded())
        if ai == 255 {
            return String(format: "#%02X%02X%02X", ri, gi, bi)
        }
        return String(format: "#%02X%02X%02X%02X", ri, gi, bi, ai)
    }
}

public extension Color {
    /// 便捷：从 token hex 直接造色（组件内请走 NtTheme，不要直引 hex）。
    init(ntHex hex: String) {
        self = NtRGBA.token(hex).color
    }
}
