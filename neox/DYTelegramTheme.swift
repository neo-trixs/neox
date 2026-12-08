//
//  DYTelegramTheme.swift
//  Telegram 风格的设计令牌（吸收 cloveric/tarobird 的「IM 即界面」与 Telegram 官方视觉规范）
//
//  为什么单独一个文件：之前每个视图各写各的字号/间距/颜色，改一次风格要翻十几个文件。
//  这里把「IM 列表」「聊天气泡」「页签」三块需要的数字收成一张表，视图只引用令牌。
//
//  取值依据（Telegram iOS 官方观感，非像素级复刻）：
//  - 列表行：头像 54pt，标题 17 semibold，预览 15，时间 13，未读胶囊 20 高
//  - 分隔线左缩进 = 头像宽 + 行左内边距 + 间距 = 54 + 16 + 8 = 78
//  - 聊天：气泡圆角 18、最大宽度 78%、我的气泡浅绿（日）/ 深蓝（夜）
//  - 强调色 #0088CC（日）/ #3390EC（夜）
//

import SwiftUI

enum DYTelegram {
    // MARK: - 颜色（日/夜两套，取 Telegram 官方观感）
    enum Tone {
        case listBackground, listRow, separator, title, subtitle, time
        case bubbleIn, bubbleOut, bubbleTextIn, bubbleTextOut
        case accent, unreadBadge, unreadBadgeText, tabBar, tabSelected, tabIdle
    }

    static func color(_ tone: Tone, _ scheme: ColorScheme) -> Color {
        let night = scheme == .dark
        switch tone {
        case .listBackground: return night ? Color(hex: 0x17212B) : Color(hex: 0xEFEFF4)
        case .listRow:        return night ? Color(hex: 0x17212B) : .white
        case .separator:      return night ? Color(hex: 0x2A3644) : Color(hex: 0xC8C7CC)
        case .title:          return night ? Color(hex: 0xFFFFFF) : Color(hex: 0x000000)
        case .subtitle:       return night ? Color(hex: 0x8E9BA9) : Color(hex: 0x8E8E93)
        case .time:           return night ? Color(hex: 0x6D7F8F) : Color(hex: 0x8E8E93)
        case .bubbleIn:       return night ? Color(hex: 0x182533) : .white
        case .bubbleOut:      return night ? Color(hex: 0x2B5278) : Color(hex: 0xE1FFC7)
        case .bubbleTextIn:   return night ? Color(hex: 0xFFFFFF) : Color(hex: 0x000000)
        case .bubbleTextOut:  return night ? Color(hex: 0xFFFFFF) : Color(hex: 0x000000)
        case .accent:         return night ? Color(hex: 0x3390EC) : Color(hex: 0x0088CC)
        case .unreadBadge:    return night ? Color(hex: 0x3390EC) : Color(hex: 0x0088CC)
        case .unreadBadgeText: return .white
        case .tabBar:         return night ? Color(hex: 0x17212B) : .white
        case .tabSelected:    return night ? Color(hex: 0x3390EC) : Color(hex: 0x0088CC)
        case .tabIdle:        return night ? Color(hex: 0x6D7F8F) : Color(hex: 0x8E8E93)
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
