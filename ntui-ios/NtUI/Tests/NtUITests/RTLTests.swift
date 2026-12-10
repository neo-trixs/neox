// RTLTests —— 镜像布局只改「方向语义」，不改「谁在右边」的物理直觉。
//
// 断言的是那条判定函数，不是渲染结果：视图层读 layoutDirection 后调它，
// 于是 RTL 下自己换到左边、尾巴跟着换边 —— 一套形状代码服务两个方向。

import SwiftUI
import Testing
@testable import NtUI

@Suite("RTL bubble side")
struct RTLTests {
    @Test("LTR：自己在右、对方在左")
    func ltr() {
        #expect(NtBubbleSide.isTrailing(isOutgoing: true, layoutDirection: .leftToRight))
        #expect(!NtBubbleSide.isTrailing(isOutgoing: false, layoutDirection: .leftToRight))
    }

    @Test("RTL：自己换到左、对方在右")
    func rtl() {
        #expect(!NtBubbleSide.isTrailing(isOutgoing: true, layoutDirection: .rightToLeft))
        #expect(NtBubbleSide.isTrailing(isOutgoing: false, layoutDirection: .rightToLeft))
    }

    @Test("尾巴永远在气泡外侧边缘（与贴边相反）")
    func tailSide() {
        for direction in [LayoutDirection.leftToRight, .rightToLeft] {
            for outgoing in [true, false] {
                let trailing = NtBubbleSide.isTrailing(isOutgoing: outgoing, layoutDirection: direction)
                let tailLeading = NtBubbleSide.tailOnLeading(isOutgoing: outgoing, layoutDirection: direction)
                #expect(tailLeading == !trailing)
            }
        }
    }

    @Test("两档方向是互补的（同一消息必在一侧）")
    func complementary() {
        #expect(NtBubbleSide.isTrailing(isOutgoing: true, layoutDirection: .leftToRight)
                != NtBubbleSide.isTrailing(isOutgoing: true, layoutDirection: .rightToLeft))
    }
}
