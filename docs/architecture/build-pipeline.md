# 构建流水线（唯一口径）

> `8763be7` 之后实测写下的。谁改 `.github/workflows/build-unsigned-ipa.yml` 前先读这篇。

## 一、一份产物、一条旁路

```
push / workflow_dispatch
        │
        ├─ 主链（必须绿）──→ dist/neox-<ver>-build<N>-unsigned.ipa  （artifact: neox-unsigned-ipa）
        │
        └─ 旁路（continue-on-error，失败只丢结论不丢 IPA）
                              └─ 核心单测真执行
```

**不变量：测试链路任何一步红，IPA 仍必须产出。** 为此旁路上的每一步都带
`continue-on-error: true`，且下游步骤带 `if: env.UDID != ''`（选不到模拟器就整段跳过，
而不是让 job 停在半步）。违反这条的代价是：`5763be7` 把选模拟器做成了硬失败，
那次 run 一条 IPA 都没出（回归）。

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
