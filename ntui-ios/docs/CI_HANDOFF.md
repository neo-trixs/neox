# neox iOS 构建链 —— 交接（2026-12-09）

## 真源与构建位

- 真源：`neo-trixs/Neo` → `app/ios/mobile/`（nt-ui 框架 + Neox 应用）
- CI 构建位：`neo-trixs/neox` → 分支 `ntui-ios` → 目录 `ntui-ios/`（单向镜像）
- 镜像脚本：`app/ios/mobile/scripts/mirror_to_neox.sh <stage-dir>`
- 隔离标识：工程 `NeoxNtUI.xcodeproj`、bundle id `com.neotrixs.neox.ntui`、
  workflow `ntui-ios.yml`（与该仓既有 `neox/` 应用零交集）

## 已验（实跑，非描述）

run `48288250580` @ neo-trixs/neox（分支 ntui-ios）**五 job 全绿**：

1. gate-tokens  —— 生成物 == design-tokens.json 副本
2. gate-swift   —— `✔ Test run with 91 tests passed`（11 suites，含交互内核/发送协议/RTL）
3. gate-package —— xcodegen + iphonesimulator + iphoneos Release
   → `neox-ntui-unsigned.ipa`（~544 KB，artifact `neox-ntui-unsigned-ipa`）
4. gate-shots   —— 冻结状态栏后截图 4 张 + 与基线逐像素比对，**差异 0.000%**
   （阈值 0.05%）：`---` 是假绿的根源就是状态栏时钟，已用
   `xcrun simctl status_bar override --time 9:41` 钉死
5. gate-ui      —— XCUITest 6 条，89.7s，`** TEST SUCCEEDED **`：
   进入会话 / 点气泡出回复横幅并取消 / 输入发送 / 切设置 / 换主题不崩

截图落点：`artifacts/ios-snapshots/device/{01-chatlist-light,02-chat-light,03-chat-dark,04-settings-light}.png`
像素核对结论：气泡底色/文字/尾巴位置正确（组末条尾巴外扩 ~6.3pt，接缝内凹），
暗色 outgoing #0B5FA5、incoming #232323、画布 #0A0A0A 均符合 token。

## 五处 CI 才暴露的问题（本机 macOS SDK 编不出来 / 本地跑不了）

0. `pip install pillow` 在 runner 上被 PEP 668 拒（externally-managed）⇒ 改独立 venv
0b. 模拟器状态栏时钟每分钟跳 ⇒ 截图基线差异 0.1–0.25%，阈值被迫放宽成假绿
    ⇒ `simctl status_bar override` 冻结 9:41 后差异降为 **0.000%**

1. `State.wrappedValue` 在 iOS SDK 里是 `@MainActor` ⇒ `NtState`/`NtStateObject` 需标 `@MainActor`
2. `UIDevice.current` 是 `@MainActor` ⇒ `NtDevice.family` 需标 `@MainActor`
3. xcodegen 直编 NtUI 源码 → `no such module 'NtUI'` ⇒ 改 `packages.NtUI.path: .`

## 复跑步骤

```bash
cd app/ios/mobile
./scripts/check.sh                      # 本地四道门
./scripts/mirror_to_neox.sh /tmp/ntui-stage
# 推镜像：用 Git Data API 或 clone 后 push 到 neo-trixs/neox:ntui-ios
#   （token 只走环境变量，勿落盘/勿提交）
```

## 未做

- 像素回归（现在只出图，不比对基线）
- UI 测试（截图靠 `NEOX_SCREEN` 启动参数定初始屏幕）
- 语音/文件/贴纸气泡、声音反馈

## gate-ui（XCUITest）已收口（2026-12-09）

**全绿记录：run `48428452313`（5 个 job 全部 success）**

gate-ui 侧：`48363786959`（6 tests）、`48371091517`（6 tests）、
`48419606597`（9 tests）、`48428452313`（9 tests，全绿那次）——
`Executed 9 tests, with 0 failures`（201s）。

第二轮新增的 3 条：`test07SearchZeroResultRescue`（搜索无结果 → 救援按钮恢复列表）、
`test08UnreadClearedOnOpen`（打开会话后未读清零，用 `accessibilityValue` 断言）、
`test09LargeTextStillUsable`（`-UIPreferredContentSizeCategoryName
UICTContentSizeCategoryAccessibilityXL` 下仍能打开会话并发送）。

### 根因与最终解法（踩了 5 个坑，逐个记录）

| # | 现象 | 根因 | 解法 |
|---|------|------|------|
| 1 | `no such module 'NtUI'` | NtUI 源码直编进 app target | `packages.NtUI.path: .` 走本地 SwiftPM 包 |
| 2 | `The bundle identifier for Neox couldn't be read. No such file: .../Neox` | Xcode 把 `TEST_TARGET_NAME` 当路径拼到 `$(BUILT_PRODUCTS_DIR)/` 后且**不补 `.app`** | 不改工程，改用 `-xctestrun` 直接跑 |
| 3 | `Cannot test target "NeoxUITests": UITargetAppPath should be provided` | 同上的另一半：xctestrun 里没有目标 app 绝对路径 | 跑前用 `plistlib` 给 xctestrun 写 `UITargetAppPath` |
| 4 | `SimError 405 Unable to lookup in current state: Shutdown` | gate-ui job 没启模拟器 | `simctl boot` + `bootstatus -b` |
| 5 | 失败时无逐条原因 | 结果只在 `.xcresult` 里 | 加 `xcresulttool get test-results summary/tests`（`if: failure()`） |

关键解法（workflow 片段）：build-for-testing 之后，用 plistlib 往
`*.xctestrun` 里写 `UITargetAppPath = <绝对路径>/Neox.app`，再用
`xcodebuild test-without-building -xctestrun <file> -destination "id=$UDID" -parallel-testing-enabled NO` 跑。

### 环境噪音（与代码无关）

GitHub 的 macOS runner 在 2026-12-09 时段频繁排队（单次 15–25 分钟）、
偶发 `cancelled`（本次 gate-swift / gate-package 各被取消过一次）。
复跑即可；判断是不是真红，先看 job 的 `conclusion` 是不是 `cancelled`，
不要只看整个 run 的红色。
