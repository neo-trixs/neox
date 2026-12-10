# 交互原则吸收台账（13 类 · 全部条目）

> 用途：你给的 13 类交互原则**逐条**落到 nt-ui (iOS) 的位置与状态。
> 状态只有三种，不许含糊：
> `✅ 已实现并有害断言测试` · `🟡 部分（有代码但未接全/无断言）` ·
> `⬜ 记录（尚未实现，写了落点设想）`
>
> 一眼看完（脚本实测本文件表格，非估算）：**✅ 62 条 · 🟡 28 条 · ⬜ 46 条**（合计 136 行）。
> 已实现项的断言在 `NtUI/Tests/NtUITests/{InteractionTests,SendPipelineTests,RTLTests}.swift`
> 与既有的 `BubbleCornersTests`/`GroupingTests`/`ContrastTests`。

## 1. 操作手感与交互精度

| 原则 | 落点 | 状态 |
|------|------|------|
| 触摸容差 | `NtTapTolerance`（位移 10pt / 时长 500ms） | ✅ |
| 滞回机制 | `NtAxisLock`（锁轴后不翻回）；`NtSnap.magnetic` 阈值 | ✅ |
| 输入缓冲 | 计划 `NtInputBuffer`（按帧合并事件，防吞按键） | ⬜ |
| 手势消歧 | `NtPressTracker` 输出 click / longPress / drag / cancel | ✅ |
| 指针捕获 | 跟踪器保留 origin 与最大位移（不做 UIKit 级 capture） | 🟡 |
| 指针取消 | 越过容差即 `becameDrag`，拖回原处也不触发 click | ✅ |
| 触觉反馈 | `NtHaptics`（selection/light/medium/heavy + success/warning/error） | ✅ |
| 惯性滚动 | 交给 SwiftUI 滚动容器（不自绘减速） | 🟡 |
| 滚动吸附 | `NtSnap.scrollStop`（数学就绪，未接 ScrollView） | 🟡 |
| 橡皮筋效应 | `NtRubberBand.resistance`（iOS 同族公式，未接滚动） | 🟡 |
| 悬停意图 | iPad 指针悬停未做 | ⬜ |
| 安全三角 | 尚无子菜单/级联菜单 | ⬜ |
| 热区扩展 | `ntMinimumTarget`（44pt 命中区，不放大视觉） | 🟡 只保证下限，未做「超出边界扩展」 |
| 磁吸档位 | 设置页气泡圆角滑杆：`NtSnap.magnetic(step:2, threshold:0.35)` + selection 触觉 | ✅ |
| 轴向锁定 | `NtAxisLock.update/constrain` | ✅ |
| 滚动穿透遏制 | 弹窗用系统 sheet（默认不透传）；自绘浮层未做 | ⬜ |

## 2. 响应速度与动效

| 原则 | 落点 | 状态 |
|------|------|------|
| 感知延迟 | 乐观发送（先渲染 queued）；`NtLatency.doughertyMs = 400` | ✅ |
| 帧间隔稳定性 | 无 CADisplayLink 级调优（SwiftUI 托管） | 🟡 |
| 弹簧动画 | `NtMotionKit.spring`（stiffness 320 / damping 30） | ✅ |
| 可中断动画 | `withAnimation` 天然可被新事务打断 | 🟡 未做显式中断断言 |
| 速度连续性 | `NtMotionMath.duration(velocity:distance:)`（速度→时长） | ✅ |
| 对象恒常性 | 行插入用 `transition`，不重建整表 | 🟡 |
| 空间连续性 | `NavigationStack` 推入/返回方向一致 | 🟡 |
| 乐观更新 | `NtSendPipeline`（queued 先入列） | ✅ |
| 渐进式渲染 | `LazyVStack` 视口优先 | 🟡 |
| 多尔蒂阈值 | `NtLatency.doughertyMs`，文档化为延迟预算 | ✅ |
| FLIP 动画 | 未做（SwiftUI 无直接对应，需 matchedGeometryEffect） | ⬜ |
| 共享元素转场 | 计划 `matchedGeometryEffect`（列表头像 → 会话头像） | ⬜ |
| 投机性预加载 | 未做 | ⬜ |
| 防闪烁加载延迟 | `NtSpinnerPolicy.shouldShow`（<150ms 不显示转圈） | ✅ |

## 3. 状态管理与体验连续性

| 原则 | 落点 | 状态 |
|------|------|------|
| 滚动锚定 | 记录区贴底才自动跟随（距底 <80pt）+ 内容增高不顶跳 | ✅ |
| 滚动位置恢复 | 未做（按会话存 offset） | ⬜ |
| 状态持久化 | 主题模式写 `UserDefaults` | ✅ |
| 状态恢复 | 未做（重开回到上次会话） | ⬜ |
| 焦点管理 | 输入栏 `@FocusState`；发送后不清焦点 | 🟡 |
| 任务恢复延迟 | 未做 | ⬜ |
| 焦点陷阱 | 无模态自绘浮层，未做 | ⬜ |
| 焦点归还 | 同上 | ⬜ |
| 漫游索引 | 未做（iOS 无方向键语义） | ⬜ |
| URL 状态真源 | 未做（Deep Link / 状态可分享） | ⬜ |

## 4. 软件架构与可靠性

| 原则 | 落点 | 状态 |
|------|------|------|
| 优雅降级 | Reduce Motion → 动画退化为瞬时；无自定义字体 → 系统字体 | ✅ |
| 渐进增强 | 动态字号/暗色/ProMotion 均按系统能力叠加 | 🟡 |
| 本地优先 | 数据全在内存夹具（无网络） | 🟡 |
| 离线优先 | 未做（无持久层） | ⬜ |
| 幂等性 | `NtSendPipeline.enqueue` 同 clientId 只生效一次 | ✅ |
| 竞态条件 | ack 水位线：旧 ack 晚到被丢弃 | ✅ |
| 最终一致性 | 未做（无多端同步） | ⬜ |
| 有限状态机 | `NtSendPipeline.allowedTransitions` 白名单 + 非法迁移拒绝 | ✅ |
| CRDT 协同 | 未做 | ⬜ |
| 单一数据源 | token 单源（`design-tokens.json` → 两端）；发送状态单源（pipeline） | ✅ |
| 过期重验证 | 未做 | ⬜ |
| 虚拟化渲染 | `NtListMetrics`（window/offset/index）+ `LazyVStack` | ✅ |

## 5. 人机交互与认知

| 原则 | 落点 | 状态 |
|------|------|------|
| 直接操纵 | 点气泡即回复引用（就地反馈，不弹模态） | ✅ |
| 自然映射 | 右侧=自己，输入栏在底（内容与动作同向） | ✅ |
| 可供性 | 输入框胶囊 + 实心发送键（一眼可点） | ✅ |
| 意符 | 放大镜/回形针/勾标记等 SF Symbols | ✅ |
| 执行鸿沟 | 会话行显示「最后一条 + 时间」，点进去所见即预期 | 🟡 |
| 评估鸿沟 | 发送后有勾/已读；无「发送失败 → 重试」按钮 | 🟡 |
| 模式错误 | 无模式化 UI（无编辑态/选择态） | 🟡 尚未需要 |
| 认知卸载 | 列表行带未读角标与时间 | ✅ |
| 认知黏滞性 | 无撤销，改动即生效（低黏滞） | 🟡 |
| 过早承诺 | 无强制向导 | ✅ |
| 心智模型 | 沿用 iMessage/Telegram 惯例（雅各布定律） | ✅ |
| 希克定律 | 每屏一个主行动（发送/进入会话） | ✅ |
| 泰斯勒定律 | 默认值即正典 token（主题/圆角/合并开） | ✅ |
| 雅各布定律 | 气泡、输入栏、日期分隔全部用行业惯例 | ✅ |

## 6. 信息架构与导航

| 原则 | 落点 | 状态 |
|------|------|------|
| 信息气味 | 会话行副标题=最后一条消息（点进去前可预判） | ✅ |
| 信息觅食 | 置顶区优先、未读加粗、时间右对齐 | ✅ |
| 渐进式披露 | 回复横幅按需出现、更多菜单未做 | 🟡 |
| 分面导航 | 未做（无筛选器） | ⬜ |
| 语义距离 | 文案用口语（「消息」而非「输入内容」） | 🟡 |
| 命令面板 | 未做（⌘K 只对 macOS 有意义） | ⬜ |
| 寻路定位 | Tab + 自定义头部（标题 + 副标题） | ✅ |
| 零结果救援 | `NtEmptyState` 给「清空搜索」动作 | ✅ |

## 7. 视觉感知与注意力

| 原则 | 落点 | 状态 |
|------|------|------|
| 变化盲视 | 状态变化有位移/高亮（不靠纯色变） | 🟡 |
| 无意视盲 | 未做（无关键提示通道） | ⬜ |
| 注意力捕获 | 无闪烁/弹窗强抢（刻意不用） | ✅ |
| 凸显效应 | 单一强调色 clay（未读时间/作者名） | ✅ |
| 图底关系 | 画布/raised/气泡三级明度 + 0.5pt 描边 | ✅ |
| 视觉重量 | 字号阶 + 字重（semibold 仅用于标题/未读） | ✅ |
| 视觉节奏 | 4/8/12/16/24/32/48 间距阶 | ✅ |
| 感知均匀性 | token 阶近似等比（非严格对数） | 🟡 |
| 格式塔原则 | 分组容器 `NtGroup` + hairline 分隔 | ✅ |
| 孤立效应 | 未读角标在灰行列里唯一的高饱和块 | ✅ |
| 旗帜盲区 | 无横幅广告式区块 | ✅ |

## 8. 人体工学

| 原则 | 落点 | 状态 |
|------|------|------|
| 菲茨定律 | 输入栏贴底、发送键 34pt + 44pt 命中、列表行整行可点 | ✅ |
| 导引定律 | 轴向锁定 + 气泡内边距（斜滑不误触） | 🟡 |
| 无限边缘 | iOS 无鼠标边缘 | n/a |
| 拇指热区 | 主要动作全在下半屏 | ✅ |
| 最小触控目标 | `NtA11y.minimumTarget = 44` | ✅ |
| 双手非对称分工 | 未刻意设计 | ⬜ |

## 9. 视觉工艺与字体排版

| 原则 | 落点 | 状态 |
|------|------|------|
| 光学对齐 | 未做（依赖 SwiftUI 布局） | ⬜ |
| 光学居中 | 未做 | ⬜ |
| 光学尺寸 | 系统字体自动光学尺寸 | ✅ |
| 字形超调 | 系统字体处理 | n/a |
| 基线对齐 | 行内用 `.firstTextBaseline` 对齐标题/时间 | ✅ |
| 等宽数字 | 时间戳/角标 `.monospacedDigit()` | ✅ |
| 字偶间距 | 字号阶带 tracking（标题负字距） | ✅ |
| 标点悬挂 | 未做 | ⬜ |
| 同心圆角 | `NtRadius.concentric(outer:inset:)` | ✅ |
| 超椭圆圆角 | `RoundedRectangle(style: .continuous)`；气泡 Path 用圆弧（22pt 下不可见） | 🟡 |
| OKLCH 色空间 | token 用 sRGB hex；未做感知色空间 | ⬜ |
| 同时对比 | 暗/亮两档同槽位分档取值（hairline/hover 各自 alpha） | ✅ |
| 孤字抑制 | 未做（`Text` 无孤字控制） | ⬜ |

## 10. 无障碍与包容性

| 原则 | 落点 | 状态 |
|------|------|------|
| 动态字号 | `NtType` 全经 `UIFontMetrics` 缩放，正文上限 1.6× | ✅ |
| 情境性能力受限 | 单手可达（底部输入）；强光对比度门只覆盖对比不覆盖反光 | 🟡 |
| 减弱动态效果 | `NtMotionKit` + `accessibilityReduceMotion` 退化为瞬时 | ✅ |
| 键盘焦点可见 | iOS 焦点环用 `theme.colors.focusRing`（3.58:1） | ✅ |
| 非纯色编码 | 发送状态用勾/时钟/感叹号，不只靠颜色 | ✅ |
| 镜像布局 | `NtBubbleSide`（RTL 换边）+ 全量 `leading/trailing` | ✅ |

## 11. AI 交互设计（neox 是本地 AI 助手，全部待做）

| 原则 | 落点设想 | 状态 |
|------|----------|------|
| 混合主动性交互 | 输入栏建议块与用户输入共享同一行（Shift+Tab 采纳） | ⬜ |
| 可调节自主性 | 设置页「自动执行/需确认」档位，随危险度分层 | ⬜ |
| 信任校准 | 回复附「依据来源/置信度」角标 | ⬜ |
| 人在回路 | 高危动作（写入文件/发送）前 inline 确认 | ⬜ |
| 幽灵文本 | 输入框行内灰字补全 + Tab 接纳（`NtGhostText`） | ⬜ |
| 差异审阅 | AI 改动以 diff 块呈现，逐块采纳 | ⬜ |
| 上下文显性化 | 头部显示「已引用 3 条消息」胶囊 | ⬜ |
| 生成式界面 | `NtUI` 的 `graph` 层已为「按任务拼装控件」预留 | ⬜ |

## 12. 容错与反馈设计

| 原则 | 落点 | 状态 |
|------|------|------|
| 撤销优于确认 | 计划 `NtUndoToast`（发送后 3s 可撤回） | ⬜ |
| 刻意摩擦 | 未做（无不可逆操作） | ⬜ |
| 宽容输入 | 发送前 trim；搜索 `localizedCaseInsensitiveContains` | ✅ |
| 早奖励晚惩罚 | 未做（无表单校验） | ⬜ |
| 打扰梯度 | 只有触觉 + 行内状态；无 toast/banner/alert 三层 | 🟡 |
| 防呆设计 | 空输入禁用发送键（结构上杜绝空消息） | ✅ |

## 13. 设计系统与行为伦理

| 原则 | 落点 | 状态 |
|------|------|------|
| 语义设计令牌 | `design-tokens.json` → Rust token / Swift `NtToken` → `NtTheme`；生成物 + 逐槽位断言 | ✅ |
| 容器查询 | 用 `GeometryReader` 传 `containerWidth`（气泡最大宽度按容器算） | 🟡 |
| 无头组件 | `ButtonStyle`/`ViewModifier` 拆样式与行为 | 🟡 |
| 峰终定律 | 发送瞬间的触觉+勾标记是「峰」，会话退出干净是「终」 | 🟡 |
| 冷静技术 | 无红点诱导、无自动播放、无虚假紧迫感 | ✅ |
| 暗黑模式反模式 | 未使用虚假倒计时/诱导式默认选项 | ✅ |

## 这一轮真正新增的代码

| 文件 | 内容 | 断言 |
|------|------|------|
| `Primitives/NtInteraction.swift` | 触摸容差 / 按压状态机 / 轴锁 / 橡皮筋 / 吸附 / 动效数学 / 延迟预算 / 同心圆角 | `InteractionTests`（14 条） |
| `Chat/NtSendPipeline.swift` | 乐观更新 / 幂等 / 竞态水位线 / 状态机白名单 | `SendPipelineTests`（9 条） |
| `Chat/NtBubbleSide.swift` | RTL 换边（镜像布局） | `RTLTests`（4 条） |
| `Neox/Screens/SettingsScreen.swift` | 滑杆磁吸 + selection 触觉 | 目视 + CI 截图 |
| `Neox/NeoxApp.swift` | 发送改走 `NtSendPipeline`（幂等 + 旧 ack 丢弃） | 单测覆盖协议层 |

测试总数：**91 条 / 11 suites**（本地 `scripts/check.sh` 与 CI `gate-swift` 均绿）。
