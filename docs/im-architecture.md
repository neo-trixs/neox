# IM 架构：从 Telegram-iOS 吸收的四条骨架

来源：<https://github.com/TelegramMessenger/Telegram-iOS>（Swift，GPL-2.0）。
**本文件记判断，不含它的代码。** neox 的实现是自成一体的 SwiftUI 版本。

## 为什么看它

它有 100+ 万行 Swift，跑着三亿人的消息流。值得收的不是它的功能，而是它**怎么组织**：
什么地方持有状态、变更怎么传播、表现层数据怎么下发、媒体怎么和消息解耦。
这四件事恰好是我们现在最乱的地方（会话行各写各的字号、视频缓存与聊天两套）。

## 与已有 `neox/DYNativeIM.swift` 的关系（重要）

仓库里**本来就有**一层原生 IM：`DYNativeIM.swift` 里的 `DYIMConversation` / `DYIMMessage` 是
**抖音协议层**（从 pocket 数据里解出会话与消息），字段跟着协议走。

本文件说的是**界面层**：`DYIMChat` / `DYIMChatMessage` / `DYIMChatAttachment`。
一开始我把它们也叫 `DYIMConversation` / `DYIMMessage`，CI 立刻报
`'DYIMConversation' is ambiguous for type lookup` —— 同名两义，编译器先拦下来。

所以分工是：

| 层 | 类型 | 职责 |
| --- | --- | --- |
| 协议层（已有） | `DYIMConversation` / `DYIMMessage`（`neox/DYNativeIM.swift`） | 解包、字段映射、和抖音数据对齐 |
| 界面层（本轮新增） | `DYIMChat` / `DYIMChatMessage` / `DYIMChatAttachment` | 投递状态、事务、表现层数据、媒体路由 |

阶段二 T6 要把协议层的消息喂进界面层的事务里 —— 那才是「融合」真正落地的地方。

## 收的四条，以及我们的对应物

| Telegram 的骨架 | 它解决什么 | neox 对应物 |
| --- | --- | --- |
| **Engine / Postbox**（存储层只认事务） | 状态只有一个写者，界面订阅变更 | `neox/IM/DYIMStore.swift`：`conversations`/`messages` 都是 `private`，写入口只有 `perform(_:)`，产出 `DYIMTransaction` |
| **MessageHistoryTransaction**（增/改/删 + 顺序） | 增量刷新，不做整体 diff | `DYIMTransaction`（inserted/updated/deleted × 会话与消息 + `orderChanged`），`merged(with:)` 支持多笔合流 |
| **PresentationData**（主题 + 文案 + 度量一个包） | 换肤/换语言/换密度只改一个包 | `neox/IM/DYIMPresentation.swift`：`DYIMStrings` + `DYIMMetrics` + `color(_:)`，经 `EnvironmentValues.dyIMPresentation` 下发 |
| **MediaBox**（媒体与消息解耦，本地优先） | 聊天里的视频和播放器共用缓存，不重复下载 | `neox/IM/DYIMMediaPipeline.swift`：先查 `localPath`/`DYVideoCache.localURL`，再回远程；返回 `origin: local/remote/missing` |
| **投递状态在模型里**（draft→sending→sent→delivered→failed） | 切页回来状态不丢，失败可重发 | `DYIMChatMessageState` 是 `DYIMChatMessage` 的一部分 |

## 关键取舍（为什么不是照搬）

- **不抄 SSignalKit / AsyncDisplayKit**：它们的价值在于绕过 UIKit 的性能瓶颈。我们用 SwiftUI，
  对应问题是「别让一个 @Published 大数组把整棵树刷掉」——用事务 + 行级 id 解决同一问题。
- **不抄它的数据库**：Postbox 是自建 SQLite 封装。我们用 `DYStore`（已有）+ 内存态事务，
  持久化在阶段二 T6 再谈。
- **不自建媒体编解码**：它有自己的 MediaBox 管线；我们已经有 `DYVideoCache` + `ShortVideoPlayer`，
  媒体管线只做「路由」，不重复造播放器。

## 判据（`scripts/test_im_architecture.py`）

四条骨架各一条机器检查，防止架构退化成语速：

1. `var conversations` / `var messages` 只许出现在 `DYIMStore.swift`（单一写者）
2. `perform(` 是唯一写入口，事务类型必须带增/改/删三类字段与合并能力
3. 表现层数据包必须同时含 strings / metrics / color，且度量从 `DYTelegram` 令牌推导
4. 媒体管线必须本地优先（`origin: .local` 分支在 `.remote` 之前），且用 `fileExists` 验真

当前读数：`IM 架构判据：4 个文件，0 个问题`。

## T6 已落地的部分：协议层 → 界面层（`neox/IM/DYIMBridge.swift`）

```
DYIMConversation ──extension──▶ DYIMWireConversation ──┐
DYIMMessage     ──extension──▶ DYIMWireMessage      ──┴─▶ DYIMBridge.chat/message ──▶ DYIMStore.applyWire*
```

- 桥只 `import Foundation`：映射逻辑（未读数、媒体种类、时间单位、可见性）能被**真跑一遍**
  —— `scripts/test_im_bridge.py` 用桩类型顶替协议层，编译并执行 12 条断言，全过。
- 进 store 只有两个入口：`applyWire(_:me:)`（整份首页快照 → `replaceAll`）与
  `applyWireMessages(_:conversationID:me:)`（单个会话的最近 N 条 → 事务）。
- 为什么用 `replaceAll` 而不是逐条 `perform`：协议层给的是权威快照，逐条合并会留下服务端已删的旧条目。

映射规则（都有断言守着）：

| 协议字段 | 界面层 |
| --- | --- |
| `badge - readBadge` | `unreadCount`（不猜，原样推） |
| `type` 1/2 | `kind` .direct / .group |
| `setting_info` mute/pin | `isMuted` / `isPinned` |
| `content.aweType / aweme_type` | `kind` .video / .image |
| `content.video.url` | 附件 `remoteURL` + `source == .video`（走 DYVideoCache） |
| `createdMS` | `sentAt`（毫秒 → 秒，断言容差 0.001） |
| `type ≥ 50000` | 丢弃（服务端特殊消息，官方 UI 也不显示） |
| `isSystem` | `author == .system`，不当成我发的 |

## T6b / T2 / T3 已落地：数据能到界面了

```
DYNativeIM ──▶ DYIMFeed.refresh()/loadMessages() ──▶ 桥 ──▶ DYIMStore ──▶ 视图（只读快照）
                                                                ▲
                                           DYIMFeed.send() ─────┘（本地先落「发送中」）
```

| 文件 | 只做一件事 |
| --- | --- |
| `neox/IM/DYIMFeed.swift` | 拉取 → 过桥 → 进 store → 报错；发送三态（已发 / 被拒 / 未确认） |
| `neox/IM/DYIMChatListScreen.swift` | 大标题 + 搜索 + 未读蓝色胶囊 + 下拉刷新 + 空态/错误态 |
| `neox/IM/DYIMChatScreen.swift` | 气泡（自己/对方）、日期分隔、气泡内时间与投递状态、输入栏 |

入口：设置 →「通信 → 会话（新版）」（`settings.im.entry`）。判据 `test_im_architecture.py` 会检查这个入口
存在 —— 否则新界面就是死代码。

**未确认不重发**：`DYNativeIM.sendText` 抛 `DYIMError.unconfirmed` 时，消息停在 `.sending` 并把话说明白；
宁可让用户看到不确定，也不静默重发 —— 重发在用户眼里就是「我说了两遍」。

## 还没做的（诚实）

- **新旧两套并存**：底部的「消息」页仍是旧的 `DYMessagesScreen`；新版从设置里进。
  接管旧页是下一步（先在真机上验过再换，避免又一次「编译通过但用户看到黑屏」）。
- **没有持久化**：`DYIMStore` 目前是内存态，重启即失（T6 一并解决）。
- **没有真机验证**：桥是 L1（swiftc 编译 + 运行）级别，仍未上真机看效果。
- **没接真实网络数据**：桩类型代替协议层跑通映射，但没在真机上用真账号拉过一次（需要登录态）。
- **没有真 agent 接入**：`DYIMPeerKind.agent` 与 `DYIMChatMessage.toolSteps` 只是预留位（阶段三 F6）。
- **没跑过真机**：整层只有静态判据 + `swiftc -parse`，L3 仍是零证据。
