import XCTest
@testable import neox

/// 瓜果页「刷新媒体信息」的数据层判据（真跑在 test host 里，不需要模拟器 UI）。
///
/// 为什么不做成 UI 测试：模拟器里顶栏「推荐/瓜果」页签压在视频层之上，XCUITest 的
/// 点击进不去（2026-12-07 CI 实测两轮：AX scrollToVisible 报 kAXErrorCannotComplete，
/// 坐标点击也没切页）。而刷新本身是一条纯数据路径 ——
/// `DYMediaStore.load()` 每次重读 `media_feed.json`（Documents 覆盖包内），
/// 这里就把这条路径按三种状态钉死：包内能读、Documents 能覆盖、覆盖撤掉后能回到包内。
/// 界面那一层另有 `DYBlankScreenTests` 证明根视图真渲染（白屏回归）。
final class DYMediaSourceTests: XCTestCase {
    private var documentsFeed: URL?

    override func setUpWithError() throws {
        documentsFeed = DYMediaStore.documentsURL()
        if let documentsFeed { try? FileManager.default.removeItem(at: documentsFeed) }
    }

    override func tearDownWithError() throws {
        if let documentsFeed { try? FileManager.default.removeItem(at: documentsFeed) }
    }

    /// 包内 media_feed.json 必须真的在包里且能解析（「媒体信息」不是空的）。
    func testBundledFeedLoads() throws {
        let url = try XCTUnwrap(DYMediaStore.bundledURL(), "包内没有 media_feed.json —— 打包时漏了 Resources")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let feed = DYMediaStore.load()
        XCTAssertGreaterThan(feed.sources.count, 0, "包内媒体源为空")
        XCTAssertGreaterThan(feed.items.count, 0, "包内媒体条目为空")
        // 包内种子只装"能直接取到的公开数据"（书 / 电台 / 资讯）。
        // 视频不来自种子文件：抖音视频是运行时时拉取的（原生源，登录态还要 cookie），
        // 所以在种子里断言"必须有视频"等于要求把运行时数据写死进包里 —— 那条断言改成正向的：
        //   · 种子里每条数据的源都必须是放行名单里的（否则就是"装进包里也点不开"）；
        //   · 视频这一类的供给方（抖音）必须在放行名单里。
        for item in feed.items {
            XCTAssertTrue(DYSourcePolicy.isLive(item.sourceID), "包内种子含未放行的源：\(item.sourceID)")
        }
        XCTAssertTrue(DYSourcePolicy.isLive("douyin"), "视频源的供给方抖音没有放行")
        XCTAssertFalse(feed.items(kind: .text, source: nil, query: "").isEmpty, "包内种子的文字条目为空")
    }

    /// 刷新读的是 Documents 覆盖：写一份进去，下次 load 必须拿到它，且筛选跟着变。
    func testDocumentsOverrideWinsOnReload() throws {
        let documents = try XCTUnwrap(documentsFeed, "没有 Documents 目录")
        let baseline = DYMediaStore.load()

        // 字段要写全：DYMediaSource/DYMediaItem 的 `capabilities` / `tags` 是**非可选**属性，
        // 合成 Codable 只认 CodingKeys、不吃默认值（本机实测：少这两个键 → keyNotFound → 退回包内）。
        let payload = """
        {"version":1,"generatedAt":"test-reload",
         "sources":[{"id":"t-reload","name":"刷新用源","adult":false,"capabilities":[]}],
         "items":[{"id":"t-1","kind":"video","title":"刷新后的条目","sourceID":"t-reload",
                   "sourceName":"刷新用源","tags":[]}]}
        """
        try payload.data(using: .utf8)!.write(to: documents)

        let refreshed = DYMediaStore.load()
        XCTAssertEqual(refreshed.generatedAt, "test-reload", "刷新没读到 Documents 覆盖的那份")
        XCTAssertEqual(refreshed.sources.count, 1)
        XCTAssertEqual(refreshed.items(kind: .video, source: nil, query: "").count, 1)
        XCTAssertEqual(refreshed.items(kind: .video, source: nil, query: "刷新后").first?.id, "t-1",
                       "刷新后按关键词筛不到新条目")

        // 撤掉覆盖 = 再刷一次必须回到包内那一份（不是把空结果留在界面上）
        try FileManager.default.removeItem(at: documents)
        let back = DYMediaStore.load()
        XCTAssertEqual(back.items.count, baseline.items.count, "撤掉 Documents 后没回到包内数据")
    }

    /// 坏 JSON 不许把整页搞成空的非预期状态：解析失败要退回包内那份。
    func testBrokenOverrideFallsBackToBundle() throws {
        let documents = try XCTUnwrap(documentsFeed)
        try "{ not json".data(using: .utf8)!.write(to: documents)
        let feed = DYMediaStore.load()
        XCTAssertGreaterThan(feed.items.count, 0, "Documents 里是坏 JSON 时没有回退到包内数据")
    }
}
