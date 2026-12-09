# 进化路线图（唯一在途清单：视频 App × Telegram 风格 IM × Neo AI）

近任务与远任务融合在一张表里，每条写清「为什么现在做 / 完成判据」。
只存未完成项，完成即退场（证据在 commit 与判据读数里）。
机制说明见 `docs/evolution.md`；判据台账见 `config/gates-quarantine.json`。

## 现状读数

| 指标 | 现在 | 起点 |
| --- | --- | --- |
| 静态判据 | 93 个，**全绿**；含 2 条 meta 判据防回潮 | 87 个 / 绿 40 / 红 47 |
| 判据空洞 / 盲区 | 0 / 0（预算都是 0） | 未度量 |
| Telegram 令牌 | 已落地，会话行已接入（`test_telegram_style.py`） | 无 |
| 无中心服务器 | 已落地：局域网直连 + 自建中继 + AES-GCM 端到端（`test_im_crypto.py` 真跑，`test_im_network.py` 查结构） | 无 |
| 自带大模型 | 已落地：OpenAI 兼容流式，密钥在 Keychain，AI 会话与真人会话同一个列表 | 无 |
| 会话/发现/我 | 已落地：会话第一入口，媒体降为「发现」里的一个小模块 | 无 |
| IM 架构骨架 | 已落地（Store/Transaction/Presentation/MediaPipeline，`test_im_architecture.py`） | 无 |
| 真机证据（L3） | **0** | 0 |
| Neo AI 接入 | 0 | 0 |

## 阶段一：IM 外观（近，正在做）

吸收 `cloveric/tarobird`（AGPL，480★，聊天即界面的 ADE）与 Telegram 官方视觉规范，
把 neox 的信息页做成真正的 IM 形状。

| # | 事项 | 为什么现在 | 完成判据 |
| --- | --- | --- | --- |
| T0 | ~~IM 架构骨架~~ 已做（`neox/IM/*`：Store/Transaction/Presentation/MediaPipeline） | Telegram-iOS 的四条骨架，先把状态与表现层理顺，否则界面越做越乱 | ✅ `test_im_architecture.py` 绿 |
| T1 | ~~令牌表 + 会话行~~ 已做（`neox/DYTelegramTheme.swift`） | 数字散在各视图是改不动风格的根本原因 | ✅ `test_telegram_style.py` 绿 |
| T2 | ~~气泡/日期分隔/输入栏~~ 已做（`neox/IM/DYIMChatScreen.swift`，按 store 版本号增量刷新）；剩：附件预览真加载、长按菜单、失败重发 | 有界面了，但附件还是占位块 | 接 `DYIMMediaPipeline` 真出图/出视频 |
| T3 | ~~大标题 + 搜索 + 空态 + 未读胶囊~~ 已做（`DYIMChatListScreen`）；剩：编辑/多选、未读分组 | 列表能看了，但还不能批量操作 | 补编辑态 |
| T4 | 底部页签统一成 Telegram 观感（49pt、25pt 图标、10pt 字） | 现在页签是 INS 风，和列表风格不搭 | 页签尺寸走 `DYTelegram.Tab`；判据校验 49/25/10 |
| T5 | 深色模式逐页过一遍 | 令牌有夜值，但视图里还有 `.white`/`.black` 写死 | 三页（信息/聊天/我）在夜间那张截图里没有纯白块 |

## 阶段二：IM 能力（中，照 tarobird 的形态）

| # | 事项 | 为什么 | 完成判据 |
| --- | --- | --- | --- |
| T6 | ~~协议层桥~~ 已做（`neox/IM/DYIMBridge.swift` + `applyWire*`，`test_im_bridge.py` 真编译真跑）；剩：把桥接到界面上 | 数据能进来了，但还没有视图消费它 | 打开会话时用 `applyWireMessages` 装载，列表用 `applyWire` 刷新 |
| T7 | 通知与未读模型：应用内横幅 + 页签角标（胶囊数字） | 现在未读只体现在行尾胶囊 | 角标数字与 `DYBadges` 单一真源 |
| T8 | 附件与预览：图片/视频/文件，点击进播放器 | 视频 App 的 IM 必须能发视频 | 相册与文件两种来源；失败有明确文案 |

## 阶段三：把 Neo AI 接进来（远）

| # | 事项 | 为什么远期 | 起手动作 |
| --- | --- | --- | --- |
| F6 | 会话即 agent session：每条会话背后可以是人或 Neo | tarobird 的核心判断——IM 是 agent 的天然界面 | 定义 `DYAgentTurn`（用户消息 / agent 流式片段 / 工具调用 / 结果），先用假 agent 跑通 UI |
| F7 | 流式追加与中断恢复 | 模型输出是流，IM 是离散消息，两者要桥 | 增量渲染 + 断线后从最后一条恢复 |
| F8 | 工具调用可视化（像 tarobird 的 run 面板） | 用户要看得见 agent 在干什么 | 折叠式步骤条，失败步骤标红 |

## 判据侧（并行，不阻塞 UI）

| # | 事项 | 完成判据 |
| --- | --- | --- |
| N1 | 台账 22 条烧到 ≤10 | `run_gates.py` 台账数递减 |
| N2 | `cache_order` / `live_playback_gate` 收口（编译夹具换 SwiftPM 产物） | 两条真绿 |
| N5 | 第一次真实 L3：装 `iphone-control` 跑 `device_drive.py --run` | 七步冒烟 + 截图证据 |
| F1 | 3 条核心判据的变异测试（人为破坏实现必须变红） | 3/3 变红 |
| F5 | 真机冒烟产品化（`make device-smoke`） | 一条命令跑完 |

## 规矩（不变）

1. 说「做完了」必须报跑到哪一层：L0 静态 / L1 语法 / L2 离屏渲染 / L3 真机。
2. 台账只准减不准增；条目必须写 `reason` 与 `fix`。
3. 判据跟着代码搬家；断言不存在的字符串就是空洞 —— 两个探针都在 CI 里。
4. 每轮收工：CI 绿 → 合 main → `nt_reflect.py` 记反思。

## T7 落地：装完不懵（build 145）

空状态 ≠ 一堵墙。会话列表空的时候给三步引导，勾按**真实状态**判断：

| 步 | 完成判据 | 点进去 |
| --- | --- | --- |
| 配置模型（自带钥匙） | `DYIMLLMStore.isReady` | 模型与网络 |
| 设一个房间口令 | 房间口令非空 | 模型与网络 |
| 开一个会话 | 会话数 > 0 | 新建 AI 会话 |

AI 会话在未配置模型时不再「发出去才报错」：聊天页直接给
「这个会话背后是大模型，但还没配置接口」+「配置模型」按钮。

判据 5 条（`scripts/test_im_ux.py` 第 6 段）：三个标识存在，且勾的状态必须读真实状态 ——
把 `DYIMLLMStore.isReady` 换成 `true` 就会红。
