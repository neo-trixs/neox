import Foundation
import Testing
@testable import NeoxCore

/// 话题解析：文案兜底与平台给的标签名走同一套匹配规则。
///
/// 断言从 `scripts/test_hashtags.py` 里那批「真跑一遍 Swift」的用例搬过来 ——
/// 那边是靠临时编译一个 @main 去跑，这边是 `swift test` 的一条用例。
/// 覆盖的仍是三种最难的情形：全角井号 / 相邻井号 / 带标点与空格的平台标签。

private let caption = "日常 #猫咪，#旅行。＃Travel #旅行#摄影 #猫🐱 #cafe\u{301} # #_生活"

@Test func namesCoverUnicodePunctuationAdjacentAndDuplicates() {
    let names = DYHashtag.names(in: caption)
    #expect(names == ["猫咪", "旅行", "Travel", "摄影", "猫🐱", "cafe\u{301}", "_生活"])
}

@Test func matchesPointAtTheOriginalString() {
    for match in DYHashtag.matches(in: caption) {
        let text = String(caption[match.range])
        #expect(text.hasPrefix("#") || text.hasPrefix("＃"), "范围必须能直接在原文里取到：\(text)")
    }
}

@Test func knownNamesKeepPunctuationAndSpaces() {
    let special = "教程 #C++ #New York #猫咪"
    #expect(DYHashtag.names(in: special, knownNames: ["C++", "New York"]) == ["C++", "New York", "猫咪"])
}

@Test func knownNamesWinOverOverlappingMatches() {
    // 已知标签 "a b" 与文案里裸写的 "#a" 有重叠：只保留覆盖更长的那一个，不重复计数
    let matches = DYHashtag.matches(in: "#a b 与 #a", knownNames: ["a b"])
    #expect(matches.count == 2)
    #expect(matches.map(\.name) == ["a b", "a"])
    // 按原文位置排序，而不是按匹配顺序
    #expect(matches[0].range.lowerBound < matches[1].range.lowerBound)
}

@Test func joinedEmojiStaysOneTag() {
    #expect(DYHashtag.names(in: "日常 #👩‍💻") == ["👩‍💻"])
}

@Test func keyFoldsCaseWidthAndNormalizesComposition() {
    #expect(DYHashtag.key("Travel") == DYHashtag.key("ｔｒａｖｅｌ"))
    #expect(DYHashtag.key("cafe\u{301}") == DYHashtag.key("café"))
    #expect(DYHashtag.key("猫咪") == DYHashtag.key("猫咪"))
}

@Test func nameTrimsPrefixAndRejectsJunk() {
    for input in ["", "  ", "#", "＃", "##猫", "#猫 #狗", "!!!", "猫\n狗"] {
        #expect(DYHashtag.name(from: input) == nil, "非法输入要拒绝：\(input)")
    }
    #expect(DYHashtag.name(from: "  ＃Ｔｒａｖｅｌ  ") == "Ｔｒａｖｅｌ", "去空白与井号，保留原名（大小写/宽度不在这里收敛）")
    #expect(DYHashtag.name(from: "a&b?/100%") == "a&b?/100%", "符号标签照收")
}

@Test func searchURLRoundTrips() {
    for name in ["旅行", "猫🐱", "👩‍💻", "C++", "New York", "a&b?/100%"] {
        #expect(DYHashtag.searchURL(for: name).flatMap(DYHashtag.searchName) == name, "往返：\(name)")
    }
    #expect(DYHashtag.searchName(from: URL(string: "https://example.com/?tag=test")!) == nil, "外部链接要拒绝")
    #expect(DYHashtag.searchName(from: URL(string: "douduo://hashtag")!) == nil, "没有 tag 参数就没有名字")
}
