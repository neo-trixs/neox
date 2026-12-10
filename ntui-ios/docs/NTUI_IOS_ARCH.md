# nt-ui (iOS) 架构与吸收记录

> 本文是 `app/ios/mobile/` 的**设计真源**：nt-ui 在 iOS 上的骨架、从
> Telegram-iOS 抄了什么、为什么这样抄、以及哪部分是自己的判断。
>
> 与桌面 Rust `crates/nt-ui` 的关系：**同构不同语言**。token 层来自同一份
> `design-tokens.json`（生成物），形状/分组/列表数学一一对应；不存在「两端各写
> 一套设计」。

## 1. 定位与目录

```
app/ios/mobile/
├── Package.swift              # 本地验证包：NtUI 库 + Neox 可执行 + NtUITests
├── project.yml                # XcodeGen 工程描述（真机/CI 构建）
├── NtUI/
│   ├── Sources/NtUI/
│   │   ├── Tokens/            # NtGeneratedTokens（生成物）· NtColor · NtTheme · NtType
│   │   ├── Primitives/        # NtShape（气泡形状）· NtSurface（材质/按压/触觉）
│   │   │                      # NtState（跨工具链的状态包装）· NtPlatform（平台差异）
│   │   ├── Components/        # NtButton · NtAvatar · NtCell/Group/SectionHeader
│   │   │                      # NtIndicators（角标/输入中）· NtInputBar
│   │   ├── Chat/              # NtChatModel（分组算法）· NtBubble · NtChatView
│   │   ├── Lists/             # NtListMetrics（窗口化数学）
│   │   └── A11y/              # NtA11y（对比度门）· NtEmptyState
│   └── Tests/NtUITests/       # 7 个 suite，57 条断言
├── Neox/                      # 应用层：NeoxApp · RootView · ChatList · Chat · Settings
└── scripts/
    ├── gen_tokens.py          # design-tokens.json → Swift（+ 测试夹具）
    └── check.sh               # 4 道本地门
```

依赖方向单向：`Tokens → Primitives → Components → Chat → App`。
反向依赖一律禁止（组件不许反向引 App，Primitives 不许引 Components）。

## 2. 从 Telegram-iOS 吸收的 10 项

每条都注明：**上游源文件 → 我们的落点 → 我们的判断（照抄 / 改造 / 不抄）**。

| # | 吸收项 | 上游位置 | 落点 | 判断 |
|---|--------|----------|------|------|
| 1 | 气泡四角合并规则 | `submodules/TelegramPresentationData/Sources/ChatMessageBubbleImages.swift` → `messageBubbleArguments` | `Primitives/NtShape.swift` | **照抄数值**，仅把命名从「按边」改成「按位置」（见下 §2.1） |
| 2 | 合并类型是数据的推导 | `submodules/ChatMessageBackground/Sources/ChatMessageBackground.swift` → `ChatMessageBackgroundMergeType.init(top:bottom:side:)` | `NtShape.swift` → `NtBubbleNeighbors.init(hasAbove:hasBelow:)` | 照抄分支结构 |
| 3 | 主题是数据（Codable 主题 + 分区槽位） | `PresentationTheme.swift`（1677 行，几百个槽位） | `Tokens/NtTheme.swift` → `NtTheme.Chat` 分区 | **改造**：我们只收正典有数的槽位 + 聊天分区，不做 1000 槽位主题 |
| 4 | 列表窗口化（只渲染可见区 + 预载） | `submodules/Display/Source/ListView.swift` | `Lists/NtListMetrics.swift` | **部分照抄**：数学抄，渲染交给 `LazyVStack`（见 §2.2） |
| 5 | 大标题 + 交互式返回 | `Display/Source/NavigationBarTitleNode.swift`、`NavigationInteractivePopTracker.swift` | `Chat/NtChatView.swift` → `NtChatHeader`（自绘） | 不抄系统条，抄「两行标题 + 动态副标题」的信息结构 |
| 6 | 输入栏状态机（空/有文字、附件、回复横幅） | `submodules/AttachmentTextInputPanelNode` | `Components/NtInputBar.swift` | 照抄状态机与「单行胶囊 → 多行圆角」过渡 |
| 7 | 触觉分级 | `Display/Source/HapticFeedback.swift` | `Primitives/NtSurface.swift` → `NtHaptics` | 照抄分级（selection/light/medium/heavy/result） |
| 8 | 头像占位色确定化 | `submodules/AvatarPlaceholderColors` | `Components/NtAvatar.swift` | 照抄思路，哈希算法换成 FNV-1a（跨进程稳定） |
| 9 | 未读角标 1–99 / 99+ | `ChatListUI` 的 badge 逻辑 | `Components/NtIndicators.swift` → `NtBadge` | 照抄规则 |
| 10 | 遮罩/位图拼角管线 | `ChatMessageBackground` 的 16 张 PNG mask | — | **不抄**：改成矢量 `Path`（分辨率无关、可动态换色，见 §2.3） |
| 11 | 图片消息「先占位再加载」+ 图上时间戳渐层 | `ChatMessageInteractiveMediaBadge`、`AsyncDisplayKit` 图片节点 | `Chat/NtMediaBubble.swift` | 照抄纪律：比例决定占位尺寸、高度上限、时间戳压深色胶囊（不直接压图） |
| 12 | 列表插入/删除过渡 | `ListView.swift` 的 `insertionAnimationDuration` + 事务队列 | `Chat/NtChatView.swift` 行 `.transition` | **降级实现**：SwiftUI 只能给透明度/位移过渡，拿不到尺寸插值（差距已在 §5 记录） |

### 2.1 为什么把 `.Top/.Bottom` 改成 `first/last/middle`

Telegram 的 `ChatMessageBackgroundMergeType` 名字指向「边」，几何却指向
「位置」：

- `.Top` 的数值是 `TR=max, BR=min, 无尾巴` —— 这是**组首**的几何；
- `.Bottom` 的数值是 `TR=min, BR=max, 有尾巴` —— 这是**组末**的几何。

按名字读必然反向。我们改成 `.first/.middle/.last/.single/.side/.extracted`，
并在 `BubbleCornersTests` 里留了一张对账表（每个 case 断言与 Telegram 数值
逐项相等）。这样「命名差异」不会掩盖「几何差异」。

### 2.2 为什么 ListView 只抄数学不抄实现

Telegram 的 ListView 是自己管的 `UIScrollView` + item node 池 + 事务队列，
因为在 UIKit 上要在 60/120fps 下做**尺寸变化插值动画**（`insertionAnimationDuration`）。
SwiftUI 的 `LazyVStack` 已经做了「只布局可见 + 预载」，再叠一层自管池会变成
第二套渲染路径（R-P42）。我们只保留两件 `LazyVStack` 给不了的能力：

1. **index → offset**（跳到被回复的消息、未读分界）；
2. **offset → index + 是否贴底**（自动跟随的判定）。

### 2.3 为什么尾巴改成矢量

Telegram 用 16 张 PNG 拼四角（`bubbleMaskForType` 里逐类型挑图），好处是
像素级打磨，代价是：换主题色要重生成、暗色/亮色各一套、缩放会糊。
我们用一条 `Path` 画四角不同半径 + 尾巴，一次成型：

- 分辨率无关（@1x/@2x/@3x 同一份）；
- 颜色由 `NtTheme.chat` 驱动，换肤零成本；
- 可单测（`path(in:)` 的包围盒断言）。

代价：极端圆角/极小尺寸下曲线细节不如位图精细。我们接受了这个代价
（`path(in:)` 里有 `cap`/`drawTail` 的尺寸下限保护）。

## 3. 与 Rust `nt-ui` 的模块映射

| Rust（桌面） | Swift（iOS） | 对应关系 |
|--------------|--------------|----------|
| `crates/neo-design-tokens/*` | `Tokens/NtGeneratedTokens.swift` | 同一份 `design-tokens.json` 生成 |
| `nt-ui/src/theme.rs`（Theme） | `Tokens/NtTheme.swift` | 纯投射语义槽位；追加 `Chat` 分区 |
| `nt-ui/src/surface.rs` | `Primitives/NtSurface.swift` | 材质/描边/投影/按压 |
| `nt-ui/src/controls.rs::ButtonVariant` | `Components/NtButton.swift` | 五级按钮语义 |
| `nt-ui/src/layout.rs` | （SwiftUI 布局天然承担） | 只保留可测的窗口化数学（`Lists/NtListMetrics`） |
| `nt-ui/src/router.rs` | `NavigationStack` + `RootView` | 声明式路由交给系统 |
| `nt-ui/src/animation.rs` | `Tokens/NtType.swift::NtMotionKit` | 时长/缓动从 token 取 + Reduce Motion |
| （Rust 无对应） | `Chat/NtChatModel.swift` | 消息分组语义（iOS 侧先实现） |
| （Rust 无对应） | `Primitives/NtShape.swift` | 气泡形状（两端应共用数值） |
| （Rust 无对应） | `Chat/NtMediaBubble.swift` | 图片消息几何（比例夹紧 + 高度上限） |

> 缺口：Rust 侧目前没有 `bubble` 形状与 `chat` 分组模块。若桌面端要画同款
> 气泡，应把 §2.1 的数值表搬进 `crates/nt-ui`，而不是各写一套。

## 4. 验证链（当前实测）

> CI 实跑记录：`neo-trixs/neox` run `48428452313` → **5 个 job 全绿**
> （token / swift **91 断言** / IPA **576 KB** / 像素 **0.000%** / XCUITest **9 条**）
> （token 对账 / swift build+test 65 条 / 未签名 IPA / 模拟器 4 张截图）。
> IPA：`neox-ntui-unsigned-ipa`（542 KB，`CFBundleShortVersionString 0.1.0`）。


| 门 | 手段 | 现状 |
|----|------|------|
| L1 token 对账 | `scripts/gen_tokens.py --check`（真源 sha256）+ `TokenParityTests`（逐槽位） | ✅ 绿 |
| L2 对比度 | `ContrastTests`：正文 AA 4.5 / 图形 3.0，亮暗双档 12 组配对 | ✅ 绿 |
| L3 逻辑 | `BubbleCornersTests` / `GroupingTests` / `ListMetricsTests` / `SmokeTests` | ✅ 绿（57 条） |
| L4 像素（离屏） | `SnapshotDumpTests` 用 `ImageRenderer` 离屏渲染亮/暗画廊 PNG | ✅ 产出 PNG |
| L5 工程 | `xcodegen generate`（project.yml 合法） | ✅ 绿 |
| L6 真机架构构建 | CI `ntui-ios.yml` → `xcodebuild -sdk iphoneos` → 未签名 IPA | ✅ **绿**（run `48264672632`，IPA 542 KB） |
| L7 模拟器真实渲染 | CI `gate-shots`：装到模拟器 → 启动 → 截 4 张（亮/暗 × 列表/会话/设置） | ✅ **绿**，截图见 artifacts |
| L7b 像素回归 | `scripts/shots_compare.py`（截图 ↔ 基线）+ 冻结模拟器状态栏 | ✅ CI 实跑 **0.000%**（run `48283727447`，阈值 0.05%） |
| L8 交互验证 | CI `gate-ui`：XCUITest **9 条**（进入会话 / 回复横幅 / 输入发送 / 切设置 / 换主题 / 搜索零结果救援 / 未读清零 / 辅助 XL 字号可用） | ✅ **绿**（run `48419606597`，9 tests / 201s / 0 failures） |
| — | 虚拟 iPhone（vphone）方案 | ❌ 评估后放弃并卸载（常驻 root helper + 数十 GB IPSW + 改宿主机安全姿态），记录见 `docs/VPHONE_UI_TEST.md` |

本地一条命令：`scripts/check.sh`（4 道门，全绿）。

## 5. 已知缺口（诚实清单）

1. **没有 iOS 模拟器/真机验证**：本机只有 CommandLineTools（macOS SDK）。
   像素门靠 `ImageRenderer` 在 macOS 上渲染同一份源码，**不等于** iOS 渲染
   （字体度量、RTL、ProMotion 都不覆盖）。
2. **CI 腿在 neox 仓，不在本仓**：`app/ios/mobile` 通过
   `scripts/mirror_to_neox.sh` 单向镜像到 `neo-trixs/neox` 的 `ntui-ios/`，
   由那边的 `ntui-ios.yml` 构建。本仓的 `.github/workflows/ios.yml` 是同一套
   步骤的备份（未启用）。**镜像不是第二真源**：改代码永远改本仓，再跑镜像脚本。
3. **本机仍是「只能类型检查」**：`swift build/test` 用 macOS SDK；
   iOS SDK 只在 CI 上。本地改了 iOS 专属代码，仍需推镜像让 CI 验一遍。
4. **`@State`/`@Preview`/`@Observable` 宏不可用**：CLT 工具链不带
   SwiftUIMacros / PreviewsMacros / TestingMacros（后者已在 check.sh 里显式
   加载插件）。因此框架内统一用 `@NtState` / `NtStateObject`，并把所有
   `#Preview` 移除。**代价**：Xcode 里没有实时预览。**修法**：接上 CI 后，
   把 `@NtState` 一次性换回 `@State` 并恢复 previews。
5. **媒体只做了图片**：语音/贴纸/文件/视频气泡未实现
   （Telegram 的 `AudioWaveform`、`AnimatedStickerNode` 都还没抄）；
   图片也只支持「调用方给 Image」，没有内置异步加载与缓存。
6. **列表过渡是降级的**：行插入用「底部淡入 + 轻推」，没有 Telegram 那样
   的尺寸插值（它自己管 `UIScrollView` 才能做，我们不做第二渲染路径）。
7. **UI 测试覆盖 9 条主干路径**（含搜索救援、未读清零、辅助 XL 字号）。
   未覆盖：长按/滑动删除、深链接、超长消息换行、RTL 真实排版、iPad 分栏。
8. **触觉有、声音无**：没有 `SoundEffect`（Telegram 的发送/接收音）。

## 6. 下一步（按依赖顺序，可执行）

1. 扩 UI 测试覆盖：搜索零结果救援、未读角标清零、气泡长按/滑动、
   动态字号 XL 下排版不破（`-UIPreferredContentSizeCategory` 启动参数）。
2. 用 CI 的模拟器截图替换 `SnapshotDump` 的 macOS 渲染，补 RTL / 大字号两档。
3. 把 `@NtState` 换回 `@State`，恢复 `#Preview`（工具链问题消失后）。
4. 补剩余媒体：语音（波形 + 拖拽进度）、文件、贴纸；图片补异步加载与磁盘缓存。
5. 把 `NtBubbleNeighbors` 的数值表反向搬进 `crates/nt-ui`，让两端共用一组断言。
