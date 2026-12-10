// ContrastTests —— The Floor：主题的每一对「文字/底色」必须过 WCAG AA。
//
// 这些断言是设计门的代码化：任何人改 token、改 chat 分区配色，只要有一对
// 掉到阈值以下，测试立刻红。覆盖范围 = 实际会同时出现的组合，不是穷举。
//
// 已知并**接受**的例外（记录在案，不是遗漏）：
//   · clayAccent 原值作为图形/大字号（3.0 门）通过；作为正文用一律走
//     `theme.accentText(on:)`。测试同时断言原值不达 4.5、安全档达标 ——
//     这样「以后 clay 改亮了」会红，提醒重审安全档。

import Testing
@testable import NtUI

@Suite("Contrast floor")
struct ContrastTests {
    let themes: [NtTheme] = [.light, .dark]

    @Test("正文 ink / surface ≥ 4.5")
    func inkOnSurface() {
        for theme in themes {
            let ratio = theme.colors.ink.contrastRatio(with: theme.colors.surface)
            #expect(ratio >= NtA11y.bodyContrastAA, "\(theme.scheme) ink/surface = \(ratio)")
        }
    }

    @Test("次级 inkMuted / surface ≥ 4.5")
    func mutedOnSurface() {
        for theme in themes {
            let ratio = NtA11y.ratio(foreground: theme.colors.inkMuted, background: theme.colors.surface)
            #expect(ratio >= NtA11y.bodyContrastAA, "\(theme.scheme) inkMuted/surface = \(ratio)")
        }
    }

    @Test("ink / surfaceRaised ≥ 4.5")
    func inkOnRaised() {
        for theme in themes {
            let ratio = NtA11y.ratio(foreground: theme.colors.ink, background: theme.colors.surfaceRaised)
            #expect(ratio >= NtA11y.bodyContrastAA, "\(theme.scheme) ink/raised = \(ratio)")
        }
    }

    @Test("焦点环 ≥ 3.0（图形门）")
    func focusRing() {
        for theme in themes {
            let ratio = theme.colors.focusRing.contrastRatio(with: theme.colors.surface)
            #expect(ratio >= NtA11y.graphicContrastAA, "\(theme.scheme) focusRing = \(ratio)")
        }
    }

    @Test("状态色 ≥ 3.0（图形门）")
    func stateColors() {
        for theme in themes {
            let states: [(String, NtRGBA)] = [
                ("success", theme.colors.stateSuccess),
                ("danger", theme.colors.stateDanger),
                ("warning", theme.colors.stateWarning),
                ("info", theme.colors.stateInfo),
                ("attention", theme.colors.stateAttention),
            ]
            for (name, color) in states {
                let ratio = color.contrastRatio(with: theme.colors.surface)
                #expect(ratio >= NtA11y.graphicContrastAA, "\(theme.scheme) state.\(name) = \(ratio)")
            }
        }
    }

    @Test("气泡正文 ≥ 4.5")
    func bubbleText() {
        for theme in themes {
            let incoming = NtA11y.ratio(foreground: theme.chat.incomingText, background: theme.chat.incomingBubble)
            #expect(incoming >= NtA11y.bodyContrastAA, "\(theme.scheme) incoming text = \(incoming)")

            let outgoing = NtA11y.ratio(foreground: theme.chat.outgoingText, background: theme.chat.outgoingBubble)
            #expect(outgoing >= NtA11y.bodyContrastAA, "\(theme.scheme) outgoing text = \(outgoing)")
        }
    }

    @Test("气泡时间戳 ≥ 4.5")
    func bubbleMeta() {
        for theme in themes {
            let incoming = NtA11y.ratio(foreground: theme.chat.incomingMeta, background: theme.chat.incomingBubble)
            #expect(incoming >= NtA11y.bodyContrastAA, "\(theme.scheme) incoming meta = \(incoming)")

            let outgoing = NtA11y.ratio(foreground: theme.chat.outgoingMeta, background: theme.chat.outgoingBubble)
            #expect(outgoing >= NtA11y.bodyContrastAA, "\(theme.scheme) outgoing meta = \(outgoing)")
        }
    }

    @Test("未读角标文字 ≥ 4.5")
    func badge() {
        for theme in themes {
            let ratio = NtA11y.ratio(foreground: theme.chat.unreadBadgeText, background: theme.chat.unreadBadge)
            #expect(ratio >= NtA11y.bodyContrastAA, "\(theme.scheme) badge = \(ratio)")
        }
    }

    @Test("输入框正文与占位 ≥ 4.5")
    func inputText() {
        for theme in themes {
            let text = NtA11y.ratio(foreground: theme.chat.inputText, background: theme.chat.inputField)
            #expect(text >= NtA11y.bodyContrastAA, "\(theme.scheme) input text = \(text)")

            let placeholder = NtA11y.ratio(foreground: theme.chat.inputPlaceholder, background: theme.chat.inputField)
            #expect(placeholder >= NtA11y.bodyContrastAA, "\(theme.scheme) placeholder = \(placeholder)")
        }
    }

    @Test("clay 原值只到图形门，accentText 安全档到正文门")
    func accentTextFallback() {
        for theme in themes {
            let raw = theme.colors.clayAccent.contrastRatio(with: theme.colors.surface)
            // clay 至少在图形门内；亮色档不达正文门（这正是要安全档的原因）
            #expect(raw >= NtA11y.graphicContrastAA, "\(theme.scheme) clay 图形门不达标")

            let safe = theme.accentText(on: theme.colors.surface)
            let ratio = NtA11y.ratio(foreground: safe, background: theme.colors.surface)
            #expect(ratio >= NtA11y.bodyContrastAA, "\(theme.scheme) accentText = \(safe.hex) (\(ratio))")
        }
    }

    @Test("亮色 clay 原值不达正文门（安全档存在的理由）")
    func lightClayFailsBody() {
        let theme = NtTheme.light
        let raw = theme.colors.clayAccent.contrastRatio(with: theme.colors.surface)
        #expect(raw < NtA11y.bodyContrastAA, "clay 改亮了？重审 accentText 安全档与这条断言")
    }

    @Test("颜色数学基准值")
    func paletteMath() {
        let black = NtRGBA(r: 0, g: 0, b: 0)
        let white = NtRGBA(r: 1, g: 1, b: 1)
        #expect(abs(black.contrastRatio(with: white) - 21) < 0.01)
        #expect(abs(white.contrastRatio(with: white) - 1) < 0.001)
    }

    @Test("hex 往返与非法输入")
    func hexRoundTrip() {
        #expect(NtRGBA.token("#1C1C1C1F").hex == "#1C1C1C1F")
        #expect(NtRGBA.token("#FFFFFF").hex == "#FFFFFF")
        #expect(NtRGBA(hex: "#GGGGGG") == nil)
        #expect(NtRGBA(hex: "12345") == nil)
    }

    @Test("source-over 合成")
    func compositing() {
        let halfBlack = NtRGBA(r: 0, g: 0, b: 0, a: 0.5)
        let white = NtRGBA(r: 1, g: 1, b: 1)
        let blended = halfBlack.composited(over: white)
        #expect(abs(blended.r - 0.5) < 0.001)
        #expect(abs(blended.a - 1) < 0.001)
    }
}
