//
//  DYTelegramTheme.swift
//  Telegram 风格的设计令牌（吸收 cloveric/tarobird 的「IM 即界面」与 Telegram 官方视觉规范）
//
//  为什么单独一个文件：之前每个视图各写各的字号/间距/颜色，改一次风格要翻十几个文件。
//  这里把「IM 列表」「聊天气泡」「页签」三块需要的数字收成一张表，视图只引用令牌。
//
//  取值依据：**WeChat 的对话观感**（用户反馈「黑白看不清具体的对话信息」后改的）
//  - 聊天页底色 #EDEDED（日）/ #111111（夜）；列表行白 / #1C1C1E
//  - 我的气泡 #95EC69（WeChat 绿）+ 黑字；对方白底 + 黑字；夜间 #2C2C2E + 近白字
//  - 强调色 #07C160（WeChat 绿）、未读徽标 #FA5151
//  - 列表行：头像 54pt、标题 17 semibold、预览 15、时间 13、未读胶囊 20 高
//  - 聊天：气泡圆角 18、最大宽度 78%
//
//  一条硬约束：**任何一对「文字色 / 底色」的对比度 ≥ 4.5**（WCAG AA）。
//  这不是审美偏好 —— 之前夜间气泡文字与底色撞在一起，聊天内容根本读不出来。
//  判据 scripts/test_chat_contrast.py 直接算这个比值，改颜色改到看不清就红。
//

import SwiftUI

enum DYTelegram {
    // MARK: - 颜色（日/夜两套，取 Telegram 官方观感）
    enum Tone {
        case listBackground, listRow, separator, title, subtitle, time
        case bubbleIn, bubbleOut, bubbleTextIn, bubbleTextOut
        case accent, onAccent, unreadBadge, unreadBadgeText, tabBar, tabSelected, tabIdle
    }

    static func color(_ tone: Tone, _ scheme: ColorScheme) -> Color {
        let night = scheme == .dark
        switch tone {
        case .listBackground: return night ? Color(hex: 0x111111) : Color(hex: 0xEDEDED)
        case .listRow:        return night ? Color(hex: 0x1C1C1E) : Color(hex: 0xFFFFFF)
        case .separator:      return night ? Color(hex: 0x2C2C2E) : Color(hex: 0xD9D9D9)
        case .title:          return night ? Color(hex: 0xFFFFFF) : Color(hex: 0x111111)
        case .subtitle:       return night ? Color(hex: 0xA8A8A8) : Color(hex: 0x666666)
        case .time:           return night ? Color(hex: 0x9A9A9A) : Color(hex: 0x666666)
        case .bubbleIn:       return night ? Color(hex: 0x2C2C2E) : Color(hex: 0xFFFFFF)
        case .bubbleOut:      return night ? Color(hex: 0x1F7A44) : Color(hex: 0x95EC69)
        case .bubbleTextIn:   return night ? Color(hex: 0xF2F2F7) : Color(hex: 0x111111)
        case .bubbleTextOut:  return night ? Color(hex: 0xFFFFFF) : Color(hex: 0x111111)
        // 强调色既当填充也当文字色，所以取能过 AA 的深一档绿（#07C160 只当品牌填充用）
        case .accent:         return night ? Color(hex: 0x3EB575) : Color(hex: 0x0E7A3C)
        // 填充按钮上的字：固定白（accent 取够深的一档，白字对比度 ≥ 4.5，见 test_chat_contrast）
        case .onAccent:       return .white
        case .unreadBadge:    return night ? Color(hex: 0xFA5151) : Color(hex: 0xFA5151)
        case .unreadBadgeText: return .white
        case .tabBar:         return night ? Color(hex: 0x1C1C1E) : Color(hex: 0xF7F7F7)
        case .tabSelected:    return night ? Color(hex: 0x3EB575) : Color(hex: 0x07C160)
        case .tabIdle:        return night ? Color(hex: 0x9A9A9A) : Color(hex: 0x7F7F7F)
        }
    }

    // MARK: - 尺寸与字体（列表行）
    enum List {
        static let avatarSize: CGFloat = 54
        static let rowHorizontalPadding: CGFloat = 16
        static let rowVerticalPadding: CGFloat = 9
        static let avatarTitleSpacing: CGFloat = 8
        /// 分隔线左缩进：头像 + 左内边距 + 间距（Telegram 就是这么算的）
        static let separatorInset: CGFloat = avatarSize + rowHorizontalPadding + avatarTitleSpacing
        static let titleFont: Font = .system(size: 17, weight: .semibold)
        static let previewFont: Font = .system(size: 15)
        static let timeFont: Font = .system(size: 13)
        static let badgeHeight: CGFloat = 20
        static let badgeFont: Font = .system(size: 13, weight: .semibold)
        static let rowMinHeight: CGFloat = 70
    }

    // MARK: - 会话列表（WeChat 口径）
    /// 微信的会话列表和自己的气泡配色是两件事：
    /// 头像 48 + 圆角 5、标题 16 常规、摘要 14 次要、时间 12、未读红点压在头像右上角。
    /// 单独一组是因为 Telegram 那套（头像 54 / 标题 17 semibold）还会被别的页面用，
    /// 改它会把别的页面一起带偏 —— 而用户要的是「会话界面和 WeChat 一致」。
    enum ListWeChat {
        static let avatarSize: CGFloat = 48
        static let avatarRadius: CGFloat = 4
        static let rowHorizontalPadding: CGFloat = 16
        static let rowVerticalPadding: CGFloat = 10
        static let avatarTitleSpacing: CGFloat = 12
        static let rowMinHeight: CGFloat = 68
        /// 分隔线左缩进对齐头像右侧（WeChat 的分隔线从标题文字处开始）
        static let separatorInset: CGFloat = avatarSize + rowHorizontalPadding + avatarTitleSpacing
        static let titleFont: Font = .system(size: 16, weight: .semibold)
        static let previewFont: Font = .system(size: 13)
        static let timeFont: Font = .system(size: 12)
        static let badgeMinWidth: CGFloat = 18
        static let badgeFont: Font = .system(size: 12, weight: .semibold)
        static let badgeCorner: CGFloat = 9
    }

    // MARK: - 聊天气泡
    enum Bubble {
        static let cornerRadius: CGFloat = 18
        static let maxWidthRatio: CGFloat = 0.78
        static let horizontalPadding: CGFloat = 10
        static let verticalPadding: CGFloat = 7
        static let fontSize: CGFloat = 17
        static let stackSpacing: CGFloat = 2
    }

    // MARK: - 页签（底部）
    enum Tab {
        static let height: CGFloat = 49
        static let iconSize: CGFloat = 25
        static let labelFont: Font = .system(size: 10, weight: .medium)
    }
}

extension Color {
    /// 十六进制取色：令牌表里写 0x0088CC 比写 three-tuple 好读，也便于对照 Telegram 官方值
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255,
                  green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255,
                  opacity: 1)
    }
}
