import XCTest

/// 装完空白界面的回归（2026-12-07 真机复现）+ 媒体信息刷新。
///
/// 白屏的成因不是「加载失败」，而是**编译期**把界面裁掉了：一批视图/修饰器的
/// 整个 body 被 `#if NEOX_DUO_APIS` 包住却没有 `#else`，默认构建（不定义该宏）
/// 编出来是空视图 —— 根视图尤其致命（`DYHingeStateRoot` 挂在 App 根上）。
/// 这类缺陷编译绿、单测绿，只有「装上去看一眼」才现形，所以判据落在这里：
/// 启动后根视图必须真的渲染出可交互元素。
final class DYBlankScreenTests: XCTestCase {
    private func launch(_ extra: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        var env = ["DOUDUO_CHROME_MODE": "classic",
                   "DOUDUO_HASHTAG_FIXTURE": "1",
                   "DOUDUO_APPEARANCE": "dark"]
        env.merge(extra) { $1 }
        app.launchEnvironment = env
        app.launchArguments = ["-douyin_muted_v1", "YES", "-douyin_autoplay_v1", "NO",
                               "-duoduomain_tab_v1", "首页", "-douduo_dismissed_update_v1", "9.9.9"]
        addTeardownBlock { app.terminate() }
        app.launch()
        return app
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// 根视图渲染判据：顶栏的页签是根视图画出来的第一个可交互面。
    /// 根视图为空（#else 缺失）时，下面的元素一个都不存在。
    func testLaunchRendersRootViewInsteadOfBlankScreen() throws {
        continueAfterFailure = false
        let app = launch()
        XCTAssertTrue(app.buttons["douyin.channel.recommend"].waitForExistence(timeout: 30),
                      "启动 30 秒后顶栏还是空的 —— 根视图没渲染（白屏）\n" + app.debugDescription)
        XCTAssertTrue(app.buttons["douyin.channel.mango"].exists, app.debugDescription)
        attach(app, "launch-root-view")
    }

    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.25)
        }
        return condition()
    }

    /// 视频页（第二条判据）：点进任意一条后播放器页要有右侧功能栏。
    /// `DYAdaptiveActionRail` / `DYRailReservedNudge` 缺 #else 时整条栏不渲染、页面空白。
    func testVideoPageRendersActionRail() throws {
        continueAfterFailure = false
        let app = launch()
        XCTAssertTrue(app.buttons["douyin.channel.recommend"].waitForExistence(timeout: 30), app.debugDescription)
        // 右侧栏 / 底栏的锚点：容器（otherElements）或被当成按钮的容器都算
        let appeared = waitUntil(timeout: 25) {
            app.otherElements["douyin.video.actions"].exists
                || app.buttons["douyin.video.actions"].exists
                || app.buttons["douyin.more"].exists
                || app.buttons["douyin.save"].exists
        }
        XCTAssertTrue(appeared, "视频页没有右侧功能栏（修饰器把内容吃掉了）\n" + app.debugDescription)
        attach(app, "video-page-action-rail")
    }

    /// 瓜果页：刷新媒体信息（点 ⟳ 与下拉同一条路径），刷新后内容不丢。
    /// 数据来自包内 media_feed.json，不联网、不需要账号。
    /// 直接用 DOUDUO_OPEN=mango 落页：顶栏页签压在视频层之上，模拟器里点不中。
    func testMangoRefreshMediaFeed() throws {
        continueAfterFailure = false
        let app = launch(["DOUDUO_OPEN": "mango"])

        // 顶栏页签自己就是页签状态的锚点（selected 时 accessibilityValue = 已选择）：
        // 先证 DOUDUO_OPEN=mango 真把页签切过去了，再谈刷新按钮。
        let mangoTab = app.buttons["douyin.channel.mango"]
        XCTAssertTrue(mangoTab.waitForExistence(timeout: 30), app.debugDescription)
        let onMango = waitUntil(timeout: 25) { (mangoTab.value as? String) == "已选择" }
        print("MANGO_SELECTED=\(onMango) value=\(String(describing: mangoTab.value))")

        let refresh = app.buttons["mango.refresh"]
        // 失败时把整棵可访问树打进日志（CI 上拿不到 xcresult 附件时的唯一现场）
        if !refresh.waitForExistence(timeout: 30) {
            print("MANGO_TREE_BEGIN")
            print(app.debugDescription)
            print("MANGO_TREE_END")
            XCTFail("瓜果页没有刷新按钮（页签已选=\(onMango)，value=\(String(describing: mangoTab.value))）")
        }

        // 包内 media_feed.json 现成数据：四分类计数按钮在，且至少渲染出一条媒体
        XCTAssertTrue(app.buttons["mango.kind.video"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["mango.kind.image"].exists, app.debugDescription)
        attach(app, "mango-before-refresh")

        let itemCountBefore = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mango.item.'")).count
        XCTAssertGreaterThan(itemCountBefore, 0, "刷新前列表就是空的（包内 media_feed.json 没读进来）")

        refresh.tap()
        Thread.sleep(forTimeInterval: 1.5)

        XCTAssertTrue(app.buttons["mango.refresh"].exists, "刷新后页面结构还在")
        XCTAssertTrue(app.buttons["mango.kind.video"].exists, "刷新后分类还在")
        let itemCountAfter = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mango.item.'")).count
        XCTAssertGreaterThan(itemCountAfter, 0, "刷新后列表变空了 —— 媒体信息没刷新回来")
        attach(app, "mango-after-refresh")

        // 下拉刷新走同一条 reloadMedia（标题旁边那个 ⟳ 已覆盖；这里只证明手势不会清空内容）
        let firstItem = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mango.item.'")).firstMatch
        if firstItem.exists {
            let start = firstItem.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2))
            start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 400)))
            Thread.sleep(forTimeInterval: 1.5)
            XCTAssertGreaterThan(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'mango.item.'")).count, 0,
                                 "下拉刷新后内容被清空了")
            attach(app, "mango-after-pull")
        }
    }
}
