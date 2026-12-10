// MediaTests —— 图片消息的几何纪律。
//
// 图片消息最容易出的两类 bug 都由本文件的断言挡住：
// 1. **加载前没尺寸** → 图片一到，整段记录跳动（这里断言占位尺寸确定且稳定）；
// 2. **极端长宽比撑破气泡** → 竖长图把聊天区顶没（这里断言比例被夹紧）。

import CoreGraphics
import Foundation
import Testing
@testable import NtUI

@Suite("Media bubbles")
struct MediaTests {
    @Test("横图按容器宽度比例出尺寸")
    func landscape() {
        let size = NtMediaMetrics.photoSize(containerWidth: 390, aspectRatio: 4.0 / 3.0)
        #expect(size.width == (390 * 0.76).rounded())
        #expect(abs(size.height - size.width / (4.0 / 3.0)) < 2)
    }

    @Test("极端竖图（手机长截图）被高度上限夹住")
    func tallImageClamped() {
        // 9:19.5 ≈ 0.46 → 夹到 0.5，并触发高度上限 1.2×容器宽
        let size = NtMediaMetrics.photoSize(containerWidth: 390, aspectRatio: 9.0 / 19.5)
        #expect(size.height == (390 * 1.2).rounded())
        #expect(size.width == (size.height * 0.5).rounded())
        #expect(size.width < 390 * 0.76)
    }

    @Test("竖图比例夹紧区间生效")
    func aspectFloor() {
        let size = NtMediaMetrics.photoSize(containerWidth: 390, aspectRatio: 0.1)
        #expect(size.height / size.width <= NtMediaMetrics.maxHeightRatio / NtMediaMetrics.minAspectRatio + 0.01)
    }

    @Test("极端横图被宽度上限夹住")
    func wideImageClamped() {
        let size = NtMediaMetrics.photoSize(containerWidth: 390, aspectRatio: 9.0)
        #expect(size.width == (390 * 0.76).rounded())
        #expect(size.height > 0)
    }

    @Test("非法比例不崩且退到下限")
    func invalidRatio() {
        let zero = NtPhotoPayload(aspectRatio: 0, placeholder: .token("#333333"), accessibilityDescription: "x")
        #expect(zero.aspectRatio >= 0.1)
        let size = NtMediaMetrics.photoSize(containerWidth: 390, aspectRatio: zero.aspectRatio)
        #expect(size.width > 0 && size.height > 0)
    }

    @Test("尺寸在不同容器下单调缩放（无跳变）")
    func monotonic() {
        var previous: CGSize = .zero
        for width in stride(from: CGFloat(280), through: 900, by: 40) {
            let size = NtMediaMetrics.photoSize(containerWidth: width, aspectRatio: 1.5)
            #expect(size.width >= previous.width)
            previous = size
        }
    }

    @Test("媒体消息参与分组（与文本同一套 neighbor 规则）")
    func groupsWithText() {
        let base = Date()
        let text = NtChatMessage(id: "1", authorId: "u", authorName: "u", isOutgoing: false, text: "看图", date: base)
        let photo = NtChatMessage(
            id: "2", authorId: "u", authorName: "u", isOutgoing: false, text: "", date: base.addingTimeInterval(20),
            photo: NtPhotoPayload(aspectRatio: 1, placeholder: .token("#222222"), accessibilityDescription: "图")
        )
        let entries = NtTranscript.build(messages: [text, photo], dayLabel: { _ in "今天" })
            .filter { $0.kind == .message }
        #expect(entries.count == 2)
        #expect(entries[0].neighbors == .first, "文本是组首")
        #expect(entries[1].neighbors == .last, "图片是组末（带尾巴）")
    }

    @Test("媒体气泡可构造（亮/暗 × 收/发）")
    @MainActor
    func construct() {
        for theme in [NtTheme.light, NtTheme.dark] {
            for outgoing in [true, false] {
                let photo = NtPhotoPayload(
                    aspectRatio: 1.6, placeholder: NtRGBA.token("#2A3B4D"),
                    accessibilityDescription: "示意图", caption: "说明"
                )
                let message = NtChatMessage(
                    id: "p", authorId: "u", authorName: "u", isOutgoing: outgoing,
                    text: "", date: Date(), photo: photo
                )
                _ = NtMediaBubble(
                    message: message, photo: photo, neighbors: .single,
                    corners: .canonical(theme: theme), containerWidth: 390
                ).ntTheme(theme)
            }
        }
    }
}
