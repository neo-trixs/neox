import CoreGraphics
import Foundation
import Testing
@testable import NeoxCore

/// 消息页侧栏的尺寸策略：280–380 pt 列表，拖过最小宽度就折成 96 pt 图标栏。
///
/// 这是「折叠分屏 / 划一下收栏」的全部判定，纯几何 —— 原来只能靠 UI 门在模拟器里
/// 量像素，现在这类边界值本机毫秒级跑完。

@Test func compactIsNinetySixPoints() {
    #expect(DYMessageSidebarLayout.compactWidth == 96)
    #expect(DYMessageSidebarLayout.collapseDistance == 40)
    #expect(DYMessageSidebarLayout.expansionDistance == 48)
}

@Test func showsSplitNeedsWidthAndLandscape() {
    #expect(DYMessageSidebarLayout.showsSplit(in: CGSize(width: 600, height: 400)))
    #expect(!DYMessageSidebarLayout.showsSplit(in: CGSize(width: 500, height: 400)), "窄屏不拆")
    #expect(!DYMessageSidebarLayout.showsSplit(in: CGSize(width: 600, height: 900)), "竖屏不拆")
    #expect(DYMessageSidebarLayout.showsSplit(in: CGSize(width: 600, height: 900), window: CGSize(width: 900, height: 600)),
            "窗口本身是横的（分屏半边）时按窗口判")
    #expect(!DYMessageSidebarLayout.showsSplit(in: CGSize(width: 600, height: 900), window: CGSize(width: 600, height: 900)))
}

@Test func expandedBoundsCapAtThreeEightyAndHalfTheWidth() {
    #expect(DYMessageSidebarLayout.expandedBounds(in: 400) == 200...200, "半宽是上限")
    #expect(DYMessageSidebarLayout.expandedBounds(in: 1200) == 280...380)
    #expect(DYMessageSidebarLayout.expandedBounds(in: 700) == 280...350)
    #expect(DYMessageSidebarLayout.expandedBounds(in: 100).lowerBound == 96, "再窄的下限也不会低于图标栏")
}

@Test func listWidthClampsToBoundsAndHandlesUnsetFraction() {
    #expect(DYMessageSidebarLayout.listWidth(fraction: 0, in: 1000) == DYMessageSidebarLayout.compactWidth, "0 就是收起")
    #expect(DYMessageSidebarLayout.listWidth(fraction: 0.3, in: 1000) == 300)
    #expect(DYMessageSidebarLayout.listWidth(fraction: 0.05, in: 1000) == 280, "太窄回到最小列表宽")
    #expect(DYMessageSidebarLayout.listWidth(fraction: 0.9, in: 1000) == 380, "太宽回到最大列表宽")
    #expect(DYMessageSidebarLayout.listWidth(fraction: .nan, in: 1000) == 360, "没存过比例时用 0.36 兜底")
    #expect(DYMessageSidebarLayout.listWidth(fraction: 0.5, in: 0) == 0, "宽度未知返回 0")
}

/// CGFloat → Double 的转换会改末位，比例一律按容差比
private func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 1e-9 }

@Test func dragFromCompactNeedsExpansionDistance() {
    let width: CGFloat = 1000
    #expect(DYMessageSidebarLayout.fraction(startWidth: 96, translation: 10, in: width) == 0, "还没拖够距离，保持收起")
    let expanded = DYMessageSidebarLayout.fraction(startWidth: 96, translation: DYMessageSidebarLayout.expansionDistance + 10, in: width)
    #expect(expanded > 0, "拖够了就展开")
    #expect(near(DYMessageSidebarLayout.fraction(startWidth: 96, translation: 1000, in: width), 380 / 1000), "上限仍是 380")
}

@Test func dragFromExpandedCollapsesOnlyPastDistance() {
    let width: CGFloat = 1000
    #expect(near(DYMessageSidebarLayout.fraction(startWidth: 300, translation: -10, in: width), 0.29), "小幅拖动只是跟手")
    let collapseDistance = DYMessageSidebarLayout.collapseDistance
    #expect(DYMessageSidebarLayout.fraction(startWidth: 280, translation: -(280 - DYMessageSidebarLayout.compactWidth), in: width) == 0,
            "拖到图标栏宽度以下就收起")
    #expect(DYMessageSidebarLayout.fraction(startWidth: 280, translation: -10, in: width) > 0, "没拖过 40pt 不许收")
    #expect(near(DYMessageSidebarLayout.fraction(startWidth: 280, translation: 500, in: width), 380 / 1000), "往上拖到上限为止")
    _ = collapseDistance
    #expect(DYMessageSidebarLayout.fraction(startWidth: 300, translation: 0, in: 0) == 0.36, "宽度未知时给默认比例")
}
