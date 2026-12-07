import XCTest
@testable import neox

/// 统一媒体源（瓜果 + 抖音推荐合成一条流）的纯逻辑判据。
/// 三条用户要求落在这里：**打通合并**、**去除重复**、**去除无法播放**。
final class DYUnifiedMediaTests: XCTestCase {
    private func item(_ id: String, kind: DYMediaKind, media: String? = nil,
                      cover: String? = nil, duration: String? = nil) -> DYMediaItem {
        DYMediaItem(id: id, kind: kind, title: "标题-\(id)", summary: nil,
                    cover: cover, mediaURL: media, pageURL: nil,
                    sourceID: "s1", sourceName: "站源一", tags: ["标签A"],
                    publishDate: nil, durationText: duration, scoreText: nil)
    }

    func testVideoMapsToPlayableAweme() throws {
        let aweme = try XCTUnwrap(DYUnifiedMedia.aweme(
            from: item("v1", kind: .video, media: "https://cdn.example.com/a.m3u8", cover: "https://cdn.example.com/c.jpg")))
        XCTAssertEqual(aweme.id, "mango-v1")
        XCTAssertEqual(aweme.play, "https://cdn.example.com/a.m3u8")
        XCTAssertEqual(aweme.author.name, "站源一")
        XCTAssertEqual(aweme.images, [])
        XCTAssertEqual(aweme.hashtagNames, ["标签A"])
        XCTAssertEqual(aweme.awemeType, 0)
    }

    func testGalleryMapsWithCoverAsImage() throws {
        let aweme = try XCTUnwrap(DYUnifiedMedia.aweme(
            from: item("i1", kind: .image, cover: "https://cdn.example.com/p.jpg")))
        XCTAssertEqual(aweme.images, ["https://cdn.example.com/p.jpg"])
        XCTAssertNil(aweme.play)
        XCTAssertEqual(aweme.awemeType, 68)
    }

    /// 放不出来的不进流：视频没地址、图集没封面、纯文本都不该占一屏。
    func testUnplayableItemsAreDropped() {
        XCTAssertNil(DYUnifiedMedia.aweme(from: item("v2", kind: .video, media: nil, cover: "https://x/c.jpg")))
        XCTAssertNil(DYUnifiedMedia.aweme(from: item("v3", kind: .video, media: "ftp://x/a.mp4")))
        XCTAssertNil(DYUnifiedMedia.aweme(from: item("i2", kind: .image, cover: nil)))
        XCTAssertNil(DYUnifiedMedia.aweme(from: item("t1", kind: .text)))
        XCTAssertNil(DYUnifiedMedia.aweme(from: item("a1", kind: .audio, media: "")))
    }

    /// 去重：同一地址（签名不同的查询串不算差异）只留第一条。
    func testMergeDedupesByPlaybackURL() throws {
        let a = try XCTUnwrap(DYUnifiedMedia.aweme(
            from: item("v1", kind: .video, media: "https://cdn.example.com/a.m3u8?sign=1")))
        let b = try XCTUnwrap(DYUnifiedMedia.aweme(
            from: item("v1-dup", kind: .video, media: "https://cdn.example.com/a.m3u8?sign=2")))
        let c = try XCTUnwrap(DYUnifiedMedia.aweme(
            from: item("v9", kind: .video, media: "https://cdn.example.com/b.m3u8")))
        let merged = DYUnifiedMedia.merge([a], [b, c])
        XCTAssertEqual(merged.map(\.id), ["mango-v1", "mango-v9"], "同地址应被去掉，不同地址要保留")
    }

    /// 两条流各自内部也不能重复
    func testMergeIsIdempotent() throws {
        let a = try XCTUnwrap(DYUnifiedMedia.aweme(from: item("v1", kind: .video, media: "https://x/a.mp4")))
        XCTAssertEqual(DYUnifiedMedia.merge(DYUnifiedMedia.merge([a], [a]), [a]).count, 1)
    }

    func testDurationTextParsing() {
        XCTAssertEqual(DYUnifiedMedia.seconds("24:33"), 1473)
        XCTAssertEqual(DYUnifiedMedia.seconds("1:02:03"), 3723)
        XCTAssertEqual(DYUnifiedMedia.seconds("45 分"), 45)
        XCTAssertEqual(DYUnifiedMedia.seconds(nil), 0)
        XCTAssertEqual(DYUnifiedMedia.seconds("—"), 0)
    }
}
