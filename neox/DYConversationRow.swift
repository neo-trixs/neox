import SwiftUI
import WebKit
import CryptoKit


struct DYConversationRow: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    /// var：网页图片缓存改写过的 ddimg:// 地址要还原成原地址（见 DYChatImageCache.originalURL）
    var avatar: String?
    let preview: String
    let time: String
    let badge: String
    let index: String
    /// true = 行在网页「陌生人面板」里（打开时要先展开面板）
    let stranger: Bool
    /// 网页 IM 会话类型：1 单聊 / 2 群聊
    var kind: Int?
    /// 单聊对方 sec_uid，用来查关注关系
    var sec: String?
    var observedAt: Double? = nil
    var streak: DYConversationStreak?
    var isPinned: Bool?
    /// Server message time (seconds since 1970), independent of relative labels.
    var lastMessageTime: Double?
    var lastMessageID: String?
}

extension DYConversationRow {
    /// Ignore clock labels, read receipts, pin/name/avatar changes and older pages.
    func hasNewMessage(since hidden: DYConversationRow) -> Bool {
        if let current = lastMessageTime, let previous = hidden.lastMessageTime {
            if current != previous { return current > previous }
        }
        if let current = lastMessageID, let previous = hidden.lastMessageID,
           !current.isEmpty, !previous.isEmpty { return current != previous }
        return preview != hidden.preview || (Int(badge) ?? 0) > (Int(hidden.badge) ?? 0)
    }

    var sortTime: Double { sortTime(at: Date()) }
    func sortTime(at now: Date) -> Double {
        if let lastMessageTime, lastMessageTime.isFinite, lastMessageTime > 0 { return lastMessageTime }
        let captured = observedAt.flatMap { $0.isFinite && $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        return Self.parseTime(time, now: captured ?? now)
    }

    static func parseTime(_ value: String, now: Date) -> Double {
        let t = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return 0 }
        let cal = Calendar.current
        let day = cal.startOfDay(for: now)
        func groups(_ pattern: String) -> [Int]? {
            guard let re = try? NSRegularExpression(pattern: pattern),
                  let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
                  m.range.length == (t as NSString).length else { return nil }
            return (1..<m.numberOfRanges).map { i in
                m.range(at: i).location == NSNotFound ? -1 : Int((t as NSString).substring(with: m.range(at: i))) ?? -1
            }
        }
        func clock(_ base: Date, _ h: Int, _ m: Int) -> Double {
            guard (0...23).contains(h), (0...59).contains(m) else { return 0 }
            return cal.date(bySettingHour: h, minute: m, second: 0, of: base)?.timeIntervalSince1970 ?? 0
        }
        if ["现在", "刚刚", "刚才"].contains(t) { return now.timeIntervalSince1970 }
        if let p = groups(#"^(\d+)\s*秒前$"#) { return now.timeIntervalSince1970 - Double(p[0]) }
        if let p = groups(#"^(\d+)\s*分钟前$"#) { return now.timeIntervalSince1970 - Double(p[0]) * 60 }
        if let p = groups(#"^(\d+)\s*小时前$"#) { return now.timeIntervalSince1970 - Double(p[0]) * 3600 }
        if let p = groups(#"^(\d+)\s*天前$"#) { return cal.date(byAdding: .day, value: -p[0], to: day)?.timeIntervalSince1970 ?? 0 }
        for (prefix, days) in [("今天", 0), ("昨天", -1), ("前天", -2)] where t.hasPrefix(prefix) {
            guard let base = cal.date(byAdding: .day, value: days, to: day) else { return 0 }
            let rest = String(t.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            if rest.isEmpty { return base.timeIntervalSince1970 }
            let p = rest.split(separator: ":").compactMap { Int($0) }
            return p.count == 2 ? clock(base, p[0], p[1]) : 0
        }
        if let p = groups(#"^(\d{1,2}):(\d{2})$"#) {
            let ts = clock(day, p[0], p[1])
            if ts > now.timeIntervalSince1970 + 3600, let yesterday = cal.date(byAdding: .day, value: -1, to: day) { return clock(yesterday, p[0], p[1]) }
            return ts
        }
        if let p = groups(#"^(?:(\d{4})[/-])?(\d{1,2})[/-](\d{1,2})(?:\s+(\d{1,2}):(\d{2}))?$"#) {
            var year = p[0] >= 0 ? p[0] : cal.component(.year, from: now)
            func date(_ y: Int) -> Date? {
                let c = DateComponents(year: y, month: p[1], day: p[2], hour: p[3] >= 0 ? p[3] : 0, minute: p[4] >= 0 ? p[4] : 0)
                guard let d = cal.date(from: c), cal.component(.month, from: d) == p[1], cal.component(.day, from: d) == p[2] else { return nil }
                return d
            }
            guard var d = date(year) else { return 0 }
            if p[0] < 0, d > now { year -= 1; guard let last = date(year) else { return 0 }; d = last }
            return d.timeIntervalSince1970
        }
        // 未识别的时间排最后，不能回退成“现在”。
        return 0
    }
    static func byTimeDesc(_ a: DYConversationRow, _ b: DYConversationRow) -> Bool {
        if (a.isPinned == true) != (b.isPinned == true) { return a.isPinned == true }
        let now = Date(), first = a.sortTime(at: now), second = b.sortTime(at: now)
        return first != second ? first > second : a.id < b.id
    }
}
