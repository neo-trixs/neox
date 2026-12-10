// nt-ui::chat::side —— 气泡该靠哪一侧（RTL 适配）。
//
// 「镜像布局」这条原则的落点是**方向语义**，不是把整屏左右翻转：
//   · LTR：自己在右（trailing），对方在左（leading）
//   · RTL：自己在左（leading），对方在右（trailing）
// 尾巴永远跟着「自己那一侧」的边缘 —— 这样在 RTL 里尾巴自动换边，
// 不需要两套形状代码。
//
// 抽成纯函数是为了可测：视图里读 `layoutDirection` 后调它，
// 单测逐个组合断言（RTLTests）。

import SwiftUI

public enum NtBubbleSide {
    /// 气泡是否贴 trailing 侧（含尾巴的那一侧）。
    public static func isTrailing(isOutgoing: Bool, layoutDirection: LayoutDirection) -> Bool {
        switch layoutDirection {
        case .rightToLeft: return !isOutgoing
        default: return isOutgoing
        }
    }

    /// 尾巴是否在 leading 边缘（= 气泡贴 trailing 侧时，尾巴在另一头）。
    public static func tailOnLeading(isOutgoing: Bool, layoutDirection: LayoutDirection) -> Bool {
        !isTrailing(isOutgoing: isOutgoing, layoutDirection: layoutDirection)
    }
}
