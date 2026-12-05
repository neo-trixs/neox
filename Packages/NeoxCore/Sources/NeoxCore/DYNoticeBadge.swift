/// 消息底栏「信息」角标：服务端下发全部(group=700)时直接用它，否则各分组求和。
/// 纯逻辑放在 NeoxCore，App 侧只负责把 DTO 映射成 (group, count)。
public enum DYNoticeBadge {
    public static func total(from groups: [(group: Int, count: Int)], allGroup: Int) -> Int {
        if let all = groups.first(where: { $0.group == allGroup }) {
            return all.count
        }
        return groups.reduce(0) { $0 + $1.count }
    }
}
