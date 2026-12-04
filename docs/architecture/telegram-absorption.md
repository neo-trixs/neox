# 从 Telegram iOS 吸收什么、不吸收什么

> 对象：`TelegramMessenger/Telegram-iOS`（Swift，约 40 个 submodule）。
> 目标：把它的**结构纪律**搬进 neox，而不是把它 60 万行搬进来。
> 判据：每一条都要能落到 neox 里一个具体文件 + 一条门；落不下去的写进「不吸收」。

## 一、它的分层（读完 submodule 列表后的实际形状）

| 层 | 模块 | 职责 | 关键约束 |
| --- | --- | --- | --- |
| 存储 | `Postbox` | 唯一的本地状态仓库：SQLite + 键值 + 事务 | **单写者队列**，写必须包在 Transaction 里，读走 view/订阅 |
| 领域 | `TelegramCore` | Account / Peer / Message 的领域模型与写操作 | 只依赖 Postbox，不 import UI |
| 信号 | `SSignalKit` / `SwiftSignalKit` | 一次性 `Signal<T,E>` + `Disposable` | 生产者懒执行，消费即释放，禁止隐式全局回调 |
| 列表 | `Display` | 声明式列表引擎：`DisplayItem` 有稳定 id + 相等性，算出 insert/delete/update/move | UI 层只应用 diff，不整表 reload |
| 控制器 | `TelegramBaseController` | 导航栈 + 状态机 + 转场 | 控制器不直接持有数据，只拿 Context |
| 组件 | `ComponentFlow` | 声明式布局组合（比 SwiftUI 早的同类） | 纯函数布局 |
| 复用 | `AccountContext` | 把 Account 的依赖注入到 UI 树 | UI 从 Context 取，不 new 单例 |

## 二、neox 现状对照

| 能力 | neox 现在 | 差距 | 结论 |
| --- | --- | --- | --- |
| 本地状态 | `DYVideoCache`、`DYSeenHistory`、`DYRecommendEngine`、`DYAccountSnapshot` 各自持锁 / 各自 `UserDefaults` / 各自队列 | 同一份状态的写路径不止一条，落盘时机不一 | **吸收**：收敛成单写者仓库 |
| 领域模型 | `DYAweme`、`DYMediaItem`、`DYLiveModel` 散在 View 文件里（如 `DYAweme` 定义在 `DouyinFeedView.swift`） | 领域类型和 UI 同文件，改 UI 会牵动模型 | **吸收**：模型下沉（分步做） |
| 信号 | `async/await` + `@Published` + `NotificationCenter` 混用 | 没有「一次性信号 + dispose」的统一语义 | **部分吸收**：只统一取消语义，不搬 SSignalKit |
| 列表 | SwiftUI `ForEach` + `LazyVStack/LazyVGrid` | SwiftUI 自己 diff，够用；但 `DYFeedPager` 是 UIKit 偏移驱动，没有 diff 计划 | **部分吸收**：只给 Pager 加稳定 id 计划 |
| 依赖注入 | 单例 `X.shared` + `@Environment` 键 | `DYRecommendEngine.shared` 这类直接取，测试要清全局 | **吸收**：Context 式注入（先做推荐引擎） |
| 布局组合 | SwiftUI | — | **不吸收**：ComponentFlow 无收益 |

## 三、本轮落地（可运行、有门）

### 1. `neox/DYStore.swift` —— Postbox 的三条纪律

只搬结构，不搬引擎：

```
所有写 → DYStore.transaction { tx in tx.write(v, key:) } → 私有串行队列 → 逐 key 广播
```

- **单写者**：调用方不再持锁、不再自己开 `DispatchQueue` 写盘
- **合并写**：同一事务窗口内同 key 多次写只落最后一次（高频滑动不再把 IO 拖死）
- **可观测**：写完按 key 广播 `neox.store.changed.<key>`，读方订阅而不是轮询

门：`scripts/test_store_engine.py`（单写者 / 合并写 / 广播 / 迁移收口 4 组判据）。

### 2. 推荐引擎迁到 DYStore

`DYRecommendEngine` 原来自己 `UserDefaults.standard.set` + `DispatchQueue.main.async`，
现在读 `DYStore.shared.load`、写 `DYStore.shared.save`。门里禁止它再出现任何直接写盘。

## 四、下一批（按投入产出排序）

| # | 动作 | 文件 | 门 |
| --- | --- | --- | --- |
| 1 | `DYVideoCache` / `DYSeenHistory` / `DYAccountSnapshot` 迁到 DYStore | 各自 | `test_store_migration.py`：禁止 `UserDefaults.standard.set` 出现在这三个文件 |
| 2 | 领域模型下沉：`DYAweme` / `DYMediaItem` 移出 View 文件 | 新 `Models/` | `test_layer_boundary.py`：`import SwiftUI` 不许出现在模型文件 |
| 3 | `dyFeedDisplayPlan(items:)`：Pager 的稳定 id + 增删改计划 | `DYFeedPager.swift` | `test_display_plan.py`：换一批数据后计划里没有「全删全插」 |
| 4 | 取消语义统一：`DYCancellable` 包一层，替代散落的 `Task` 字段 | 全局 | `test_task_lifecycle.py`：视图消失后不残留 Task |
| 5 | 依赖注入：`DYRecommendEngine` 从 `@Environment(\.dyRecommendEngine)` 取 | `NeoxApp.swift` | 测试可注入假引擎 |

## 五、明确不吸收

- **SSignalKit 全家桶**：neox 已经是 async/await + SwiftUI 观察，搬进自定义信号系统只增加两套生命周期。
- **ComponentFlow**：SwiftUI 能表达，换不来收益。
- **Postbox 的 SQLite 引擎**：neox 的数据量（几千条媒体源 + 5000 条浏览记录上限）用键值足够；
  真到需要全文检索再换，接口已经收口在 DYStore，替换成本可控。
- **AsyncDisplayKit**：neox 用原生 SwiftUI/UIKit，混入 ASDK 是为 2014 年的 iPhone 4s 服务的取舍。
