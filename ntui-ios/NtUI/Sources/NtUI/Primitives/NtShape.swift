// nt-ui::shape —— 气泡形状（四角独立圆角 + 尾巴）。
//
// 这一层直接吸收 Telegram-iOS 的核心资产：
// `submodules/TelegramPresentationData/Sources/ChatMessageBubbleImages.swift`
// 的 `messageBubbleArguments` 与 `ChatMessageBackground.currentCorners`。
//
// Telegram 的做法（值得抄的部分）：
// 1. 相邻同人消息**合并圆角**：中间消息用辅助小圆角（auxiliaryRadius），
//    首尾用主圆角（mainRadius），于是连续消息看起来是一整叠而不是一堆胶囊；
// 2. 尾巴只在「一组里的最后一条」出现，且只出现在自己那一侧（incoming 左、
//    outgoing 右）；
// 3. 合并逻辑是纯函数（merge type → 4 个半径 + drawTail），可实现、可测。
//
// 我们没有照抄它们的位图 mask 管线（16 张 PNG 拼角）；这里用矢量 Path 一次
// 画出四角不同半径，分辨率无关、可动态换色（theme 驱动），并保留同样的一套
// 合并语义。

import SwiftUI

/// 与组内邻居的关系（**按位置命名**，不按边命名）。
///
/// 说明：Telegram 的 `ChatMessageBackgroundMergeType` 用的是 `.Top/.Bottom`
/// —— 名字指向「边」，几何却指向「位置」（`.Top` 的数值其实是组首的几何），
/// 读代码极易反向理解。这里改成位置命名，几何数值与 Telegram 逐条一致
/// （见 BubbleCornersTests 的对账表）。
public enum NtBubbleNeighbors: Sendable, Equatable {
    /// 组里唯一一条：四角主圆角 + 尾巴
    case single
    /// 组首（下方还有同组消息）：底边合并侧收小，无尾巴
    case first
    /// 组中（上下都有）：上下合并侧各收一角，无尾巴
    case middle
    /// 组末（上方有同组消息）：顶边合并侧收小，**带尾巴**
    case last
    /// 同行侧向合并（同人多条并排）：底部两角都收，无尾巴
    case side
    /// 从组里抽出的一条：四角主圆角，无尾巴
    case extracted

    /// 由「上方/下方/侧向」三个布尔推导。与 Telegram
    /// `ChatMessageBackgroundMergeType.init(top:bottom:side:)` 的分支结构一致。
    public init(hasAbove: Bool, hasBelow: Bool, side: Bool = false) {
        if hasAbove && hasBelow {
            self = .middle
        } else if hasAbove {
            self = .last
        } else if hasBelow {
            self = .first
        } else {
            self = side ? .side : .single
        }
    }
}

/// 四角半径 + 是否画尾巴。
public struct NtBubbleRadii: Sendable, Equatable {
    public var topLeading: CGFloat
    public var topTrailing: CGFloat
    public var bottomLeading: CGFloat
    public var bottomTrailing: CGFloat
    public var drawTail: Bool

    public init(
        topLeading: CGFloat,
        topTrailing: CGFloat,
        bottomLeading: CGFloat,
        bottomTrailing: CGFloat,
        drawTail: Bool
    ) {
        self.topLeading = topLeading
        self.topTrailing = topTrailing
        self.bottomLeading = bottomLeading
        self.bottomTrailing = bottomTrailing
        self.drawTail = drawTail
    }

    public var maxRadius: CGFloat {
        max(topLeading, max(topTrailing, max(bottomLeading, bottomTrailing)))
    }

    /// 等价 CSS 写法（调试/快照/与桌面 CSS 对账用）。
    public var cssBorderRadius: String {
        "\(fmt(topLeading))px \(fmt(topTrailing))px \(fmt(bottomTrailing))px \(fmt(bottomLeading))px"
    }

    private func fmt(_ v: CGFloat) -> String {
        v == v.rounded() ? "\(Int(v))" : String(format: "%.1f", v)
    }
}

/// 气泡圆角策略（对齐 `PresentationChatBubbleCorners`）。
public struct NtBubbleCorners: Sendable, Equatable {
    /// 主圆角（一组消息的外缘）
    public var mainRadius: CGFloat
    /// 辅助圆角（合并处的内缘）
    public var auxiliaryRadius: CGFloat
    /// 圆角合并开关（关 = 每条都是完整胶囊）
    public var mergeBubbleCorners: Bool
    /// 是否画尾巴
    public var hasTails: Bool

    public init(
        mainRadius: CGFloat,
        auxiliaryRadius: CGFloat,
        mergeBubbleCorners: Bool = true,
        hasTails: Bool = true
    ) {
        self.mainRadius = mainRadius
        self.auxiliaryRadius = auxiliaryRadius
        self.mergeBubbleCorners = mergeBubbleCorners
        self.hasTails = hasTails
    }

    /// 正典：主圆角来自 token（radius.bubble = 22），辅助圆角 = 主圆角 / 2.75
    /// （Telegram 默认 17:6 同比例；22 / 2.75 ≈ 8，与桌面 `--radius-button-sm` 同档）。
    public static func canonical(theme: NtTheme) -> NtBubbleCorners {
        NtBubbleCorners(
            mainRadius: theme.geometry.radiusBubble,
            auxiliaryRadius: max(6, (theme.geometry.radiusBubble / 2.75).rounded())
        )
    }

    /// 合并类型 → 四角半径 + 尾巴。**逐分支对齐 Telegram
    /// `messageBubbleArguments`**，唯一区别：这里用语义化的 Leading/Trailing
    /// 命名，最后按 incoming/outgoing 镜像一次（Telegram 是在末尾交换）。
    public func radii(incoming: Bool, neighbors: NtBubbleNeighbors) -> NtBubbleRadii {
        let maxR = mainRadius
        let minR = mergeBubbleCorners ? auxiliaryRadius : mainRadius
        var r: NtBubbleRadii

        // 以下六个分支的数值与 Telegram `messageBubbleArguments` 逐项相同
        // （仅做 Leading/Trailing 语义化重命名）：
        //   组首 = Telegram .Top   （TR=max BR=min BL=max 无尾）
        //   组末 = Telegram .Bottom（TR=min BR=max 有尾）
        //   组中 = Telegram .Both  （TR=min BR=min 无尾）
        switch neighbors {
        case .single:
            r = NtBubbleRadii(topLeading: maxR, topTrailing: maxR, bottomLeading: maxR, bottomTrailing: maxR, drawTail: true)
        case .first:
            r = NtBubbleRadii(topLeading: maxR, topTrailing: maxR, bottomLeading: maxR, bottomTrailing: minR, drawTail: false)
        case .middle:
            r = NtBubbleRadii(topLeading: maxR, topTrailing: minR, bottomLeading: maxR, bottomTrailing: minR, drawTail: false)
        case .last:
            r = NtBubbleRadii(topLeading: maxR, topTrailing: minR, bottomLeading: maxR, bottomTrailing: maxR, drawTail: true)
        case .side:
            r = NtBubbleRadii(topLeading: maxR, topTrailing: maxR, bottomLeading: minR, bottomTrailing: minR, drawTail: false)
        case .extracted:
            r = NtBubbleRadii(topLeading: maxR, topTrailing: maxR, bottomLeading: maxR, bottomTrailing: maxR, drawTail: false)
        }

        // incoming 气泡的「自己那一侧」是左边：整组左右镜像。
        if incoming {
            swap(&r.topLeading, &r.topTrailing)
            swap(&r.bottomLeading, &r.bottomTrailing)
        }
        if !hasTails {
            r.drawTail = false
        }
        return r
    }
}

/// 矢量气泡：四角独立圆角 + 可选尾巴。
///
/// 尾巴位置跟随 `incoming`：对方在左（bottomLeading），自己在右（bottomTrailing）。
public struct NtBubbleShape: Shape, Sendable {
    public var radii: NtBubbleRadii
    public var incoming: Bool
    /// 尾巴宽度/伸出量（pt）。Telegram 尾巴约 6×12；我们沿用同量级。
    public var tailWidth: CGFloat
    public var tailHeight: CGFloat

    public init(
        radii: NtBubbleRadii,
        incoming: Bool,
        tailWidth: CGFloat = 7,
        tailHeight: CGFloat = 11
    ) {
        self.radii = radii
        self.incoming = incoming
        self.tailWidth = tailWidth
        self.tailHeight = tailHeight
    }

    /// 尾巴占用的外扩量（布局要在对应侧留出这么多 padding，
    /// 否则尾巴会被容器裁掉 —— Telegram 靠 mask 图外扩 6pt 同理）。
    public var tailOutset: CGFloat { radii.drawTail ? tailWidth : 0 }

    public func path(in rect: CGRect) -> Path {
        let w = rect.width
        let h = rect.height
        let cap = min(w, h) / 2
        let tailOnLeft = incoming
        let drawTail = radii.drawTail && h > tailHeight * 2 && w > (tailWidth + 6) * 2

        let tl = min(radii.topLeading, cap)
        let tr = min(radii.topTrailing, cap)
        // 尾巴那一侧的底角不画圆角：尾巴从底边兜出去
        let br = drawTail && !tailOnLeft ? 0 : min(radii.bottomTrailing, cap)
        let bl = drawTail && tailOnLeft ? 0 : min(radii.bottomLeading, cap)
        /// 尾巴与底边的接缝位置（离该侧边缘的距离）
        let seam = tailWidth + 4
        /// 尾巴尖端伸出量（负号方向在左侧/右侧分支里体现）
        let tip = tailWidth
        let tipY = rect.maxY - max(1.5, tailHeight * 0.12)

        var p = Path()
        // 顺时针：顶边 → 右上角 → 右边 → 右下角（或右尾）→ 底边 → 左下角（或左尾）→ 左边 → 左上角
        p.move(to: CGPoint(x: rect.minX + tl, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
        if tr > 0 {
            p.addArc(
                center: CGPoint(x: rect.maxX - tr, y: rect.minY + tr),
                radius: tr, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false
            )
        }

        if drawTail && !tailOnLeft {
            // 右侧尾巴：右边下行到尾巴根，向外兜出尖端，再以凹缝接回底边
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - tailHeight))
            p.addCurve(
                to: CGPoint(x: rect.maxX + tip, y: tipY),
                control1: CGPoint(x: rect.maxX, y: rect.maxY - tailHeight * 0.4),
                control2: CGPoint(x: rect.maxX + tip * 0.9, y: rect.maxY - tailHeight * 0.6)
            )
            p.addCurve(
                to: CGPoint(x: rect.maxX - seam, y: rect.maxY),
                control1: CGPoint(x: rect.maxX + tip * 0.35, y: rect.maxY),
                control2: CGPoint(x: rect.maxX - 2, y: rect.maxY)
            )
        } else {
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
            if br > 0 {
                p.addArc(
                    center: CGPoint(x: rect.maxX - br, y: rect.maxY - br),
                    radius: br, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false
                )
            }
        }

        if drawTail && tailOnLeft {
            // 左侧尾巴：底边行到接缝，凹缝兜出左尖，再沿左边上行
            p.addLine(to: CGPoint(x: rect.minX + seam, y: rect.maxY))
            p.addCurve(
                to: CGPoint(x: rect.minX - tip, y: tipY),
                control1: CGPoint(x: rect.minX + 2, y: rect.maxY),
                control2: CGPoint(x: rect.minX - tip * 0.35, y: rect.maxY)
            )
            p.addCurve(
                to: CGPoint(x: rect.minX, y: rect.maxY - tailHeight),
                control1: CGPoint(x: rect.minX - tip * 0.9, y: rect.maxY - tailHeight * 0.6),
                control2: CGPoint(x: rect.minX, y: rect.maxY - tailHeight * 0.4)
            )
            p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl))
        } else {
            p.addLine(to: CGPoint(x: rect.minX + bl, y: rect.maxY))
            if bl > 0 {
                p.addArc(
                    center: CGPoint(x: rect.minX + bl, y: rect.maxY - bl),
                    radius: bl, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false
                )
            }
            p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl))
        }

        if tl > 0 {
            p.addArc(
                center: CGPoint(x: rect.minX + tl, y: rect.minY + tl),
                radius: tl, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false
            )
        }
        p.closeSubpath()
        return p
    }
}
