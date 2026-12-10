//
//  DYDesignTokens.swift
//  全 App 一套设计语言：圆角、间距、字号、语义色只在这里定义。
//
//  为什么必须有这一层：这几轮改下来，同一件东西在不同页面各有各的数 ——
//  发现页卡片 16、设置行 12、面板 18；同一个"次要文字"有的用 .secondary、有的写 #8E8E93、
//  有的用 presentation 的 tone。用户的原话是「样式主题外观都要保持一套语言设计风格」，
//  那就得有个地方能回答"我们的圆角是几"。改一次，全站跟着变。
//
//  规矩（判据 scripts/test_design_language.py 会查）：
//   1. 新增视图用这里的 token，不写裸数字/裸十六进制；
//   2. 颜色走语义（textPrimary / textSecondary / cardFill / glassStroke …），不写具体色值；
//   3. 深浅两套由 SwiftUI 的语义色/材质自动处理，token 只描述"角色"。
//

import SwiftUI

enum DYDesign {
    // MARK: - 形状
    enum Radius {
        /// 列表行里的图标块 / 小徽标
        static let small: CGFloat = 10
        /// 卡片、按钮、设置分组
        static let card: CGFloat = 16
        /// 大面板 / 弹层
        static let panel: CGFloat = 20
        /// 胶囊
        static let capsule: CGFloat = 999
    }

    // MARK: - 间距（4 的倍数，别再出现 6.25 这种）
    enum Space {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        /// 页面左右边距：所有一级页面都用它，标题和内容才对得齐
        static let page: CGFloat = 16
    }

    // MARK: - 字号 / 字重
    enum Font {
        static let pageTitle = SwiftUI.Font.system(size: 28, weight: .bold)
        static let sectionTitle = SwiftUI.Font.system(size: 13, weight: .semibold)
        static let rowTitle = SwiftUI.Font.system(size: 16, weight: .medium)
        static let cardTitle = SwiftUI.Font.system(size: 15, weight: .semibold)
        static let body = SwiftUI.Font.system(size: 14)
        static let caption = SwiftUI.Font.system(size: 12)
        static let tiny = SwiftUI.Font.system(size: 11)
    }

    // MARK: - 语义色（深浅由系统语义色/材质负责，这里只说角色）
    enum Palette {
        static let textPrimary = Color.primary
        static let textSecondary = Color.secondary
        /// 卡片/行的底：跟随系统分组背景，深浅模式自动切换
        static let cardFill = Color(.secondarySystemGroupedBackground)
        static let pageFill = Color(.systemGroupedBackground)
        /// 液态玻璃描边：深浅两套。
        /// 深色下纯白 0.12 会显得"发灰"（黑底把白边衬成脏灰），所以 dark 提到 0.18；
        /// 亮色下 0.18 又太抢，回 0.12。这就是"深色玻璃校色"的全部内容。
        static var glassStroke: Color {
            Color(UIColor { trait in
                trait.userInterfaceStyle == .dark
                    ? UIColor.white.withAlphaComponent(0.18)
                    : UIColor.white.withAlphaComponent(0.12)
            })
        }

        /// 玻璃面本身的染色：深色下压一点黑，避免材质在纯黑背景上反而"提亮"成一团雾
        static var glassTint: Color {
            Color(UIColor { trait in
                trait.userInterfaceStyle == .dark
                    ? UIColor.black.withAlphaComponent(0.28)
                    : UIColor.white.withAlphaComponent(0.06)
            })
        }
        /// 压在媒体上的字（固定黑遮罩/渐变上，两种模式都白）
        static let onMedia = Color.white
        static let onMediaSecondary = Color.white.opacity(0.78)
        static let danger = Color.red
        static let success = Color.green
        /// 外部平台的品牌色（只在"账号列表"里表示"这是哪个平台"用，不参与界面主色）
        static let brandBilibili = Color(hex: 0xFB7299)
        static let brandDouyin = Color.pink
    }

    // MARK: - 玻璃的"两种料" + 手感（参考 Liquid Glass 的 play material / spring ζ 0.42）

    /// 材质只有两种：clear（透）与 frosted（磨砂）。不要第三种模糊半径 ——
    /// 参考实现就是这么定的：料是枚举，不是连续参数（连续参数迟早调出六种玻璃）。
    enum GlassMaterial {
        case clear
        case frosted

        var value: Material {
            switch self {
            case .clear: return .ultraThinMaterial
            case .frosted: return .thinMaterial
            }
        }
    }

    /// 手感：按下微缩、抬起用 spring 回弹。ζ 取 0.42（参考实现的 hover 阻尼），
    /// 偏脆、不像橡皮，符合玻璃被手指压下去的物理直觉。
    enum Feel {
        static let spring = Animation.spring(response: 0.42, dampingFraction: 0.42)
        static let pressScale: CGFloat = 0.97
    }

    /// 按压反馈：所有"可按的东西"统一走它（玻璃按下去要有一点点形变）。
    struct Swell: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .scaleEffect(configuration.isPressed ? Feel.pressScale : 1.0)
                .animation(Feel.spring, value: configuration.isPressed)
        }
    }

    // MARK: - 液玻璃（Mac 语言）

    /// 页面底：材质 + 微弱明暗渐变。用材质而不是纯色，是为了让底下的内容"透过一点点"，
    /// 这是液态玻璃的**唯一**来源；纯色再怎么调也调不出这层感觉。
    struct GlassBackdrop: View {
        var body: some View {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(colors: [Color.white.opacity(0.10), Color.clear,
                                        Color.black.opacity(0.06)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
            .ignoresSafeArea()
        }
    }

    /// 行/卡片底：玻璃材质 + 细描边。列表里用它替换 secondarySystemGroupedBackground。
    struct GlassRow: View {
        var radius: CGFloat = Radius.card
        var body: some View {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Palette.glassStroke, lineWidth: 0.5))
        }
    }

    /// 弹层/浮层统一玻璃：材质 + 染色 + 描边，圆角走 token。
    /// 之所以要染色：`ultraThinMaterial` 在纯黑背景上会偏亮、在纯白上偏灰，
    /// 两层叠一起才稳（这也是深色校色的另一半）。
    struct GlassSheet: ViewModifier {
        var radius: CGFloat = DYDesign.Radius.panel
        func body(content: Content) -> some View {
            content
                .background(.ultraThinMaterial,
                            in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .background(Palette.glassTint,
                            in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Palette.glassStroke, lineWidth: 0.5))
        }
    }

    /// 导航栏统一玻璃（iOS 16 起可用）
    struct GlassBar: ViewModifier {
        func body(content: Content) -> some View {
            content.toolbarBackground(.ultraThinMaterial, for: .navigationBar)
        }
    }

    // MARK: - 常用组合（少写字就少走样）
    /// 卡片底 + 圆角 + 细描边，一行写完
    static func card(_ radius: CGFloat = Radius.card) -> some ViewModifier {
        CardChrome(radius: radius)
    }

    struct CardChrome: ViewModifier {
        let radius: CGFloat
        func body(content: Content) -> some View {
            content
                .background(Palette.cardFill, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Palette.glassStroke, lineWidth: 0.5))
        }
    }
}
