import Foundation

/// 「自动缓存下一个视频」的开关与准入判据。
///
/// 缓存本身早就有了（`DYVideoCache`：整条预下 + 预下开头几秒 + 边下边播），
/// 缺的是**用户能关**：用流量、只想在线看、存储紧张的人都该能一键停掉。
/// 这里只放两样东西：开关键（设置页与缓存层共用）与一条纯函数准入判定
/// （关掉就返回空计划，开着就等于 `DYVideoCache.plan` 原样结果 —— 不另立一套策略）。
enum DYPrecache {
    /// 设置页「自动缓存下一个视频」
    static let key = "douyin_precache_next_v1"

    /// 默认开：滑到下一条秒开。关掉后不做整条预下、也不预下开头几秒。
    static var enabled: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }

    /// 纯函数：要整条预下的条目 id（按优先级）。关开关 / 没有当前条 ⇒ 空。
    /// 传 `enabled` 而不是直接读 UserDefaults，是为了能在单测里两态都跑。
    nonisolated static func plan(current: DYAweme?, ahead: [DYAweme], enabled: Bool) -> [String] {
        guard enabled, let current else { return [] }
        return DYVideoCache.plan(current: current, ahead: ahead)
    }
}
