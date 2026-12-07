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

⚠️ workflow 已改成 `cancel-in-progress: false` + group 带 sha，但**别一次推多批**：
每轮 8–15 分钟，结论比排队时间值钱。

## 1. 写盘收敛（26 处 → 0，收益最大）

清单：`docs/architecture/write-path-inventory.md`

- DYStore 存 **JSON Data**，所以**读和写必须成对改**。只改写侧 → `bool(forKey:)` 回落默认值 → **静默数据丢失**，比不改更糟。
- 一批 3–5 对，改完 `python3 scripts/test_naming_layers.py`，L3 写盘数必须下降。
- 起点建议：`DYAccounts.swift`（2 处，读写都在同文件，最容易对成对）。

## 2. 核心件下迁 `neox/Core/` ✅ 已做（`ba1a2bf`）

`DYStore.swift` / `DYDisplayPlan.swift` / `DYCancellable.swift` 已在 `neox/Core/`。
三道门读的路径已跟着改（`test_store_engine.py` / `test_display_plan.py` / `test_cancellable.py`）。
以后再搬文件：先 grep `scripts/*.py` 里的路径，门是写死文件名的。

## 3. L3 三条压到 0 后翻阻断

`scripts/test_naming_layers.py` 现在只阻断 L0 两条。视图直取引擎(2) / 写盘(26) / 裸 Task?(12) 压到 0 后同样翻成 `assert`。

## 4. 两个引擎还零调用点

- `DYDisplayPlan` → 接 `DYFeedPager`（**最后做**：碰滚动偏移+播放器+预缓存，必须真机验）
- `DYCancellable` → 替换视图里 12 个 `@State private var ...: Task<`
  - 已经补好它缺的那一块：`cancelAll()`（非终态，句柄可复用），否则「换参数就重起」会被 `dispose` 一律拒掉。
  - 接线模板：`@State private var work = DYCancellable()`；重起 = `work.cancelAll(); work.run { … }`；
    页面消失 = `work.dispose()`；**不许**再用 `Task { … }` 直接塞 `@State`。

## 门清单（当前全绿）

```
scripts/test_store_engine.py      # DYStore 单写者/合并/广播/迁移收口
scripts/test_display_plan.py      # diff 计划 7 组（含「应用后逐位等于新列表」）
scripts/test_cancellable.py       # 取消语义：dispose 终态 / cancelAll 非终态 / 迟挂即取消 / 自动摘挂
scripts/test_layer_boundary.py    # 模型只 Foundation / 模型必须在 Models/（新违规即红，历史 11 条记账）
scripts/test_neo_brain.py         # 大脑协议+组合+注入+瓜果页不直取引擎
scripts/test_naming_layers.py     # 分层收敛度（L0 阻断，其余报告）
scripts/test_sim_runtime.py       # 模拟器挑选与 dyld fallback（WebKit bug 293831）
scripts/test_core_coverage.py     # NeoxCore 行覆盖 ≥50%（swift test --enable-code-coverage + llvm-cov）
scripts/test_duo_api_fallbacks.py # NEOX_DUO_APIS 必须留 #else 兜底（缺了 = 装完白屏；12 个具名面 + 整块形状）
```

运行时反证（不是 python，走 macOS 真 SwiftUI 离屏渲染，不需要 iOS SDK）：

```sh
swiftc -parse-as-library -o /tmp/duo-api-probe scripts/test_duo_api_fallback_render.swift && /tmp/duo-api-probe
```

## 已交付这一轮（2026-12-05 上午）

| 提交 | 事情 | 判据 |
| --- | --- | --- |
| `cd955ef` | 巨文件拆完后两道门还指着旧路径 → 改成扫整个视图层；顺手把 3 个模型下迁 `Models/` | 本地 7/7；CI 编译过 |
| `76ea21d` | P4 核心单测 4 组（DYStore / DYDisplayPlan / DYCancellable / 推荐纯函数） | CI `Executed 24 tests`（1 条是测试自己漏 flush，`d384db4` 已修） |
| `61796ba` | P3-1：流水线拆两个并行 job | ipa job 3m08s 出 IPA（原 10m 内串行）；tests job 8m36s 独立 |
| `ba1a2bf` | L1 核心件下迁 `neox/Core/` | 7/7 + 全量 parse 0 error |
| 本轮末尾 | `DYCancellable.cancelAll()`（非终态）—— 接视图前必须先有它 | 门 `test_cancellable.py` + Swift 用例 5 条 |

## 纪律（踩过的坑）

1. **门的「禁某字符串」必须跳过 `//` 注释行** —— 两次被自己的说明文字绊倒。
2. **`#if compiler(>=6.2)` 是错判据**：CI 的 Swift ≥6.2 但 SDK 只有 iOS 18.5/26，符号不存在照样编不过。
   iOS 26/27 API 一律用 `#if NEOX_DUO_APIS`（默认不定义）。
3. **本机无 iOS SDK**：`swiftc -parse` 只查语法，类型错误只有 CI 会抓。别把 parse 当验证。

---

## 已解决（2026-12-04 下午）：单测一条都不跑

**真因不是「test host 卡住」，是 WebKit bug 293831：**
部署目标 16.0 + WKWebView 桥接的 App 在 iOS 18.4+ 模拟器上 dyld 直接失败
（`libswiftWebKit.dylib` 不在那些 runtime 里），App 起不来 ⇒ 用例一条都跑不了。
之前的「12 分钟挂住」是同一件事的另一种表现。

**现在（`dd67933`）**：CI 日志出现 `Executed 2 tests, with 0 failures` ——
用例真跑了（不是「绿了但没跑」）。

修法（细节见 `build-pipeline.md`）：
- `scripts/sim_runtime_choice.py` 优先挑 < 18.4 的 runtime，否则算 fallback 路径
- `scripts/patch_xctestrun_env.py` 把 `DYLD_FALLBACK_LIBRARY_PATH` 写进 `.xctestrun`
- `build-for-testing` / `test-without-building` 必须同一个具体 destination（同 UDID）
- 测试链路全程 `continue-on-error` + `if: env.UDID != ''` ⇒ 再坏也不许吃 IPA

## 经验（这些坑都是本对话实测踩的）

重犯）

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
| 10 | **单测「绿」不等于「跑了」** | `continue-on-error` 会把 exit 65 洗成 success；判据只看 `Executed N tests` |
| 11 | **`simctl list devices -j` 的 devices 用 runtime id 作 key** | 设备对象没有 `runtimeIdentifier` 字段，按字段查一条都匹配不到 |
| 12 | **测试旁路红不许吃 IPA** | 旁路步骤一律 `continue-on-error` + `if: env.UDID != ''`，否则打包被跳过 |
