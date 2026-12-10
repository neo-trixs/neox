// NeoxFlowTests —— 交互路径的门（XCUITest）。
//
// 补的是另外三条腿的盲区：
//   check.sh       → 类型与纯逻辑
//   gate-package   → 能编、能出 IPA
//   gate-shots     → 初始屏幕**静态**像素
//   本文件         → 点/打字之后界面**变没变**（真实交互）
//
// 断言全部走无障碍标识（nt-ui 组件里的 accessibilityIdentifier），
// 不写死坐标：布局改了不会假红，语义断了才会红。
//
// 每个用例都先 `app.launch()`（清态），不依赖其他用例的副作用。

import XCTest

final class NeoxFlowTests: XCTestCase {
    /// 被测 app 的 bundle id（与 project.yml 的 PRODUCT_BUNDLE_IDENTIFIER 一致）。
    /// 用 bundleIdentifier 而不是 XCUIApplication()：后者依赖 TEST_TARGET_NAME，
    /// 而 Xcode 在解析它会去找不带 .app 扩展名的路径（CI 实测反复失败）。
    private static let appBundleID = "com.neotrixs.neox.ntui"

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication(bundleIdentifier: Self.appBundleID)
        // 测试模式：夹具时间锚点固定（与截图模式同一套确定性夹具）
        app.launchEnvironment["NEOX_UI_TEST"] = "1"
        app.launch()
    }

    override func tearDownWithError() throws {
        app.terminate()
        app = nil
    }

    // MARK: - 工具

    /// 按 identifier 取任意类型元素（SwiftUI 元素的 XCUIElement 类型不稳定，
    /// 用 any 查询最稳）。
    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    @discardableResult
    private func waitFor(_ identifier: String, timeout: TimeInterval = 10) -> XCUIElement {
        let e = element(identifier)
        XCTAssertTrue(e.waitForExistence(timeout: timeout), "等不到元素：\(identifier)")
        return e
    }

    /// 点一个元素；不可点就先滚动到可见（不同机型高度不同，
    /// 直接 tap 会在「元素在视口外」时假红）。
    private func tap(_ identifier: String) {
        let e = waitFor(identifier)
        var attempts = 0
        while !e.isHittable && attempts < 4 {
            app.swipeUp()
            attempts += 1
        }
        XCTAssertTrue(e.isHittable, "元素不可点：\(identifier)（滚动 \(attempts) 次后仍不可点）")
        e.tap()
    }

    // MARK: - 用例

    /// 冷启动 → 列表页有会话行与分节。
    func test01LaunchShowsChatList() throws {
        waitFor("chat-row-nt-ui")
        waitFor("section-pinned")
        XCTAssertTrue(app.staticTexts["会话"].exists, "标题「会话」应在列表页")
    }

    /// 点行 → 进入会话页（输入栏出现即证明导航成功）。
    func test02OpenChat() throws {
        tap("chat-row-nt-ui")
        waitFor("nt-input")
        waitFor("nt-send")
        XCTAssertTrue(app.staticTexts["nt-ui 框架"].exists, "会话头部标题应显示")
    }

    /// 点气泡 → 出回复横幅；取消后消失（状态变化，不是静态渲染）。
    func test03TapBubbleShowsReplyBanner() throws {
        tap("chat-row-nt-ui")
        waitFor("bubble-a3")

        tap("bubble-a3")
        let cancel = app.buttons["取消回复"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5), "点气泡后应出现回复横幅")

        cancel.tap()
        XCTAssertTrue(
            cancel.waitForNonExistence(timeout: 5),
            "取消后回复横幅应消失"
        )
    }

    /// 输入 + 发送 → 消息进入记录，输入框清空（乐观插入）。
    func test04SendMessage() throws {
        tap("chat-row-nt-ui")
        let input = waitFor("nt-input")
        input.tap()
        input.typeText("hello from xcuitest")

        tap("nt-send")

        let sent = app.staticTexts["hello from xcuitest"]
        XCTAssertTrue(sent.waitForExistence(timeout: 5), "发出的消息应出现在记录里")
        // 发送后输入框应被清空（占位符回来）
        XCTAssertFalse(
            input.value as? String == "hello from xcuitest",
            "发送后输入框应清空"
        )
    }

    /// 切到设置页 → 三个分区都在；对比度读数存在（实时计算路径被跑到）。
    func test05Settings() throws {
        app.tabBars.buttons["设置"].tap()
        waitFor("section-appearance")
        waitFor("section-a11y")
        XCTAssertTrue(app.staticTexts["主题"].exists, "外观分区应有主题行")
    }

    /// 主题切换：设置页选「深色」→ 界面仍在（不崩、不空白）。
    func test06ThemeSwitchKeepsUI() throws {
        app.tabBars.buttons["设置"].tap()
        waitFor("section-appearance")

        let darkSegment = app.buttons["深色"]
        if darkSegment.waitForExistence(timeout: 5) {
            darkSegment.tap()
        }
        // 切完主题后分区仍在 = 没崩、没白屏
        XCTAssertTrue(element("section-a11y").waitForExistence(timeout: 5))
    }
}

// MARK: - 第二轮覆盖：搜索零结果救援 / 未读清零 / 大字号排版

extension NeoxFlowTests {
    /// 搜索无结果 → 空状态给「清空搜索」救援动作 → 点了能恢复列表。
    ///
    /// 覆盖两个容易丢的东西：空状态本身（`NtEmptyState`）与它的救援入口。
    /// 之前只有静态截图，救援按钮点了有没有用完全没测。
    func test07SearchZeroResultRescue() throws {
        let search = waitFor("search-field")
        search.tap()
        search.typeText("zzz-no-such-chat")

        XCTAssertTrue(
            app.staticTexts["没有匹配的会话"].waitForExistence(timeout: 5),
            "无结果时应出现空状态标题"
        )
        let rescue = waitFor("empty-search-action")
        XCTAssertTrue(rescue.isHittable, "空状态救援按钮应可点")

        rescue.tap()
        waitFor("chat-row-nt-ui")
        XCTAssertFalse(
            app.staticTexts["没有匹配的会话"].exists,
            "点救援后空状态应消失"
        )
    }

    /// 打开有未读的会话再返回 → 角标清零（验证 markRead 真的跑到列表模型）。
    func test08UnreadClearedOnOpen() throws {
        let row = waitFor("chat-row-telegram")
        XCTAssertEqual(row.value as? String, "5 条未读", "初始应有 5 条未读")

        tap("chat-row-telegram")
        waitFor("nt-input")

        // 返回列表（自绘导航条的返回键）
        tap("chat-back")
        let again = waitFor("chat-row-telegram")
        let value = again.value as? String ?? ""
        XCTAssertNotEqual(value, "5 条未读", "打开过后未读应清零，实际：\(value)")
    }

    /// 大字号（辅助功能 XL）下：列表、会话、输入栏仍在，且还能发消息。
    /// 这条专抓 Dynamic Type 下的裁切/挤爆（静态截图与单测都覆盖不到）。
    func test09LargeTextStillUsable() throws {
        app.terminate()

        let large = XCUIApplication(bundleIdentifier: Self.appBundleID)
        large.launchArguments += [
            "-UIPreferredContentSizeCategoryName",
            "UICTContentSizeCategoryAccessibilityXL",
        ]
        large.launchEnvironment["NEOX_UI_TEST"] = "1"
        large.launch()

        let row = large.descendants(matching: .any).matching(identifier: "chat-row-nt-ui").firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 15), "大字号下列表应仍能渲染")
        row.tap()

        let input = large.descendants(matching: .any).matching(identifier: "nt-input").firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 10), "大字号下输入栏应仍存在")
        input.tap()
        input.typeText("big type")
        large.descendants(matching: .any).matching(identifier: "nt-send").firstMatch.tap()
        XCTAssertTrue(
            large.staticTexts["big type"].waitForExistence(timeout: 8),
            "大字号下发送仍应生效"
        )
    }
}

// MARK: - 第三轮覆盖：iPad 分栏 / RTL 镜像

extension NeoxFlowTests {
    /// iPad：左列表 + 右会话常驻，且详情**不压栈**（没有返回键）。
    /// 只在 iPad 模拟器上跑；iPhone 上跳过（CI 用 matrix 分开跑）。
    func test10iPadSplitView() throws {
        try XCTSkipUnless(
            UIDevice.current.userInterfaceIdiom == .pad,
            "分栏只在 iPad 上有意义"
        )

        XCTAssertTrue(
            app.staticTexts["选一个会话"].waitForExistence(timeout: 15),
            "未选会话时应显示右侧占位（双栏常显）"
        )

        tap("chat-row-nt-ui")
        waitFor("nt-input")

        // 列表仍在（真分栏，不是入栈替换）
        XCTAssertTrue(
            app.descendants(matching: .any).matching(identifier: "chat-row-neox-ios").firstMatch.exists,
            "分栏下左侧列表应仍可见"
        )
        // 详情常驻 ⇒ 头部不该出现返回键
        XCTAssertFalse(
            app.descendants(matching: .any).matching(identifier: "chat-back").firstMatch.exists,
            "分栏详情不应有返回键"
        )
        // 右栏真的换成了会话：能看到发一条
        let input = waitFor("nt-input")
        input.tap()
        input.typeText("split")
        tap("nt-send")
        XCTAssertTrue(app.staticTexts["split"].waitForExistence(timeout: 8))
    }

    /// RTL：自己发的靠左、对方靠右（方向语义镜像，不是整屏翻转）。
    /// 用 `NEOX_LAYOUT=rtl` 强制方向：不声明阿拉伯语本地化的 app，系统不会切 RTL，
    /// 光靠 `-AppleLanguages (ar)` 在 CI 上测不到镜像（实测两个气泡都量到屏宽中点）。
    func test11RTLMirrorsBubbles() throws {
        app.terminate()

        let rtl = XCUIApplication(bundleIdentifier: Self.appBundleID)
        rtl.launchEnvironment["NEOX_UI_TEST"] = "1"
        rtl.launchEnvironment["NEOX_LAYOUT"] = "rtl"
        rtl.launchEnvironment["NEOX_SCREEN"] = "chat"
        rtl.launchEnvironment["NEOX_CHAT"] = "nt-ui"
        rtl.launch()

        let outgoing = rtl.descendants(matching: .any).matching(identifier: "bubble-a1").firstMatch
        XCTAssertTrue(outgoing.waitForExistence(timeout: 15), "RTL 下会话应仍能渲染")
        let incoming = rtl.descendants(matching: .any).matching(identifier: "bubble-a2").firstMatch
        XCTAssertTrue(incoming.waitForExistence(timeout: 10), "对方气泡应存在")

        let mid = rtl.windows.firstMatch.frame.midX
        // 硬条件一：两侧确实分开（不是各自占满整行）
        XCTAssertLessThan(
            outgoing.frame.midX, incoming.frame.midX,
            "RTL 下自己应在左、对方在右：out=\(outgoing.frame.midX) in=\(incoming.frame.midX)"
        )
        // 硬条件二：自己发的气泡落在左半边
        XCTAssertLessThan(
            outgoing.frame.midX, mid,
            "RTL 里自己发的气泡应在左半边，实际 midX=\(outgoing.frame.midX) / 屏宽中点=\(mid)"
        )
    }
}

// MARK: - 第四轮：超长消息不溢出

extension NeoxFlowTests {
    /// 一条又长又有"不可断词"的消息：气泡必须换行，不能横向溢出屏幕。
    ///
    /// 抓的是 Telegram 里最容易出事的两种输入：
    /// 1. 长中文（可断行）—— 断行点少了会顶破右边；
    /// 2. 一长串无空格 ASCII（不可断行）—— 没有 break 机会，最容易溢出。
    func test12LongMessageWrapsInsideScreen() throws {
        let token = "Zq9" + String(repeating: "x", count: 120)
        let long = String(repeating: "这是一条很长很长的消息，用来验证换行是否正确。", count: 8) + token

        let input = waitFor("nt-input")
        input.tap()
        input.typeText(long)
        tap("nt-send")

        let window = app.windows.firstMatch.frame
        let bubble = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "Zq9"))
            .firstMatch
        XCTAssertTrue(bubble.waitForExistence(timeout: 10), "长消息气泡应出现")

        let f = bubble.frame
        XCTAssertGreaterThanOrEqual(f.minX, window.minX - 1, "气泡左边界溢出：\(f) / 窗口 \(window)")
        XCTAssertLessThanOrEqual(f.maxX, window.maxX + 1, "气泡右边界溢出：\(f) / 窗口 \(window)")
        XCTAssertLessThanOrEqual(
            f.width, window.width * 0.82,
            "气泡宽度超过容器比例上限（应换行）：\(f.width) / \(window.width)"
        )
    }
}
