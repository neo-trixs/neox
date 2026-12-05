# 巨文件拆分（P1）：纯搬运，不改行为

> 目的：Swift 按文件并行编译。`DouyinFeedView.swift` 单文件 6,743 行时，编译器只能整体串行处理，
> 拆到 300–1,300 行粒度是唯一能让编译时间显著下降、且**零功能风险**的手段。

## 1. 规则（本批落地的判据）

1. **纯搬运**：一个字节都不改内容。校验方式是「逐行多重集相等」——
   原文件的非空非 `import` 行与拆分后所有文件合并后逐行一致（`6385 == 6385`，差异 0）。
2. **切点只在花括号深度 0 的声明边界**，且不切进 `#if ... #endif` 里
   （`#if NEOX_DUO_APIS` 包着的整块必须同属一个文件）。
3. **`private` / `fileprivate` 顶层符号不许跨文件**：拆分后自动扫描，
   被两个以上文件引用的私有类型**就地升为 internal**（只放宽可见性，零行为变化）。
4. 每个新文件带全量 `import`（Swift 不做 import 传递），所以 import 行是唯一允许重复的行。

## 2. 本批结果（DouyinFeedView.swift → 10 个文件）

| 新文件 | 行数 | 内容 |
|---|---:|---|
| `DouyinBridge.swift` | 1,175 | WKWebView 签名代理 + bridge DTO（`DYFeedPage`/`DYCommentPage`/`DYLiveResp`/`DYFollowLivePayload` 与唯一使用者同文件） |
| `DYCommentUI.swift` | 1,344 | 评论面板 / 表情 / 图片查看器 / 顶栏帧键 |
| `DYUpstreamFeedScreen.swift` | 1,079 | 上游推荐流平面 |
| `DYClassicFeedScreens.swift` | 993 | `#if NEOX_DUO_APIS` 经典流 + `DouyinFeedScreen` + `Double.clamped` |
| `DYVideoPages.swift` | 952 | 竖屏视频页 / 上游视频页 / 经典视频页 |
| `DYFeedModel.swift` | 484 | 推荐流模型 / 共享态 / 帧键 / `EnvironmentValues` 小扩展 |
| `DDChrome.swift` | 310 | 顶栏、tab、拖拽、环进度等纯 UI 小件 |
| `DYFeedModels.swift` | 234 | `DYComment`/`DYLiveRoom`/`DYDiggEvaluator`/`DYError` 等模型 |
| `DYPreloader.swift` | 205 | 预加载器 |
| `DYCommentMemory.swift` | 31 | 评论状态记忆 |

原 6,743 行 → 10 个文件，最大 1,344 行。

## 2b. 第二批（DouyinMessages.swift 4,996 行 → 10 个文件）

| 新文件 | 行数 | 内容 |
|---|---:|---|
| `DYMessagesScreen.swift` | 1,711 | 消息主屏（含底部/顶部栏尺寸修饰器、第一响应者排查扩展，都与唯一使用者同文件） |
| `DYForwardWebModel.swift` | 812 | 转发网页桥模型 |
| `DYNoticeListScreen.swift` | 638 | 通知列表 |
| `DYForwardScreens.swift` | 535 | 转发选人/系统分享/官方转发/网页容器/搜索框 |
| `DYChatOpener.swift` | 506 | 会话打开器 |
| `DYMessageCache.swift` | 343 | 消息缓存 |
| `DYMessageModels.swift` | 212 | 通知页/通知分组/路由/转发表现等模型 |
| `DYConversationRow.swift` | 100 | 会话行 |
| `DYStrangerListScreen.swift` | 94 | 陌生人列表 |
| `DYChatWorkPlayer.swift` | 78 | 聊天内作品播放 |

只放宽、不改行为的 2 处：`DYMessagePlay`、`DYChatWorkPlayer`（都被两个以上文件引用）。
判据同上：逐行多重集相等（4,802 == 4,802，唯一差异就是那两处可见性）、10/10 `swiftc -parse` OK。

## 3. 只放宽、不改行为的第一批 5 处可见性

| 符号 | 原因 |
|---|---|
| `DouyinBridgeHost` | 上游流与经典流两个文件都要用 |
| `DYTopChromeFrameKey` | 评论 UI 与上游流共用同一个 PreferenceKey |
| `DDRailProgressRing` | 上游流与视频页共用 |
| `DYFeedHostFrameKey` | 上游流与模型文件共用 |
| `Double.clamped(_:_:)` | 全文件通用的小工具 |

## 4. 判据（怎么算过）

| 判据 | 本批实测 |
|---|---|
| 内容零改动 | 逐行多重集相等，差异 0 |
| 语法可解析 | `swiftc -parse` 10/10 OK（本机只有 CLT，类型检查只能交给 CI） |
| 私有符号不跨文件 | 扫描 0 处（唯一命中是注释里提到的 `DYLiveRoomPage`） |
| 无重复实体声明 | 0 处新增（其余同名命中都是多个 `extension` 分片，Swift 合法） |
| 编译时间下降 | **待 CI 结论**（下一批：`DouyinMessages` 4,996 / `DouyinExtras` 3,630 / `DouyinLiveRoom` 3,618） |

## 5. 复现方式

拆分脚本不留在仓库里（一次性工具），方法固定为：按花括号深度 0 切声明边界 →
按语义分组 → 逐行多重集校验 → `swiftc -parse` → 私有符号跨文件扫描 → CI。
