# 内核规则（Kernel Rules）——从这轮 iOS 骨架里沉出来的 12 条

> 用途：下一个会话不必从零摸索。每条都是**被踩过一次**才写下的，
> 所以每条都带"症状 → 判定 → 做法"。
> 与 `ADJUDICATION.md` 的分工：那份说"什么是真的"，这份说"下次怎么少走弯路"。

---

## A. 可测性（最重要的一组）

### R1. 没有断言的改动不算做完
症状：功能写完了、截图看着对、我心里觉得对。
判定：E3（自我陈述）。
做法：先问"这条怎么在 CI 上红"，红不出来就说明还没测。

### R2. 可测性要自己给，不能指望系统副作用
症状：以为 `-AppleLanguages (ar)` 会切 RTL，实际不会（app 没声明该本地化）。
做法：把环境做成**可注入输入**（`NEOX_LAYOUT=rtl`、`NEOX_SCREEN=chat`、`NEOX_THEME=dark`），
在 Debug 下读、Release 忽略。测试钩子不是产品开关。

### R3. 无障碍元素的边界必须等于语义边界
症状：`bubble-a1` 的 `frame.midX == 屏宽中点`，RTL 断言永远假死；
     同时 VoiceOver 焦点横跨整屏、念一整行。
根因：`.accessibilityElement(children: .combine)` 挂在了含 `Spacer` 的外层容器。
做法：标识 + 手势 + `combine` 一起下移到**内容本体**；容器只负责排布。
副产品：手势挂在整行时，SwiftUI 会把整行合成一个元素，子元素标识直接不暴露——
           这也是"元素找不到"的常见原因。

### R4. 加参数 ≠ 接通
症状：`ChatScreen(showsBack:)` 加了，但调用点没改（`onBack: { dismiss() }` 少一个逗号匹配失败）。
做法：加开关时，同一次提交里必须有**证明开关起作用的断言**（本例：分栏里没有 `chat-back`）。
                `python replace` 之后一定 `grep` 确认命中。

### R5. 断言要量"关系"，不要量"绝对值"
症状：`midX < 屏宽/2` 这种绝对量，换设备尺寸就崩，且无法区分"布局对了"和"元素抓错了"。
做法：优先 `outgoing.midX < incoming.midX` 这类**相对关系**，再加一条绝对量当护栏。

---

## B. 构建与 CI

### R6. XCUITest 在 CI 上不要走 scheme 解析目标 app
症状：`The bundle identifier for Neox couldn't be read. No such file: .../Neox`
      → 换成 `TEST_TARGET_NAME: Neox.app` 后又报 `UITargetAppPath should be provided`。
根因：Xcode 把 `TEST_TARGET_NAME` 当**路径组件**拼，且不补 `.app`。
做法：`build-for-testing` → 用 `plistlib` 给 `*.xctestrun` 写
`UITargetAppPath = <abs>/Neox.app` → `test-without-building -xctestrun`。
另加两道保险：`simctl boot` + `bootstatus -b`（否则 `SimError 405 Shutdown`）、
`simctl install` 预装（测试按 bundle id 拉起）。

### R7. 两步构建，别用单步 `xcodebuild test`
单步时 `test` 与 app 构建竞争，同一配置时绿时红（实测 run 48295879616 绿 / 48299154690 红）。

### R8. 设备必须钉死，且基线是尺寸相关的
随机挑到 SE 会让像素门假红。`gate-shots` 基线 = iPhone 16 Pro @3x（1206×2622）。
iPad 走**另一条矩阵腿**，只跑分栏那条测试（boot 慢，不浪费全量）。

### R9. 失败必须有逐条原因
只在 `.xcresult` 里等于没有。`if: failure()` 时跑
`xcresulttool get test-results summary/tests`，把 `failureMessage` 打进日志。

### R10. 先看 `conclusion` 是不是 `cancelled`
GitHub macOS runner 会因排队/抢占取消 job。整个 run 红 ≠ 代码红。

---

## C. 结构

### R11. 分栏与入栈只差"详情放哪"，不该有两套 UI
做法：列表行抽 `rowLink(chat)`，`selection == nil` 走 `NavigationLink`，
非 nil 走 `Button` + 绑定。`NavigationSplitView` 竖屏要
`columnVisibility: .all` + `.navigationSplitViewStyle(.balanced)`，否则侧栏被收起就不是分栏。
详情页无返回键（`showsBack: false`），并 `.id(chatId)` 保证换会话时输入态重建。

### R12. token 是单一真源，视图里不许出现字面量
`design-tokens.json` → `gen_tokens.py` → `NtGeneratedTokens.swift`，CI 逐字节对账。
视图只消费 `NtTheme`；要新颜色/字号，先改 token 源，别在视图里写字面量。

---

## 附：一轮迭代的最短闭环

```bash
cd app/ios/mobile
./scripts/check.sh                       # 本地 4 门（token/build/test/xcodegen）
./scripts/mirror_to_neox.sh /tmp/ntui-stage
python3 /tmp/push_ntui2.py               # 推到 ntui-ios 分支
gh api -X POST repos/neo-trixs/neox/actions/workflows/ntui-ios.yml/dispatches -f ref=ntui-ios
# 绿了再合并主树；未绿不合并（这是纪律，不是建议）
```
