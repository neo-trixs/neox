// BubbleCornersTests —— 气泡合并几何（与 Telegram 数值对账）。
//
// 这组断言是「两端一致」的锚：Rust 桌面侧与 Swift iOS 侧对同样的邻居
// 关系必须算出同样的四角半径，否则同一个后端消息在两端长得不一样。
//
// 命名说明：Telegram 的 `ChatMessageBackgroundMergeType` 按「边」命名
// （.Top/.Bottom），几何却按「位置」—— 我们改成位置命名（first/last/
// middle），并在此表里逐项核对与 Telegram `messageBubbleArguments` 的数值
// 相等，避免命名差异掩盖几何差异。

import CoreGraphics
import Testing
@testable import NtUI

@Suite("Bubble corners")
struct BubbleCornersTests {
    let corners = NtBubbleCorners(mainRadius: 22, auxiliaryRadius: 8)

    // MARK: - 与 Telegram 的逐项对账（出方向，未镜像）

    @Test("single 对账 Telegram .None")
    func singleMatchesTelegramNone() {
        // .None: TL=22 TR=22 BL=22 BR=22, tail
        let r = corners.radii(incoming: false, neighbors: .single)
        #expect(r.topLeading == 22)
        #expect(r.topTrailing == 22)
        #expect(r.bottomLeading == 22)
        #expect(r.bottomTrailing == 22)
        #expect(r.drawTail)
    }

    @Test("first 对账 Telegram .Top（无尾，BR 收小）")
    func firstMatchesTelegramTop() {
        let r = corners.radii(incoming: false, neighbors: .first)
        #expect(r.topLeading == 22)
        #expect(r.topTrailing == 22)
        #expect(r.bottomLeading == 22)
        #expect(r.bottomTrailing == 8)
        #expect(!r.drawTail)
    }

    @Test("middle 对账 Telegram .Both（右侧两角都收）")
    func middleMatchesTelegramBoth() {
        let r = corners.radii(incoming: false, neighbors: .middle)
        #expect(r.topTrailing == 8)
        #expect(r.bottomTrailing == 8)
        #expect(r.topLeading == 22)
        #expect(r.bottomLeading == 22)
        #expect(!r.drawTail)
    }

    @Test("last 对账 Telegram .Bottom（有尾，TR 收小）")
    func lastMatchesTelegramBottom() {
        let r = corners.radii(incoming: false, neighbors: .last)
        #expect(r.topTrailing == 8)
        #expect(r.topLeading == 22)
        #expect(r.bottomTrailing == 22)
        #expect(r.drawTail)
    }

    @Test("side 对账 Telegram .Side（底部两角都收）")
    func sideMatchesTelegramSide() {
        let r = corners.radii(incoming: false, neighbors: .side)
        #expect(r.topLeading == 22)
        #expect(r.topTrailing == 22)
        #expect(r.bottomLeading == 8)
        #expect(r.bottomTrailing == 8)
        #expect(!r.drawTail)
    }

    @Test("extracted 对账 Telegram .Extracted（全主圆角、无尾）")
    func extractedMatchesTelegramExtracted() {
        let r = corners.radii(incoming: false, neighbors: .extracted)
        #expect(r.maxRadius == 22)
        #expect(!r.drawTail)
    }

    // MARK: - 镜像与开关

    @Test("incoming 是 outgoing 的左右镜像")
    func mirrors() {
        for neighbors in [NtBubbleNeighbors.single, .first, .middle, .last, .side] {
            let incoming = corners.radii(incoming: true, neighbors: neighbors)
            let outgoing = corners.radii(incoming: false, neighbors: neighbors)
            #expect(incoming.topLeading == outgoing.topTrailing)
            #expect(incoming.topTrailing == outgoing.topLeading)
            #expect(incoming.bottomLeading == outgoing.bottomTrailing)
            #expect(incoming.bottomTrailing == outgoing.bottomLeading)
            #expect(incoming.drawTail == outgoing.drawTail)
        }
    }

    @Test("关掉合并 = 每条都是完整胶囊（但仍保留尾巴规则）")
    func mergeDisabled() {
        let noMerge = NtBubbleCorners(mainRadius: 22, auxiliaryRadius: 8, mergeBubbleCorners: false)
        let r = noMerge.radii(incoming: false, neighbors: .middle)
        #expect(r.topTrailing == 22)
        #expect(r.bottomTrailing == 22)
        #expect(noMerge.radii(incoming: false, neighbors: .last).drawTail)
    }

    @Test("关掉尾巴")
    func tailsDisabled() {
        let noTails = NtBubbleCorners(mainRadius: 22, auxiliaryRadius: 8, hasTails: false)
        for neighbors in [NtBubbleNeighbors.single, .last] {
            #expect(!noTails.radii(incoming: true, neighbors: neighbors).drawTail)
        }
    }

    // MARK: - 位置推导

    @Test("位置推导（hasAbove/hasBelow）")
    func positionDerivation() {
        #expect(NtBubbleNeighbors(hasAbove: true, hasBelow: true) == .middle)
        #expect(NtBubbleNeighbors(hasAbove: true, hasBelow: false) == .last)
        #expect(NtBubbleNeighbors(hasAbove: false, hasBelow: true) == .first)
        #expect(NtBubbleNeighbors(hasAbove: false, hasBelow: false) == .single)
        #expect(NtBubbleNeighbors(hasAbove: false, hasBelow: false, side: true) == .side)
    }

    @Test("正典圆角来自 token")
    func canonical() {
        let canonical = NtBubbleCorners.canonical(theme: .light)
        #expect(canonical.mainRadius == NtTheme.light.geometry.radiusBubble)
        #expect(canonical.auxiliaryRadius < canonical.mainRadius)
        #expect(canonical.auxiliaryRadius >= 6)
    }

    @Test("CSS 顺序 TL TR BR BL")
    func cssOrder() {
        let r = NtBubbleRadii(topLeading: 22, topTrailing: 8, bottomLeading: 22, bottomTrailing: 8, drawTail: false)
        #expect(r.cssBorderRadius == "22px 8px 8px 22px")
    }

    @Test("矢量路径落在 rect 内，尾巴只外扩 tailWidth")
    func pathBounds() {
        let rect = CGRect(x: 0, y: 0, width: 200, height: 44)
        for incoming in [true, false] {
            let radii = corners.radii(incoming: incoming, neighbors: .single)
            let shape = NtBubbleShape(radii: radii, incoming: incoming)
            let box = shape.path(in: rect).boundingRect
            #expect(box.minX >= -8)
            #expect(box.minY >= -1)
            #expect(box.maxX <= rect.maxX + 8)
            #expect(box.maxY <= rect.maxY + 1)
            #expect(shape.tailOutset > 0)
        }
    }

    @Test("组中间/组首不产生尾巴外扩")
    func noTailNoOutset() {
        for neighbors in [NtBubbleNeighbors.first, .middle, .side, .extracted] {
            let radii = corners.radii(incoming: false, neighbors: neighbors)
            #expect(NtBubbleShape(radii: radii, incoming: false).tailOutset == 0)
        }
    }
}
