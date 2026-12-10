// LaunchOptions —— 启动参数（CI 截图用）。
//
// 为什么需要：CI 的模拟器截图没有 UI 自动化（要额外接 XCUITest 靶），
// 但「打开哪个屏幕 / 用什么主题」这点事不必上 UI 测试 —— 用环境变量在
// 启动时定好初始状态即可，截图脚本就能覆盖会话列表、会话页、设置页。
//
// 只在 Debug 下读取（Release 忽略，避免线上被环境变量改变行为）。
//
// 环境变量：
//   NEOX_SCREEN = list | chat | settings   （默认 list）
//   NEOX_CHAT   = 会话 id（默认 nt-ui）
//   NEOX_THEME  = system | light | dark    （默认 system）
//   NEOX_LAYOUT = auto | rtl | ltr         （默认 auto）
//
// NEOX_LAYOUT 不是"产品开关"：真机由系统语言决定方向。它存在的理由是
// **让 RTL 可被自动测试** —— 不声明阿拉伯语本地化的 app，系统不会切 RTL，
// 于是"镜像布局"这条断言在 CI 上永远测不到。

import Foundation
import SwiftUI
import NtUI

enum LaunchOptions {
    #if DEBUG
    private static let env = ProcessInfo.processInfo.environment
    #else
    private static let env: [String: String] = [:]
    #endif

    static var screen: String {
        env["NEOX_SCREEN"] ?? "list"
    }

    static var chatId: String {
        env["NEOX_CHAT"] ?? "nt-ui"
    }

    static var themeMode: NtThemeMode? {
        guard let raw = env["NEOX_THEME"] else { return nil }
        return NtThemeMode(rawValue: raw)
    }

    /// 强制布局方向（仅 Debug；auto = 跟随系统）
    static var layoutDirection: LayoutDirection? {
        switch env["NEOX_LAYOUT"] {
        case "rtl": return .rightToLeft
        case "ltr": return .leftToRight
        default: return nil
        }
    }

    /// 是否运行在「截图模式」（CI 的 gate-shots）。
    static var isScreenshotRun: Bool {
        env["NEOX_SCREEN"] != nil || env["NEOX_UI_TEST"] != nil
    }

    /// 夹具的时间锚点。
    ///
    /// 截图模式下必须**确定性**：否则每条消息的时间戳都是 `Date()`，
    /// 两次 CI 跑出来的像素永远不同，基线比对就永远红（假红）。锚点取
    /// 「当天 09:00」，既稳定保留「今天」这个日期分隔，又让 HH:mm 固定。
    static var fixtureAnchor: Date {
        if isScreenshotRun {
            return Calendar.current.startOfDay(for: Date()).addingTimeInterval(9 * 3600)
        }
        return Date()
    }
}
