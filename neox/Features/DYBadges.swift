import Foundation

/// 「隐藏未读红点」的读取点（功能中心里的 hidebadge 项）。
/// 单独成一处，是因为红点在三处画（底部标签 / 模块菜单 / 消息页），
/// 各写一遍 `UserDefaults.object(forKey:)!` 就是三个真源。
enum DYBadges {
    static let key = "douyin_hide_badge_v1"
    /// 红点全关
    static var hidden: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? false
    }
    /// 要显示的红点数（关掉就是 0）
    static func count(_ raw: Int) -> Int { hidden ? 0 : raw }
}

/// 「自动清理缓存」的读取点（功能中心里的 autoclean 项）。
/// 两处清理都要问它：DYVideoCache 的条数上限淘汰、启动时清临时残留。
enum DYAutoClean {
    static let key = "douyin_auto_clean_v1"
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }
}
