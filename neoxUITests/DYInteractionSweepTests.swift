import XCTest

/// 交互扫描：把每个屏幕当前「可点的东西」逐个点一遍，只做两件事 ——
/// 1. 记下点了什么、点完 App 还在不在（on-device 崩溃会被 `state` 抓到）；
/// 2. 每一步留一张截图（失败时必留，成功时抽样），供人事后看。
///
/// 判据不写死在断言里，而是打成 `SWEEP_TAP id=… ok=1/0` 行，由
/// `scripts/uitest_inventory.py --coverage <log>` 对比全量标识符清单算覆盖率。
/// 这样「每个交互都测过」是一条可核对的数，而不是一句口号。
///
/// 环境变量：
///   SWEEP_MAX    每个屏幕最多点多少个（默认 30）
///   SWEEP_SHARD / SWEEP_SHARDS  分片（默认 0/1 = 不切）
///   SWEEP_KEEP=1 每个点都留截图（默认只留失败与每屏最后一张）
///
/// 安全边界：带副作用的标识符（send / publish / upload / delete / logout / submit /
/// feedback / report / pay / verify …）一律不点 —— 扫描是「摸界面」，不是「造数据」。
final class DYInteractionSweepTests: XCTestCase {
    /// 调试锚点与只读文本不点（点了没意义，还会污染日志）
    private let ignore: Set<String> = [
        "douyin.currentID", "douyin.rate", "douyin.toast", "douyin.debug.open",
    ]
    /// 副作用：不点
    private let forbidden = ["send", "publish", "upload", "delete", "remove", "logout",
                             "submit", "feedback", "report", "pay", "verify", "unfollow",
                             "clear", "reset", "wipe"]
    /// 点完之后能把界面收拾干净的东西（按顺序找第一个存在的）
    private let dismissIDs = ["douyin.options.close", "douyin.comments.close",
                              "douyin.forward.close", "whatsnew.close",
                              "douyin.search.back", "douyin.list.back"]

    private var tapped = 0
    private var skipped = 0
    private var crashes = 0

    // MARK: - 基础设施

    private func launch(_ env: [String: String]) -> XCUIApplication {
        let app = XCUIApplication()
        var merged = ["DOUDUO_CHROME_MODE": "classic", "DOUDUO_APPEARANCE": "dark",
                      "DOUDUO_HASHTAG_FIXTURE": "1", "DOUDUO_GRID_FIXTURE": "1",
                      "DOUDUO_SELF_FIXTURE": "1"]
        merged.merge(env) { $1 }
        app.launchEnvironment = merged
        app.launchArguments = ["-douyin_muted_v1", "YES", "-douyin_autoplay_v1", "NO",
                               "-duoduomain_tab_v1", "首页", "-duoduo_dismissed_update_v1", "9.9.9"]
        app.launch()
        return app
    }

    /// 当前屏上带标识符、可点的元素（按 identifier 排序，保证分片稳定）
    private func candidates(_ app: XCUIApplication) -> [(String, CGRect)] {
        var seen: [String: CGRect] = [:]
        let query = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier != '' AND identifier != nil"))
        for index in 0..<query.count {
            let element = query.element(boundBy: index)
            let id = element.identifier
            guard !id.isEmpty, seen[id] == nil else { continue }
            let frame = element.frame
            guard frame.width > 8, frame.height > 8 else { continue }
            seen[id] = frame
        }
        return seen.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    private func shard(of id: String, index: Int, shards: Int, shard: Int) -> Bool {
        guard shards > 1 else { return true }
        return index % shards == shard
    }

    private func dismiss(_ app: XCUIApplication) {
        for id in dismissIDs where app.buttons[id].exists && app.buttons[id].isHittable {
            app.buttons[id].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            Thread.sleep(forTimeInterval: 0.4)
            return
        }
        if app.sheets.count > 0 || app.otherElements["douyin.bottomBar"].exists == false {
            app.swipeDown()
            Thread.sleep(forTimeInterval: 0.3)
        }
    }

    private func ensureAlive(_ app: XCUIApplication) -> Bool {
        if app.state == .runningForeground { return true }
        crashes += 1
        app.launch()
        Thread.sleep(forTimeInterval: 1.5)
        return app.state == .runningForeground
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// 一个屏幕的通用扫描。返回后由各测试自己判断（这里不让单点失败把整条用例判红）。
    private func sweep(_ name: String, env: [String: String], anchor: String) {
        let maxTaps = Int(ProcessInfo.processInfo.environment["SWEEP_MAX"] ?? "") ?? 30
        let shards = Int(ProcessInfo.processInfo.environment["SWEEP_SHARDS"] ?? "") ?? 1
        let shard = Int(ProcessInfo.processInfo.environment["SWEEP_SHARD"] ?? "") ?? 0
        let keepAll = ProcessInfo.processInfo.environment["SWEEP_KEEP"] == "1"

        let app = launch(env)
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30), "\(name): App 没起来")
        // 等首屏稳（视频页要 decode，太快枚举会拿到中间态）
        _ = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@", anchor))
            .firstMatch.waitForExistence(timeout: 30)

        let list = candidates(app).filter { id, _ in
            !ignore.contains(id) && !forbidden.contains { id.lowercased().contains($0) }
        }
        print("SWEEP_SCREEN name=\(name) ids=\(list.count) shards=\(shards) shard=\(shard)")

        var done = 0
        for (index, item) in list.enumerated() {
            guard done < maxTaps, shard(of: item.0, index: index, shards: shards, shard: shard) else { continue }
            let id = item.0
            let frame = item.1
            guard frame.midY > 60, frame.midY < app.frame.height - 20, frame.midX > 2,
                  frame.midX < app.frame.width - 2 else {
                skipped += 1
                print("SWEEP_TAP id=\(id) ok=0 reason=offscreen")
                continue
            }
            done += 1
            // 坐标点：不走 AX 的 scroll-to-visible（视频层上会报 kAXErrorCannotComplete）
            app.coordinate(withNormalizedOffset: .zero)
                .withOffset(CGVector(dx: frame.midX, dy: frame.midY))
                .tap()
            Thread.sleep(forTimeInterval: 0.6)

            let alive = ensureAlive(app)
            tapped += 1
            print("SWEEP_TAP id=\(id) ok=\(alive ? 1 : 0)")
            if !alive { attach(app, "\(name)-\(id)-crash") ; continue }
            if keepAll || done % 10 == 0 { attach(app, "\(name)-\(done)-\(id)") }
            dismiss(app)
            // 已经不在这个屏幕了（点了导航类元素）就回来，免得后面全是同一页
            if !app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@", anchor))
                .firstMatch.exists {
                app.terminate()
                app.launch()
                _ = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@", anchor))
                    .firstMatch.waitForExistence(timeout: 20)
            }
        }
        attach(app, "\(name)-final")
        print("SWEEP_DONE name=\(name) tapped=\(tapped) skipped=\(skipped) crashes=\(crashes)")
    }

    // MARK: - 各屏幕（每个一个用例，红在哪一目了然）

    func testSweepFeed() {
        sweep("feed", env: [:], anchor: "douyin.channel.recommend")
    }

    func testSweepSearch() {
        sweep("search", env: ["DOUDUO_OPEN": "search"], anchor: "douyin.search.field")
    }

    func testSweepMine() {
        sweep("mine", env: ["DOUDUO_OPEN": "mine"], anchor: "douyin.mine.title")
    }

    func testSweepMessages() {
        sweep("messages", env: ["DOUDUO_OPEN": "messages"], anchor: "douyin.messages.root")
    }

    func testSweepComments() {
        sweep("comments", env: ["DOUDUO_OPEN": "comments"], anchor: "douyin.comments.panel")
    }

    func testSweepSettings() {
        sweep("settings", env: ["DOUDUO_SETTINGS_PROBE": "1"], anchor: "settings.autoPip")
    }

    /// 瓜果页：模拟器里顶栏页签点不中（见 DYBlankScreenTests 的注释），
    /// 这里走「更多 → 瓜果」这条真实用户路径；两者都失败就把本屏记成未触达，不假装点过。
    func testSweepMango() {
        let app = launch([:])
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 30))
        guard app.buttons["douyin.module.menu"].waitForExistence(timeout: 20) else {
            print("SWEEP_SCREEN name=mango ids=0 reason=no-module-menu")
            return
        }
        app.buttons["douyin.module.menu"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        if app.buttons["douyin.module.item.mango"].waitForExistence(timeout: 5) {
            app.buttons["douyin.module.item.mango"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            Thread.sleep(forTimeInterval: 1.0)
        }
        if app.buttons["mango.refresh"].waitForExistence(timeout: 10) {
            // 已经在瓜果页：直接扫这一屏
            let list = candidates(app)
            print("SWEEP_SCREEN name=mango ids=\(list.count)")
            for (id, frame) in list where !forbidden.contains(where: { id.lowercased().contains($0) }) {
                app.coordinate(withNormalizedOffset: .zero)
                    .withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
                Thread.sleep(forTimeInterval: 0.5)
                let alive = app.state == .runningForeground
                tapped += 1
                print("SWEEP_TAP id=\(id) ok=\(alive ? 1 : 0)")
                if !alive { crashes += 1; break }
            }
            attach(app, "mango-final")
        } else {
            print("SWEEP_SCREEN name=mango ids=0 reason=unreachable")
        }
        print("SWEEP_DONE name=mango tapped=\(tapped) skipped=\(skipped) crashes=\(crashes)")
    }
}
