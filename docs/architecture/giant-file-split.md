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

## 3. 只放宽、不改行为的 5 处可见性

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

## 6. 实测矩阵（全是 CI 真跑，不是估的）

四批拆分 + 一次编译模式实验，六轮 GitHub Actions 的账：

| 轮次 | 树 | 编译模式 | 编译 | 预编测试靶 | 跑单测 | 墙钟 | IPA |
|---|---|---|---:|---:|---:|---:|---:|
| 47383694620 | 1 个巨文件 | WMO（默认） | 191s | 81s | 138s | 7m44s | 20MB |
| 47456205088 | 拆 10 文件 | WMO | 280s | 105s | 174s | 10m23s | 20MB |
| 47457556295 | 拆 10 文件 | singlefile | 208s | 88s | 137s | 8m23s | 23MB |
| 47459229515 | 拆 20 文件 | singlefile | 208s | 79s | 155s | 8m23s | 23MB |
| 47460353985 | 拆 34 文件 | singlefile | 230s | 140s | 153s | 9m56s | 23MB |
| 47461831645 | 拆 52 文件 | singlefile | 235s | 137s | 253s | 11m33s | 23MB |

### 三个反直觉的实测结论

1. **拆文件在 WMO 下是纯亏**（191s → 280s）。Release 默认整模块一次前端调用，
   文件数再多也不并行，多出来的是「同一份 import 与声明被重解析 N 次」。
2. **切 singlefile 才把亏空补回来**（280s → 208s），代价是跨文件优化退化，**IPA 20MB → 23MB（+15%）**。
3. **继续拆不会继续变快**（208 → 230 → 235s），单测步骤也从 137s 涨到 253s。
   文件数不是免费变量：每个文件都要自带 import、都要单独过一遍前端。

⇒ **P1 的价值是「可维护性」，不是速度**：最大单文件 6,743 → 1,726 行，>3,000 行的文件 4 个 → 0 个。
「10× 提速」不在这一层，剩下的杠杆只有两个：**CI 结构（并行 job / 缓存）**和 **SPM 模块化（增量编译）**。

## 7. 编译模式定案（T4，同一棵树上的两态实测）

同一棵「214 个 Swift 文件」的树，只改编译模式跑两轮：

| 模式 | 编译 | 墙钟 | IPA |
|---|---:|---:|---:|
| `wholemodule`（Release 默认） | 238~268s | 7m51s | **20.0MB** |
| `singlefile` | 208~235s | 5m53s | 23.0MB |

结论：**用默认 WMO**。编译差在噪声内（±10%），但体积差 15%；
而且 WMO 是 Swift 官方给 Release 的默认，不写配置就没有「下一个人不知道这行干嘛」的债。
拆文件的价值是可维护性（最大文件 6,743 → 1,726 行），别再指望它提速。
