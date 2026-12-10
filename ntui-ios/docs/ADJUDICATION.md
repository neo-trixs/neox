# 技术裁决：这套 iOS 骨架，哪些是真、哪些只是"写了"

> 判据只有一条：**能不能拿出可复现的证据**。
> 证据分三级：`E1` = CI 上真跑过的产物（run 号可查）；`E2` = 本地可重复的命令输出；
> `E3` = 只有代码注释和自我陈述。凡 E3 一律不算"已实现"。

裁决日期：2026-12-10 ｜ 对应代码：`app/ios/mobile/`

---

## 一、判决摘要（先给结论）

| 维度 | 判决 | 依据 |
|---|---|---|
| token 单一真源 | **成立** | E1：`gate-tokens` 每次 CI 都过，生成物逐字节等于 `design-tokens.json` |
| 纯逻辑内核（分组/圆角/对比度/发送/方向） | **成立** | E1：`swift test` 91 断言 11 suites 全过 |
| 构建产物（iPhone 真机架构） | **成立** | E1：`gate-package` 出未签名 IPA，576 KB |
| 像素回归（4 个关键屏） | **成立，但样本窄** | E1：0.000% 差异；但只有 4 张图、只有 iPhone 16 Pro 一种尺寸 |
| 交互路径 | **部分成立** | E1：9 条 XCUITest 真点真输入；但只覆盖主干，长按/滑动/深链接没测 |
| iPad 分栏 | **成立（新）** | E1：`test10` 在 iPad 模拟器上过（列表常显 + 详情无返回键 + 能发消息） |
| RTL 镜像 | **成立（新，且含一次自我否证）** | E1：`test11` 在 `NEOX_LAYOUT=rtl` 下过；见下节"一次被判错的断言" |
| Dynamic Type | **仅一档** | E1：`test09` 在 AccessibilityXL 下能发消息；正文没测 XXL 以上与粗体 |
| 真机 / 真网络 / 真后端 | **不成立** | 无证据。所有数据是内存种子，OpenIM 未接 |

一句话：**"能在 CI 上被证明的部分"是实的；"产品可用"是未证的。**
两者之间的落差就是下面的清单。

---

## 二、我自己判错过的三次（写下来防止再犯）

### 1. "无障碍标识挂在气泡上"——其实挂在整行

`NtBubble` 最初把 `.accessibilityElement(children: .combine)` + `identifier` 挂在外层
`HStack`（含 `Spacer`）上。后果有两层：

- 测试层：`bubble-a1` 的 `frame.midX` 等于屏宽中点（201.0 = 402/2），RTL 断言直接假死。
- 产品层：**VoiceOver 的焦点矩形横跨整屏**，旁白会念一整行而不是一条消息。

裁决：元素的边界必须等于**语义边界**。标识与手势都下移到气泡本体。
证据：`test11` 从 "201.0 is not less than 201.0" 变为通过。

### 2. "`-AppleLanguages (ar)` 就能测 RTL"——不能

app 没声明阿拉伯语本地化，系统不会把 `layoutDirection` 切成 RTL。
所以那版断言在两个方向下量到的数完全一样，是**永远会红的假测试**（它测的不是镜像，是 bug）。

裁决：可测性要自己给。新增 `NEOX_LAYOUT=rtl|ltr`（仅 Debug），把"方向"从
"系统语言的副作用"变成"可注入的输入"。这不是产品开关，是**测试钩子**——
真机方向仍由系统语言决定。

### 3. "`showsBack` 参数加上了就等于生效"

上一轮我给 `ChatScreen` 加了 `showsBack: Bool = true`，但调用点那次 `replace`
没匹配上（`onBack: { dismiss() }` 后面还有逗号差异），**参数加了却没人用**。
CI 立刻抓到：`test10` 报 "分栏详情不应有返回键"。

裁决：加参数 ≠ 接通。凡是"加了开关"的改动，必须有一条断言证明开关真的改变行为，
否则它就是死参数。

---

## 三、逐项证据台账

### E1（CI 实跑，run 可查）

| 项 | 证据 |
|---|---|
| token 对账 | `gate-tokens` 绿（`scripts/gen_tokens.py --check`） |
| 91 断言 / 11 suites | `gate-swift`：`Test run with 91 tests in 11 suites passed` |
| IPA 576 KB | `gate-package`：`zip -qry neox-ntui-unsigned.ipa Payload` |
| 4 屏像素 0.000% | `gate-shots`：`0/3162132 px = 0.000%`（阈值 0.05%） |
| 9 条 iPhone UI 测试 | `gate-ui (iPhone)`：`Executed 11 tests, 1 skipped` |
| iPad 分栏 | `gate-ui (iPad 分栏)`：`test10iPadSplitView` 单跑通过 |
| RTL 镜像 | 同上 iPhone 腿：`test11RTLMirrorsBubbles` 通过 |

### E2（本地可重复）

```bash
cd app/ios/mobile
./scripts/check.sh          # 4 道门，ALL GREEN
swift test                  # 91 断言
xcodegen generate           # project.yml 合法
```

### E3（只有代码和我说它行）——**不计入已实现**

- 语音气泡 / 文件气泡 / 贴纸（Telegram 有，我们没有）
- 列表尺寸插值动画（Telegram 的 3 档 item 尺寸过渡）
- 长按菜单、滑动操作、消息选择态
- 深链接、通知跳转、未读数同步到 Tab 角标
- 音效与触感反馈
- 断线重连、离线队列、消息重发

---

## 四、风险登记（按"会不会咬到我们"排序）

1. **样本偏差**：像素基线只有 iPhone 16 Pro 一种尺寸。换成 SE（375×667）或 iPad，
   布局很可能溢出而我们不知道——`gate-shots` 只钉了一个分辨率。
2. **UIKit 层缺席**：全 SwiftUI。Telegram 的性能来自 AsyncDisplayKit（UIKit 节点化）。
   消息量大（>2000 条）时我们的 `LazyVStack` 会不会掉帧，**没有任何测量**。
3. **状态管理单点**：`AppModel` 是单一 `ObservableObject`，列表与会话共用。
   等真接上 OpenIM 的增量推送，一次 `@Published` 全量刷新会变成全局重绘。
4. **CI 成本**：一轮全绿 ≈ 25–35 分钟（macOS runner 排队）。这限制了迭代速度，
   也解释了为什么这次要凑"一轮多改"而不是改一点跑一点。

---

## 五、下一次迭代的准入条件（自我约束）

任何新东西要写进"已实现"，必须先回答：

1. 它的**断言**是什么？（无断言 = 不算做完）
2. 断言在 CI 上跑在哪个 job、哪台设备？
3. 如果它对布局敏感，像素基线在**几种尺寸**上？
4. 如果它加了开关，哪条测试证明开关有效？
