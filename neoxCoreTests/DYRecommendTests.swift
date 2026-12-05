import XCTest
@testable import neox

/// 推荐引擎里「纯函数」那部分：标签归一化、切词、来源多样性、时间/抖动评分。
/// 不碰单例（DYRecommendEngine.shared 会写 UserDefaults），免得测试互相污染。
@MainActor
final class DYRecommendTests: XCTestCase {
    /// 标签归一化：#、大小写、首尾空格都必须收敛成同一个 key。
    func testKeyNormalizesTags() {
        XCTAssertEqual(DYRecommendEngine.key("  #SwiftUI "), "swiftui")
        XCTAssertEqual(DYRecommendEngine.key("#AI"), DYRecommendEngine.key(" ai "))
        XCTAssertEqual(DYRecommendEngine.key("机器学习"), "机器学习")
    }

    /// 中文按 2 字滑窗切词：4 个字以上才切，短词原样保留。
    func testTokensSlideForChinese() {
        let tokens = DYRecommendEngine.tokens("深度强化学习 抖音")
        XCTAssertTrue(tokens.contains("深度强化学习"), "整串要进画像")
        XCTAssertTrue(tokens.contains("深度"), "2 字滑窗要有")
        XCTAssertTrue(tokens.contains("学习"))
        XCTAssertTrue(tokens.contains("抖音"))
        XCTAssertFalse(tokens.contains(""), "不许出现空 token")
    }

    /// 英文按词切，不做 2 字滑窗（否则 "video" 会变成 vi/id/… 一堆噪声）。
    func testTokensKeepEnglishWordsWhole() {
        let tokens = DYRecommendEngine.tokens("short video, feed")
        XCTAssertEqual(Set(tokens), ["short", "video", "feed"])
    }

    /// 同一来源最多连排 maxRun 条，超出就把别的来源提前 —— 但不许丢条目、不许改顺序之外的东西。
    func testDiversifyBreaksSourceRuns() {
        let items = ["a", "a", "a", "a", "b", "c"].enumerated().map { i, src in
            DYMediaItem(id: "\(i)", kind: .video, title: "t\(i)", sourceID: src, sourceName: src)
        }
        let out = DYRecommendEngine.diversify(items, maxRun: 2)

        XCTAssertEqual(out.count, items.count, "diversify 不许丢条目")
        XCTAssertEqual(Set(out.map(\.id)), Set(items.map(\.id)))
        for i in 2..<out.count {
            let window = out[(i - 2)...i].map(\.sourceID)
            XCTAssertFalse(Set(window).count == 1, "第 \(i) 位出现 3 连同一来源：\(window)")
        }
    }

    /// 抖动必须确定：同一个 id 每次同一个值，落在 [0, 0.25)。
    func testJitterIsDeterministicAndBounded() {
        let a = DYRecommendEngine.jitter("aweme-123")
        XCTAssertEqual(a, DYRecommendEngine.jitter("aweme-123"))
        XCTAssertGreaterThanOrEqual(a, 0)
        XCTAssertLessThan(a, 0.25)
        XCTAssertNotEqual(a, DYRecommendEngine.jitter("aweme-124"))
    }

    /// 新鲜度加分：越近越高，解析不了给 0，且不超过 1.2。
    func testRecencyBonusDecays() {
        let now = Date()
        func day(_ offset: Double) -> String {
            let f = DateFormatter()
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            return f.string(from: now.addingTimeInterval(-offset * 86_400))
        }
        let fresh = DYRecommendEngine.recencyBonus(day(0), now: now)
        let month = DYRecommendEngine.recencyBonus(day(30), now: now)
        XCTAssertGreaterThan(fresh, month)
        XCTAssertLessThanOrEqual(fresh, 1.2)
        XCTAssertEqual(DYRecommendEngine.recencyBonus(nil, now: now), 0)
        XCTAssertEqual(DYRecommendEngine.recencyBonus("不是日期", now: now), 0)
    }

    /// 播放顺序的收尾：rank 用到的多样性规则对单条/空列表不崩。
    func testDiversifyHandlesShortLists() {
        XCTAssertTrue(DYRecommendEngine.diversify([], maxRun: 2).isEmpty)
        let one = [DYMediaItem(id: "1", kind: .text, title: "t", sourceID: "s", sourceName: "s")]
        XCTAssertEqual(DYRecommendEngine.diversify(one, maxRun: 2).map(\.id), ["1"])
    }
}
