# 构建流水线（唯一口径）

> `8763be7` 之后实测写下的。谁改 `.github/workflows/build-unsigned-ipa.yml` 前先读这篇。

## 一、一份产物、两条并行链路

```
push / workflow_dispatch
        │
        ├─ job: ipa   （必须绿）──→ dist/neox-<ver>-build<N>-unsigned.ipa（artifact: neox-unsigned-ipa）
        │
        └─ job: tests （旁路）───→ neoxCoreTests 真跑 + test-ledger.txt（artifact: neox-core-test-log）
```

**不变量：测试链路任何一步红，IPA 仍必须产出。** 在 `cd955ef` 之前这条靠
「同一个 job 里 `continue-on-error` + `if: env.UDID != ''`」保证；现在再加一层结构保证：
两个 job 互不作为依赖，测试 job 整个挂掉也只是它自己的红。

（历史教训：`5763be7` 把选模拟器做成硬失败，那次 run 一条 IPA 都没出。）

### 一·五、为什么拆两个 job（P3 第一步，纯结构调整）

串行的账单（`772f53b` 实测，同一 runner）：编译 235s + build-for-testing 137s +
跑测 253s + 其余 ~50s ≈ 11min。其中跑测 253s 里用例只花 0.03s —— 全是模拟器起落和
xcodebuild 编排。两条链路本来就没有数据依赖（测试不读 IPA，IPA 不等测试），
所以并行后墙钟 ≈ `max(ipa, tests)` 而不是两者之和。

两个 job 各自缓存：`Vendor/VLCKit`（同 key 复用）、`build/Build/Intermediates.noindex`
（`restore-keys` 只做部分命中，命不中就是全量编，不会错）。

## 一·六、第三条链路：`core-package`（纯逻辑层，`swift test`，不碰模拟器）

纯逻辑（`DYStore` / `DYDisplayPlan` / `DYCancellable`）已经搬进 `Packages/NeoxCore` 这个 SPM 包，
CI 里是一个独立 job，直接 `swift test --package-path Packages/NeoxCore`：

| 链路 | 跑什么 | 两态实测 |
|---|---|---|
| `ipa` | Release 真机编译 + 打包上传 | **3m08s**（编译 146s），artifact 就绪 |
| `tests` | 模拟器 build-for-testing + 跑核心单测 | **8m36s**（测试靶 139s + 跑测 314s）—— 关键路径 |
| `core-package` | macOS 上 `swift test`，无模拟器、无 dyld 变通 | **52s（其中用例 0.6s，16 条）** |

三条链路同时跑（run 47464918237，全绿）：

| job | 耗时 | 说明 |
|---|---:|---|
| `core-package` | 52s | 16 条纯逻辑用例，0.6s 跑完，其余是装包与编译 |
| `ipa` | 265s（4m25s） | 编译 210s + 打包 11s —— **交付物 4 分半就绪** |
| `tests` | 379s | 现在是关键路径：模拟器测试靶 101s + 跑测 223s |
| **总墙钟** | **6m23s** | 串行版同规模要 11m33s |

**为什么值得单独一条链路**：模拟器跑同一批用例要 5min14s，其中几乎没有时间花在用例本身，
而是 boot、install、dyld 变通和 test host 启动。纯逻辑测试不需要 App 活着。

这条链路还顺手当**边界门**：`NeoxCore/Sources` 里一旦出现 `import UIKit|SwiftUI|WebKit`，
job 直接红 —— 纯逻辑层混进 UI 依赖，是「以后再也压不下去」的开头。

同一条链路现在还有第二条判据：**行覆盖率 ≥ 50%**（`scripts/test_core_coverage.py`，T9）。
它自己跑带 `--enable-code-coverage` 的 `swift test`，再用 `llvm-cov` 按文件汇总
`Sources/NeoxCore` 的行覆盖。两态都验过：
`--threshold 90` ⇒ 退出码 1 并点名最差的 5 个文件；`--threshold 50` ⇒ 退出码 0。

覆盖率这一路怎么涨上来的（每一步都是 CI 读数，不是估的）：

| 时点 | 用例 | 行覆盖 | 关键动作 |
|---|---:|---:|---|
| 包刚建（3 个类型） | 16 | — | 只有 DYStore / DYDisplayPlan / DYCancellable |
| 第二批下沉（11 个文件） | 104 | **55.24%**（517/936） | 但 `DYFollowLiveLogic` 408 行 **0%** 拖着 |
| 补 `DYFollowLiveLogic` 27 组用例 | **129** | **89.00%**（833/936） | 该文件 0% → 77.45% |

一句话教训：**平均覆盖率会被单一个大文件绑架**。55% 的均值下面藏着「44% 的代码完全没测」，
所以逐文件表必须打出来看，不能只看 TOTAL。

合计口径：这一步会同时把逐文件表写进 job summary、把 `coverage.txt` 挂到 artifact
（`neox-core-package-log`）。上一版（`7839ae4`）只 warning 不阻断，而且用
`ls "$BIN"/NeoxCorePackageTests.xctest` 找测试可执行文件——包名是 `NeoxCoreTests`，
再叠一个 `|| true`，于是 TOTAL 取空、永远走 warning 分支：**数其实没测出来也不会红**。
现在读数直接来自 SwiftPM 导出的 llvm-cov JSON（`swift test --show-codecov-path`），
拿不到产物就报错退出，口径与本机逐位一致。

覆盖率之所以能谈，是因为用例换成了 **Swift Testing**：本机只有 Command Line Tools 时
XCTest.framework 不存在，`swift test` 在编译期就死（`unable to resolve module dependency:
'XCTest'`）—— 也就是说在这之前，"本机量覆盖率"根本不成立。同一批断言换框架后，
104 条用例 0.35 秒跑完。

代价要说清楚：包边界的类型必须 `public`，app 侧引用它的 5 个文件要 `import NeoxCore`。
这是唯一一次性的开销，换来的是增量编译与「不需要模拟器」的单测。

## 一·七、两处流水线调优的实测（T1 缓存 / T2 条件化）

### T1：DerivedData 改滚动缓存

原 key 用 `hashFiles(所有源码)` —— 每次提交换 key ⇒ `cache-hit` **永远 false**，
只能靠 `restore-keys` 前缀兜底。改成 key 带 `run_id`（每轮存一份新的）+ 前缀恢复，
再把 `ModuleCache.noindex` 一并纳入：

| | 编译 |
|---|---:|
| 改之前（同规模源码改动轮） | 210s ~ 235s |
| 改之后（纯 CI 改动轮，源码未变） | **122s** |
| 改之后（源码改动轮） | 171s |

缓存只缓存 Intermediates（.o / .swiftmodule），**不缓存 Products** —— 产物永远本轮现出，不会拿到陈的 app。

### T2：模拟器链路条件化（`scope` job）

新增 6 秒的 `scope` job 算「该不该跑模拟器测试」，`tests` 用 `needs` + `if` 挂上去：

| 改动碰到 | tests 跑不跑 |
|---|---|
| `neoxCoreTests/` `neoxTests/` `neoxUITests/` `Packages/` `project.yml` `neox/NeoxApp.swift` `neox/DYAccounts.swift` | 跑 |
| 只改视图 / 文档 / 流水线 | **跳过** |
| 手动 `workflow_dispatch`、取不到 base、首推、强推 | 一定跑（宁可多跑，不许假绿） |

**实测（只改 .github 的那一轮）**：总墙钟 **2m49s** —— `scope` 6s、`core-package` 41s、`ipa` 165s（编译 122s）、`tests` skipped。
同一条流水线在串行时代是 11m33s。

⚠ 别把这 2m49s 当常态：它对应「源码没变」的最优情况。改了源码的轮次仍是 ipa 4~5min，
碰到账号/测试/包边界的轮次还会把 tests（6~7min）拉起来（并行跑，墙钟取最大）。

## 二、三步测试结构（为什么必须拆三步）

| 步 | 命令 | 这一步证明什么 | 超时 |
| --- | --- | --- | --- |
| 1 选模拟器 + boot | `simctl boot` / `bootstatus -b` | 环境可用；UDID 拿到并写进 `$GITHUB_ENV` | 8min |
| 2 `build-for-testing` | 只编不跑 | 测试靶编得过 = 代码问题 vs 环境问题的分界 | 25min |
| 3 `test-without-building` | 只跑不编 | 用例真跑 | 10min |
| 2.5 注入 dyld fallback | 改 `.xctestrun` | 见第四节 | 2min |

**步 2 与步 3 必须用同一个具体 destination（同 UDID）。** 之前步 2 用
`generic/platform=iOS Simulator`、步 3 用具体 UDID，结果是 `exit 65` 且日志只有一行
`Testing started` —— 一条用例都没跑，却被 `continue-on-error` 报成 success，
「红的一直是假绿」。

## 三、七道门（本地，`scripts/resume.sh` 一次跑完）

```
store_engine      DYStore 单写者/合并/广播/迁移收口
display_plan      diff 计划 7 组（含「应用后逐位等于新列表」）
cancellable       取消语义 4 组
layer_boundary    模型只 Foundation / DYAweme 位置
neo_brain         大脑协议+组合+注入+瓜果页不直取引擎
naming_layers     分层收敛度（L0 阻断，其余报告）
sim_runtime       ★ 模拟器选择 + xctestrun 注入（本次新增）
```

`sim_runtime` 存在的理由：CI 上「挑错 runtime」和「fallback 路径拼错」的症状一模一样
——一条用例都不跑。这道门把它们钉在本地，代价 0.14s，省的是 10 分钟一轮的 CI。

目前 7/7 绿；构建/测试链路另有一道 CI 门（IPA 必须产出）。

## 四、WebKit bug 293831（踩得最贵的一次）

```
dyld: Library not loaded: /usr/lib/swift/libswiftWebKit.dylib
  Referenced from: neox.app/neox.debug.dylib
neox (24214) … Test crashed with signal abrt before starting test execution
```

部署目标 16.0 + WKWebView 桥接的 App，在 **iOS 18.4+ 模拟器**上必然起不来：
该 dylib 在那些 runtime 里没有（WebKit 293831，2025-05-30 报，修在 WebKit main）。
上游给的两条路：抬部署目标到 18.4（我们不接受），或给启动环境指 fallback。

我们的做法（两步，都在 CI 里）：

1. `scripts/sim_runtime_choice.py` —— **优先挑 < 18.4 的 runtime**（那条线没这个 bug），
   没有才退回最高版本并算出 `<runtimeRoot>/System/Cryptexes/OS/usr/lib/swift`。
2. `scripts/patch_xctestrun_env.py` —— 把 `DYLD_FALLBACK_LIBRARY_PATH` 写进 `.xctestrun`
   （`xcodebuild` 没有命令行开关能传环境变量）。找不到测试靶时**非 0 退出**：
   静默成功会让 CI 回到「一条用例都没跑却绿」。

> `simctl list devices -j` 的 `devices` **用 runtime identifier 作 key**，设备对象里没有
> `runtimeIdentifier` 字段。按字段查会一条设备都匹配不到（`dd67933` 前踩过一次）。

## 五、实测数据（同一仓库，同一 runner）

| 时间点 | 提交 | 单测 | CI 墙钟 |
| --- | --- | --- | --- |
| 2026-12-04 14:22 | `89d44b56` | 0 条（exit 65，被吞） | 14m52s |
| 2026-12-04 14:39 | `9fff1e09` | 0 条 | 15m44s |
| 2026-12-04 15:00 | `3da300d6` | 0 条 | 25m52s（含 showBuildSettings 对比步） |
| 2026-12-04 15:52 | `24a096c4` | 0 条（真因首次打出） | 15m04s |
| 2026-12-04 16:40 | `dd67933` | **2 条真跑通** | ~9m50s |
| 2026-12-05 09:42 | `772f53b`（四个巨文件拆完） | 2 条 | 10m40s（编译 235s / 测试靶 137s / 跑测 253s） |

### 编译时间这条线（拆文件不换收益，先看清楚）

Release 走 singlefile（WMO）编译模式，**拆文件不会让 Release 编译变快**：
`757c858`（拆 DouyinFeedView）与 `772f53b`（四个都拆完）的编译步都是 ~235s。
要真的把编译时间压下来只有两条：模块化（SPM 多 target 并行 + 增量）或减少代码量
（P2 把只用于调试的探针剔出 Release）。先把两条链路并行化拿到确定收益，再动这两条。

省时间的两刀：删掉 `showBuildSettings` 对比步（结论已进本文）、
`build-for-testing` 加 `-only-testing:neoxCoreTests`（不再编 6 个 UI 测试文件）。

## 六、纪律（每条都对应一次真实返工）

1. `continue-on-error` 救「失败」，**救不了「不返回」** ⇒ 任何跑外部进程的步骤都要 `timeout-minutes`。
2. 结论比排队时间重要 ⇒ `group: ipa-${{ github.ref }}-${{ github.sha }}` + `cancel-in-progress: false`。
3. 读编译器错误用 `xcbeautify --renderer github-actions`，不要 `grep` 原始输出 —— grep 出来的行号是错的。
4. 门的「禁某字符串」检查必须先 strip `//` 注释行，否则被自己的说明文字绊倒（犯过 2 次）。
5. `#if compiler(>=6.2)` 是错判据：CI 的 Swift ≥6.2 但 SDK 只有 18.5。iOS 26/27 API 一律 `#if NEOX_DUO_APIS`。
6. `swiftc -parse` 只查语法，不是验证；类型错误只有 CI 会抓。
7. 本机无 iOS SDK（只有 CLT）⇒ 本地做不了 `xcodebuild`，也跑不了模拟器。

## 七、本地怎么验

```sh
cd <workcopy>
for t in store_engine display_plan cancellable layer_boundary neo_brain naming_layers sim_runtime; do
  python3 scripts/test_$t.py >/dev/null 2>&1 && echo "✓ $t" || echo "✗ $t"
done
# 全绿后再 push，且一次只推一批 —— workflow 有 8~15min 的轮次
```
