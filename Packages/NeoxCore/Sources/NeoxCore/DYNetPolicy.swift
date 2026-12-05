import Foundation

public enum DYNetPolicy {
    public struct Plan: Equatable {
        public let lowQuality: Bool
        /// 提前建好播放器、取开头的条数
        public let preload: Int
        /// 整条下载的条数（0 = 只取开头）
        public let whole: Int
    }

    public nonisolated static func plan(cellular: Bool, wifiSaver: Bool, cellSaver: Bool, streaming: Bool, limit: Int) -> Plan {
        let n = min(max(limit, 1), 10)
        // 关了边下边播：没有「只下开头」这回事，按老办法整条下
        guard streaming else { return Plan(lowQuality: false, preload: n, whole: n) }
        if cellular {
            return cellSaver ? Plan(lowQuality: true, preload: 1, whole: 0) : Plan(lowQuality: false, preload: 2, whole: 2)
        }
        return Plan(lowQuality: false, preload: n, whole: wifiSaver ? 0 : n)
    }
}
