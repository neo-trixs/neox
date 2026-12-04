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
