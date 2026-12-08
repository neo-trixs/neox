# 核心进化机制（上帝视角的那一份）

这份文档只回答一个问题：**这个仓库怎么保证「装到手机上不翻车」这件事不再靠运气。**
不是流程口号，每一条都对应仓库里一个会跑的东西。

## 0. 一次事故的复盘，定了后面全部设计

白屏事故：12 处 `#if NEOX_DUO_APIS` 把整个 `body` 包住、没有 `#else`，宏默认关着 ⇒
编译成 `EmptyView`。**编译通过、测试全绿、装上全黑。**

三条结论，逐条变成了机制：

| 结论 | 机制 |
| --- | --- |
| 「能编译」不代表「有画面」：`EmptyView` 是合法 SwiftUI | **L2 离屏渲染反证**：`scripts/test_duo_api_fallback_render.swift` 用真 `ImageRenderer` 数像素，缺 `#else` = 0 像素 |
| 静态判据只能管「文本形状」，管不住运行结果 | **验证阶梯**（下面第 1 节）：每层不依赖下一层，但上层没跑不许说 done |
| 模拟器 XCUITest 点不到某些控件（`kAXErrorCannotComplete`），覆盖假象 | **L3 真机驱动**：`scripts/device_drive.py` 按 a11y id 在真机上点 |

## 1. 验证阶梯：四层，各自独立可跑

| 层 | 是什么 | 工具 | 需要什么 |
| --- | --- | --- | --- |
| **L0 静态** | 源码形状/契约（键真接线、参数顺序、媒体源可放） | `scripts/test_*.py`（87 个） | python |
| **L1 纯逻辑** | 不碰 UI 的逻辑，`swift test`，带覆盖率门槛 | `neoxCoreTests/` | swift |
| **L2 离屏渲染** | 真 SwiftUI 渲出像素，`ImageRenderer` 数非透明像素 | `scripts/test_duo_api_fallback_render.swift` | macOS + SwiftUI |
| **L3 真机** | 装上真机，按 a11y id 点、等、截图、读日志 | `scripts/device_drive.py` + iphone-control | 一台手机 |

**规矩**：说「做完了」之前，得说清跑到第几层。只跑到 L0 就说「验证过」= 撒谎。
CI 里 L0/L1/L2 全跑；L3 在开发者本机跑（GitHub runner 上没有真机，所以 CI 只跑
用假 MCP 服务端验驱动逻辑的 `scripts/test_device_drive.py`）。

## 2. 教训 → 判据：一条经验必须变成一个会红的脚本

任何一次事故/返工，交付物里必须包含一个**能红的判据**，否则这次教训不算吸收。

当前的关键几条：

| 教训 | 判据 |
| --- | --- |
| `#if` 包住 body 没 `#else` ⇒ 白屏 | `test_duo_api_fallbacks.py`（静态）+ `test_duo_api_fallback_render.swift`（像素） |
| 特性表的键写成常量就没人接线 | `test_feature_catalog.py` |
| 参数顺序写反只有 CI 编到才报 | 同上（按 struct 声明顺序校验每个调用） |
| 媒体源里塞了没有 `mediaURL` 的条目 ⇒ 视频转圈 | `test_neo_media_sources.py` |
| 真机点两下（`delivery=unknown` 时重试） | `test_device_drive.py` |
| **判据写了没人跑 = 假防线** | `test_gate_manifest.py` + `scripts/run_gates.py` |

## 3. 判据必须被强制执行的机制（刚刚补上的最大窟窿）

发现：仓库有 87 个判据脚本，CI 只点名跑了 10 个。剩下 77 个**从未执行**，
其中 47 个早已烂掉（引用了改名前的老文件、锚点字符串漂移）。

修法：

1. `scripts/run_gates.py` 自动发现并**并行**跑全部 `test_*.py`（8 并发，约 50 秒）。
   新增判据不用改 CI。
2. `config/gates-quarantine.json` 是**隔离台账**：跑不过的可以登记，但必须写
   `reason`（为什么红）和 `fix`（怎么修），且有 `budget`。
3. 台账**只准减不准增**：`run_gates.py` 在 `len(items) > budget` 时直接失败；
   `test_gate_manifest.py` 再核一遍，并检查「登记了但文件已不存在」「没写原因」。
4. 台账里的判据一旦转绿，`run_gates.py` 会点名要求你**立刻删掉那一条**，
   否则下次它又红了没人知道。
5. `test_gate_manifest.py` 还管三件结构性正确：
   - CI 里引用的脚本必须存在（没有幽灵引用）；
   - CI 必须调用 `run_gates.py`（不许退回点名模式）；
   - **模拟器链路的范围判断必须覆盖 `neox/**`**：白屏是编译期产生的，只改视图也会黑，
     所以视图改动不许被当作「便宜的改动」跳过。

当前读数：`判据 87 个：绿 40，红 47（全部在台账内，台账外 0）；结论：通过`。

## 4. 烧台账的顺序（并行修复的编排）

47 个红的按「红的性质」分三类，修法完全不同，所以并行推进而不是逐个啃：

| 类别 | 数量 | 修法 | 谁先 |
| --- | --- | --- | --- |
| 锚点漂移（`substring not found` / `ValueError`） | 26 | 判据按旧源码切片，锚点字符串改名了。只改判据、不动产品代码 | 先做，一次能清一大片 |
| 断言与实现不一致（`AssertionError: 中文说明`） | 20 | 读两边代码判定谁对：产品代码错了就改代码，判据过时了就废弃并写清理由 | 逐个判，最花时间 |
| 判据自带 swiftc 探针编译失败 | 1 | 按当前 Swift 版本修探针 | 顺手 |

**并行方式**：三类互不依赖（改判据 vs 改产品代码 vs 修探针），可以同时开；
同一类内部按文件分组（一个文件一个 agent），避免同一个文件两处改动打架。

## 5. 单一真源登记

同一件事只能有一个真源，否则两处都会漂：

| 什么 | 唯一的家 | 别人只能 |
| --- | --- | --- |
| 运行时交互标识符 | `scripts/uitest_inventory.py` 扫源码 | `device_drive.py` 读它并展开两处插值 |
| 特性开关表 | `neox/Features/DYFeature.swift` | 面板/设置页只引用，不各写一遍键 |
| 不可调项的值 | `DYFeatureCatalog.applyVendorDefaults()` | 启动时压回默认，别在别处再写一遍 |
| 媒体源清单 | `config/neo-media-sources.json` → `neox/Resources/media_feed.json` | 只通过 `scripts/neo_media_sources.py` 改 |
| 判据清单 | `scripts/run_gates.py` 自动发现 | 台账只登记「暂时红」的，不登记「不跑」的 |

## 6. 实时合并主树

- 每次 CI 绿就 ff 到 `main`；不留长分支。
- 未经过 CI 的推断不许写进 `main` 的文档当事实。
- 出现「只有装上才发现」的问题 ⇒ 立即补一条 L2 或 L3 的判据，再合。

## 3b. 判据本身也可能是假的：空洞探针

`run_gates.py` 保证「判据被执行」，它管不了「判据在验的东西还在不在」。

两类假防线：

| 类型 | 表现 | 谁抓 |
| --- | --- | --- |
| 烂掉 | 引用改名前的老文件 ⇒ 直接红（47 个就是这样被发现的） | `run_gates.py` + 隔离台账 |
| 空洞 | 断言「源码必须含 X」，X 早已不存在，或断言的是从未被写过的 Y ⇒ 永远绿 | `scripts/gate_vacuity_probe.py` |

空洞探针的做法：抽出判据里「要求源码出现」的字面量（`"X" in body` / `.index("X")`），
只保留真像 Swift 代码片段的那些；一个判据如果 ≥3 个这样的字面量**全部**在 `neox/**` 里找不到，
判为疑似空洞。预算 `config/gates-vacuity-budget.json` 只准减不准增。

当前读数：`疑似空洞判据 0 个（预算 0）` —— 这是修掉探针自身三处误报之后的结果，
不是一开始就 0：环境变量、流水线路径这类测试夹具一开始都被误判，所以探针也要有自己的判据。

## 3c. 判据的扫描范围：绿灯照亮的那片代码，可能不是它该管的那片

空洞探针管「断言的字符串不存在」，盲区探针管「扫的位置不对」。两种真实事故：

| 事故 | 后果 | 现在谁抓 |
| --- | --- | --- |
| `glob("*.swift")` 不递归 | `neox/Features/` 的功能中心 id 一个没进清单（361→364）；线程守卫看不见子目录播放器 | `gate_scope_probe.py` A 项 |
| 代码下沉进 `Packages/NeoxCore` | `DYResumePolicy` 搬走后判据仍读 App 层 ⇒ 报 RED；`DYAccountSnapshot` 搬进 `neox/Models/` ⇒ 判据直接读不到文件 | `gate_scope_probe.py` B 项 |

判据必须跟着代码搬家 —— 这条不靠自觉，靠探针：不递归扫描、或断言了只存在于 `Packages/`
的符号却又不读 `Packages/`，都会被点名。预算 `config/gates-scope-budget.json` 只准减。

当前读数：`判据盲区 0 个（预算 0）`。

## 环境坑：本机到 GitHub 的 HTTP/2 会静默失败

`git push` 返回 0、无输出，远端却没动（`ls-remote` 仍是旧 sha）。原因在 HTTP/2 层。
遇到「push 说成功但远端不变」时，先加：

```
git -c http.version=HTTP/1.1 push origin main
```

这条已经在本机反复救过场；不要靠重试碰运气，直接降到 HTTP/1.1。

## 里程碑：隔离台账清零（47 → 0）

`config/gates-quarantine.json` 的 `items` 现在是空的，`budget: 0`。
这不是「把红的删掉」——每一条都是先判定谁对（代码 or 判据），再动对应那一侧：

- 代码搬了家 → 判据按符号/标记找文件（`scripts/gate_support.py`）
- 夹具需要跨模块依赖 → 直接编 `Packages/NeoxCore` 源码，不依赖链接产物
- 断言写的是旧设计 → 改判据（如 `onChange` → `ddOnChange`、环境光不再给自由开关）
- 实现真的丢了/成了死代码 → 删死代码（`layoutAModuleButton`、`ambientOn`）
- 需要 UIKit 的类被当纯逻辑编 → 补最小 stub，把要验的行为真跑起来

铁律仍然有效：台账只准减不准增。将来有判据烂掉，先登记再修，登记时必须写清原因与修法。

## 判据基础设施也有判据（防回潮）

台账清零后最容易复发的方式，是「helper 悄悄失灵」或「路径悄悄指向空气」。
这两条 meta 判据就是为此存在的：

| 判据 | 盯什么 | 已验证会红 |
| --- | --- | --- |
| `test_gate_support.py` | `find_symbol` 找不到符号时必须**响亮报错**，不能静默返回空；`balanced_block` 必须按花括号配平；`block` 缺结束锚点必须报错 | 是（自测含 6 项，其中 2 项是反向用例） |
| `test_gate_paths.py` | 所有 `test_*.py` 里写死的源码路径必须存在 | 是（故意写一个 `neox/DoesNotExist.swift` 的探针判据，立刻点名） |

判据数量因此到 93 条，全绿。新增判据不用登记，meta 判据自动扫。

## CI 会被「下一次 push」取消（不是失败）

工作流开了 `concurrency: cancel-in-progress`。所以：
- 在一次构建中途 push 新提交 → 老的那次变成 `cancelled`
- `gh run view --json conclusion` 在 run 层面可能报 `failure`，但 job 结论是 `cancelled`

判断方法：看 job 的 conclusion（`cancelled` ≠ `failed`）。
要拿到产物就等最新一次跑完；别在构建途中推代码，除非你不在乎那次产物。
