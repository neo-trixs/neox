// nt-ui::platform —— 跨平台差异的两个薄封装。
//
// 目的只有一个：让 iOS 源码在 macOS 验证腿上也能编译（本机无 iOS SDK），
// 而不在视图里散落 `#if os(iOS)`（散落即不可控，新增一个调用点就可能漏）。

import SwiftUI

public extension View {
    /// 隐藏系统导航条（iOS 才有）。我们用 NtChatHeader 自绘导航条，
    /// 因为需要两行标题 + 动态副标题 + token 驱动的字号。
    @ViewBuilder
    func ntHiddenSystemNavBar() -> some View {
        #if os(iOS)
        navigationBarHidden(true)
        #else
        self
        #endif
    }

    /// 键盘避让开关：iOS 上让安全区自动顶起输入栏；其他平台无操作。
    @ViewBuilder
    func ntKeyboardAvoiding() -> some View {
        #if os(iOS)
        ignoresSafeArea(.keyboard, edges: .bottom)
        #else
        self
        #endif
    }
}

/// 设备形态（Telegram 的 `DeviceMetrics` 极简版）：决定气泡最大宽度与边距。
public enum NtDevice {
    public enum Family: Sendable {
        case phone
        case pad
    }

    /// @MainActor：iOS 18 SDK 里 `UIDevice.current` 是 MainActor 隔离的
    /// （CI 实测报 nonisolated context 错误）。所有调用点都在视图层。
    @MainActor
    public static var family: Family {
        #if canImport(UIKit) && os(iOS)
        return UIDevice.current.userInterfaceIdiom == .pad ? .pad : .phone
        #else
        return .pad
        #endif
    }

    /// 气泡最大宽度比例：手机 76%，iPad 62%（宽屏上长文本一行过长难读）。
    @MainActor
    public static var bubbleMaxWidthRatio: CGFloat {
        family == .pad ? 0.62 : 0.76
    }
}
