// GroupingTests —— 消息分组语义。
//
// 断言「同一组」的边界：同作者、同日、≤5 分钟。这三条来自 Telegram 的
// ChatMessageItem 分组规则，是气泡合并（NtBubbleNeighbors）的唯一输入源。

import Foundation
import Testing
@testable import NtUI

@Suite("Transcript grouping")
struct GroupingTests {
    let base = Date(timeIntervalSince1970: 1_765_000_000)
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    func message(
        _ id: String,
        author: String = "u1",
        outgoing: Bool = false,
        offset seconds: TimeInterval,
        day: Int = 0
    ) -> NtChatMessage {
        NtChatMessage(
            id: id,
            authorId: author,
            authorName: author,
            isOutgoing: outgoing,
            text: "m\(id)",
            date: base.addingTimeInterval(seconds + Double(day) * 86_400)
        )
    }

    func build(_ messages: [NtChatMessage]) -> [NtTranscriptEntry] {
        NtTranscript.build(messages: messages, calendar: calendar, dayLabel: { _ in "day" })
    }

    func messagesOnly(_ messages: [NtChatMessage]) -> [NtTranscriptEntry] {
        build(messages).filter { $0.kind == .message }
    }

    @Test("连续三条 = 一组，首尾标记正确")
    func tightSequence() {
        let entries = messagesOnly([
            message("1", offset: 0),
            message("2", offset: 60),
            message("3", offset: 120),
        ])
        #expect(entries.count == 3)
        #expect(entries[0].neighbors == .first)
        #expect(entries[1].neighbors == .middle)
        #expect(entries[2].neighbors == .last)
        #expect(entries[0].isGroupStart)
        #expect(!entries[0].isGroupEnd)
        #expect(entries[2].isGroupEnd)
    }

    @Test("单条自成一组")
    func single() {
        let entries = messagesOnly([message("1", offset: 0)])
        #expect(entries[0].neighbors == .single)
        #expect(entries[0].isGroupStart)
        #expect(entries[0].isGroupEnd)
    }

    @Test("不同作者断开")
    func differentAuthor() {
        let entries = messagesOnly([
            message("1", author: "u1", offset: 0),
            message("2", author: "u2", offset: 30),
        ])
        #expect(entries[0].neighbors == .single)
        #expect(entries[1].neighbors == .single)
    }

    @Test("收发方向改变断开")
    func directionChange() {
        let entries = messagesOnly([
            message("1", outgoing: false, offset: 0),
            message("2", outgoing: true, offset: 30),
        ])
        #expect(entries[0].neighbors == .single)
        #expect(entries[1].neighbors == .single)
    }

    @Test("间隔超过 5 分钟断开")
    func gapBeyond() {
        let entries = messagesOnly([
            message("1", offset: 0),
            message("2", offset: 301),
        ])
        #expect(entries[0].neighbors == .single)
        #expect(entries[1].neighbors == .single)
    }

    @Test("间隔正好 5 分钟仍然合并（闭区间）")
    func gapBoundary() {
        let entries = messagesOnly([
            message("1", offset: 0),
            message("2", offset: 300),
        ])
        #expect(entries[0].neighbors == .first)
    }

    @Test("跨天插入分隔并断组")
    func dayBoundary() {
        let entries = build([
            message("1", offset: 0),
            message("2", offset: 60, day: 1),
        ])
        // 结构：分隔 + m1 + 分隔 + m2
        #expect(entries.count == 4)
        #expect(entries[0].kind == .daySeparator("day"))
        #expect(entries[1].message?.id == "1")
        #expect(entries[2].kind == .daySeparator("day"))
        #expect(entries[1].neighbors == .single)
        #expect(entries[3].neighbors == .single)
    }

    @Test("首条消息前必有日期分隔")
    func firstHasSeparator() {
        let entries = build([message("1", offset: 0)])
        #expect(entries.first?.kind == .daySeparator("day"))
    }

    @Test("时间倒序不合并")
    func outOfOrder() {
        let entries = messagesOnly([
            message("1", offset: 120),
            message("2", offset: 60),
        ])
        #expect(entries[1].neighbors == .single)
    }
}
