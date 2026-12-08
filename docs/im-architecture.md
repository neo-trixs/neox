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

## 还没做的（诚实）

- **只有骨架，没有界面**：列表与聊天页仍是旧的 `DYMessagesScreen`；
  新 IM 层的界面（气泡/输入栏/日期分隔）是路线图 T2。
- **没有持久化**：`DYIMStore` 目前是内存态，重启即失（T6 一并解决）。
- **没有真 agent 接入**：`DYIMPeerKind.agent` 与 `DYIMChatMessage.toolSteps` 只是预留位（阶段三 F6）。
- **没跑过真机**：整层只有静态判据 + `swiftc -parse`，L3 仍是零证据。
