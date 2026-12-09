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
        XCTAssertTrue(app.buttons["douyin.tab.recommend"].waitForExistence(timeout: 30),
                      "启动 30 秒后底部标签栏还是空的 —— 根视图没渲染（白屏）\n" + app.debugDescription)
        // INS 风格三标签必须在：推荐 / 信息 / 我
        XCTAssertTrue(app.buttons["douyin.tab.messages"].exists, app.debugDescription)
        XCTAssertTrue(app.buttons["douyin.tab.mine"].exists, app.debugDescription)
        // 顶栏那一排（关注/推荐/直播 + 信息 + 我）已删：这是「App 顶栏压住系统状态栏」的结构性修复，
        // 它必须**不存在**，否则重叠会原样回来。
        XCTAssertFalse(app.buttons["douyin.channel.recommend"].exists,
                       "顶栏页签又回来了 —— 会跟系统状态栏重叠\n" + app.debugDescription)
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
        XCTAssertTrue(app.buttons["douyin.tab.recommend"].waitForExistence(timeout: 30), app.debugDescription)
        // 右侧栏 / 底栏的锚点：容器（otherElements）或被当成按钮的容器都算
        let appeared = waitUntil(timeout: 25) {
            app.otherElements["douyin.video.actions"].exists
                || app.buttons["douyin.video.actions"].exists
                || app.buttons["douyin.like"].exists
                || app.buttons["douyin.comments"].exists
        }
        XCTAssertTrue(appeared, "视频页没有右侧功能栏（修饰器把内容吃掉了）\n" + app.debugDescription)
        attach(app, "video-page-action-rail")
    }
}
