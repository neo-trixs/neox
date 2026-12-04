# 下一步（给新会话/新上下文的交接单）

> 上下文快用尽时写的。按顺序做，**不许并行**。每一步都有一道门。

## 0. 先查 CI（唯一入口，别猜）

```sh
T=$(cat ~/.gh_pat); RID=$(curl -sS -H "Authorization: Bearer $T" \
  "https://api.github.com/repos/neo-trixs/neox/actions/runs?per_page=1" \
  | python3 -c "import sys,json;d=json.load(sys.stdin)['workflow_runs'][0];print(d['id'])")
curl -sSL -H "Authorization: Bearer $T" \
  "https://api.github.com/repos/neo-trixs/neox/actions/runs/$RID/jobs" \
  | python3 -c "import sys,json;[print(j['name'],j['status'],j['conclusion']) for j in json.load(sys.stdin)['jobs']]"
```

- `in_progress` → **停手**，只回一句「还在跑」
- `success` → 走 1
- `failure` → 拉日志：`.../actions/jobs/<JID>/logs`，`grep ': error: '`，只修那一批，**推一次就等**

⚠️ workflow 有 `cancel-in-progress: true`：**推太快会取消上一轮**，等于把编译结论弄没。一次只推一批。

## 1. 写盘收敛（26 处 → 0，收益最大）

清单：`docs/architecture/write-path-inventory.md`

- DYStore 存 **JSON Data**，所以**读和写必须成对改**。只改写侧 → `bool(forKey:)` 回落默认值 → **静默数据丢失**，比不改更糟。
- 一批 3–5 对，改完 `python3 scripts/test_naming_layers.py`，L3 写盘数必须下降。
- 起点建议：`DYAccounts.swift`（2 处，读写都在同文件，最容易对成对）。

## 2. 核心件下迁 `neox/Core/`

`DYStore.swift` / `DYDisplayPlan.swift` / `DYCancellable.swift` → `neox/Core/`。
xcodegen 源根是 `neox/`，目录自动进工程；搬完 `xcodegen generate` + 全量 `swiftc -parse` + 查引用。

## 3. L3 三条压到 0 后翻阻断

`scripts/test_naming_layers.py` 现在只阻断 L0 两条。视图直取引擎(2) / 写盘(26) / 裸 Task?(9) 压到 0 后同样翻成 `assert`。

## 4. 两个引擎还零调用点

- `DYDisplayPlan` → 接 `DYFeedPager`（**最后做**：碰滚动偏移+播放器+预缓存，必须真机验）
- `DYCancellable` → 替换视图里 9 个 `@State private var ...: Task<`

## 门清单（当前全绿）

```
scripts/test_store_engine.py      # DYStore 单写者/合并/广播/迁移收口
scripts/test_display_plan.py      # diff 计划 7 组（含「应用后逐位等于新列表」）
scripts/test_cancellable.py       # 取消语义 4 组
scripts/test_layer_boundary.py    # 模型只 Foundation / DYAweme 位置
scripts/test_neo_brain.py         # 大脑协议+组合+注入+瓜果页不直取引擎
scripts/test_naming_layers.py     # 分层收敛度（L0 阻断，其余报告）
```

## 纪律（踩过的坑）

1. **门的「禁某字符串」必须跳过 `//` 注释行** —— 两次被自己的说明文字绊倒。
2. **`#if compiler(>=6.2)` 是错判据**：CI 的 Swift ≥6.2 但 SDK 只有 iOS 18.5/26，符号不存在照样编不过。
   iOS 26/27 API 一律用 `#if NEOX_DUO_APIS`（默认不定义）。
3. **本机无 iOS SDK**：`swiftc -parse` 只查语法，类型错误只有 CI 会抓。别把 parse 当验证。

---

## 阻塞项（2026-12-04，`987dd162` step 10 红）

**根因已定位，不要再猜配置。** `Tab` 是 **iOS 18** 的 `TabView` 构造 API，两处调用点没有隔离：

```
neox/DouyinFeedView.swift:3588  Tab("我的", systemImage:"person.crop.circle", value: DYMainTab.mine)
neox/DouyinFeedView.swift:3599  Tab("消息", …)
neox/DouyinFeedView.swift:3607  Tab("首页", …)
neox/DYForwardLayoutProbe.swift:20/21/24   同样三处
```

连带错误 `'buildExpression' is unavailable: this expression does not conform to 'View'`
是这三处的下游症状 —— **修掉 `Tab` 它就消失**，不要单独去修它。

为什么真机绿、模拟器红：`-destination 'generic/platform=iOS'` 那一步没编到
`DYForwardLayoutProbe` 所在 target，而 `test` 会编全部 target。

**修法（二选一，推荐 A）**

A. iOS 16 回落（部署目标不动）：

```swift
TabView(selection: Binding(get: { mainTab }, set: { mainTab = $0 })) {
    DYMineScreen(...).tabItem { Label("我的", systemImage: "person.crop.circle") }
        .tag(DYMainTab.mine)
    DYMessagesScreen(...).tabItem { Label("消息", systemImage: "bubble.left.and.bubble.right") }
        .tag(DYMainTab.messages)
        .badge(noticeUnread)
    ...
}
```

B. `#if NEOX_DUO_APIS` 包住新写法，`#else` 给 A 的旧写法，`#endif`。

**判据**

```sh
xcodebuild test -project neox.xcodeproj -scheme neox -sdk iphonesimulator \
  -destination 'platform=iOS Simulator,name=iPhone 16,OS=latest' \
  -only-testing:neoxCoreTests CODE_SIGNING_ALLOWED=NO
```

绿了才算修好。绿之前**不要**搬目录、不要写经验记忆。

---

## 单测挂起：已定位到「test host 启动」，不是用例

证据链（逐步缩小，每步都是实测）：

```
1  整块 12min 超时        → 只知道「挂了」
2  拆三步                  → 编译 success、simctl boot success（拿到 UDID）
3  加 XCTest 30s/60s 超时   → 日志里**没有任何 Test Case 行**
```

**没有 `Test Case ... passed/failed` = 用例一行都没开始跑**，所以挂点在
`neoxCoreTests` 拉起 test host（`neox` App）的那一步 —— App 启动后卡住。

最可能的启动阻塞（按嫌疑排序，未验证）：
1. `NeoxApp.init()` 里的 `Task { @MainActor in … DYPassportVerify / DYSessionWatch }`
   在无网 CI 上等网络
2. `URLCache.shared` 512MB 磁盘初始化
3. `DYStorageFiles.cleanLeftoversAtLaunch()` 扫 caches

**修法（下次直接做）**：在 App 启动早期加测试逃逸

```swift
// NeoxApp.init() 开头
if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
    return   // 测试不跑真实启动引导，只给 test host 一个空壳
}
```

判据：日志出现 `Executed 3 tests, with 0 failures`。

**IPA 不受影响**：`89d44b56` / `9fff1e09` 均 success，artifact 已产出。
测试步骤是 `continue-on-error`，它红不影响打包 —— 这是有意的解耦。

## 经验（这些坑都是本对话实测踩的，不要重犯）

| # | 坑 | 判据 |
| --- | --- | --- |
| 1 | **`grep` 读编译器输出会定位到错行** | 用 `xcbeautify --renderer github-actions`，错误行带真实 file:line |
| 2 | 门的「禁某字符串」**会咬到自己的注释** | 检查前先 strip `//` 开头的行（已犯 2 次） |
| 3 | `#if compiler(>=6.2)` 是**错判据** | CI 的 Swift ≥6.2 但 SDK 只有 18.5；iOS 26/27 API 一律 `#if NEOX_DUO_APIS` |
| 4 | `continue-on-error` **救「失败」，救不了「不返回」** | 任何跑外部进程的步骤都必须配 `timeout-minutes` |
| 5 | `cancel-in-progress: true` **会吞掉上一轮结论** | group 里加 `${{ github.sha }}`，关闭 cancel（已犯 2 次） |
| 6 | 改一处就假定「别处同形」 | 实际踩了 4 次（Tab 3 处漏网、DDCompat 类型名、DYStore.remove 所属类） |
| 7 | 测试断言**绑死存储实现细节** | 只断言可观察行为；DYStore 落盘形态是它自己的事 |
| 8 | YAML `run: \|` 里**内联多行解释器顶格会撑破 block scalar** | 用纯 shell / awk，别嵌 python heredoc |
| 9 | `swiftc -parse` **只查语法**，不是验证 | 类型错误只有 CI 会抓；别把 parse 当绿灯 |
