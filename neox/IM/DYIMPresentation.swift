//
//  DYIMPresentation.swift
//  IM 的「表现层数据包」（吸收 Telegram-iOS 的 PresentationData：主题 + 文案 + 度量一起注入）
//
//  为什么不是各视图各取各的：Telegram 把 appearance/strings/metrics 打成一个包，
//  每个 display node 只吃这一个参数 —— 换肤、换语言、换密度都只改这个包。
//  我们的对应物：DYTelegram 令牌（颜色/尺寸）+ 本文件的文案与度量，装成一份 presentation。
//

import SwiftUI

struct DYIMStrings {
    var chatsTitle = "Chats"
    var search = "搜索"
    var emptyInbox = "还没有会话"
    var emptyThread = "开始聊天"
    var inputPlaceholder = "Message"
    var send = "发送"
    var retry = "重发"
    var attach = "附件"
    var sending = "发送中"
    var delivered = "已送达"
    var failed = "发送失败"
    var today = "今天"
    var yesterday = "昨天"
    var typing = "正在输入…"
    var back = "返回"
    var needsLogin = "先登录抖音，才能拉取私信"
    var unconfirmed = "已发出，但没收到确认"
}

struct DYIMMetrics {
    /// 列表行（Telegram 观感，数值来自 DYTelegram.List）
    var avatarSize = DYTelegram.List.avatarSize
    var rowHorizontalPadding = DYTelegram.List.rowHorizontalPadding
    var rowVerticalPadding = DYTelegram.List.rowVerticalPadding
    var separatorInset = DYTelegram.List.separatorInset
    /// 聊天页
    var bubbleCornerRadius = DYTelegram.Bubble.cornerRadius
    var bubbleMaxWidthRatio = DYTelegram.Bubble.maxWidthRatio
    var bubblePaddingH = DYTelegram.Bubble.horizontalPadding
    var bubblePaddingV = DYTelegram.Bubble.verticalPadding
    var messageStackSpacing = DYTelegram.Bubble.stackSpacing
    /// 顶部
    var largeTitleFont: Font = .system(size: 34, weight: .bold)
    var navTitleFont: Font = .system(size: 17, weight: .semibold)
}

/// 一份 presentation = 颜色取法 + 文案 + 度量。视图只吃这个，不直接摸 DYTelegram 或裸数字。
struct DYIMPresentation {
    let scheme: ColorScheme
    var strings = DYIMStrings()
    var metrics = DYIMMetrics()

    func color(_ tone: DYTelegram.Tone) -> Color {
        DYTelegram.color(tone, scheme)
    }

    /// 相对时间：模型存的是秒，文案在这里算（避免「昨天」这种字符串在模型里过期）
    func timeLabel(_ seconds: TimeInterval, now: Date = Date()) -> String {
        let date = Date(timeIntervalSince1970: seconds)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm"
            return formatter.string(from: date)
        }
        if calendar.isDateInYesterday(date) { return strings.yesterday }
        let formatter = DateFormatter()
        formatter.dateFormat = "MM/dd"
        return formatter.string(from: date)
    }

    func previewLabel(for message: DYIMChatMessage) -> String {
        message.state == .failed ? "\(strings.failed)：\(message.previewText)" : message.previewText
    }
}

// MARK: - 注入

private struct DYIMPresentationKey: EnvironmentKey {
    static let defaultValue = DYIMPresentation(scheme: .light)
}

extension EnvironmentValues {
    var dyIMPresentation: DYIMPresentation {
        get { self[DYIMPresentationKey.self] }
        set { self[DYIMPresentationKey.self] = newValue }
    }
}

extension View {
    /// 把 presentation 注入到子树（颜色 + 文案 + 度量一起下传）
    func dyIMPresentation(_ scheme: ColorScheme) -> some View {
        environment(\.dyIMPresentation, DYIMPresentation(scheme: scheme))
    }
}
