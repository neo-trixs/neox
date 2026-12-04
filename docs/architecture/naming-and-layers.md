# neox 命名与分层（唯一口径）

## 一、四层（依赖只能向下）

| 层 | 目录 | 前缀 | 允许 import | 不许 |
| --- | --- | --- | --- | --- |
| L0 模型 | `neox/Models/` | `DY`（沿用上游名，不改） | Foundation | SwiftUI / UIKit / Combine / WebKit |
| L1 核心件 | `neox/Core/` | `DY` | Foundation, 少量 Combine | 视图类型、`@State`、UIKit 视图 |
| L2 大脑 | `neox/NeoBrain.swift` | `Neo` | Foundation, SwiftUI（只为 Environment） | 写盘、裸 Task、算分 |
| L3 视图 | `neox/*View*.swift`、`DYMangoTab` 等 | `DY` | 一切 | 直接取引擎单例、自己写盘、起裸 Task |

## 二、命名

| 类别 | 规则 | 例 |
| --- | --- | --- |
| 类型 | `DY` + 语义名，不加 App 名 | `DYAweme` `DYRecommendEngine` |
| 大脑层 | `Neo` 前缀 | `NeoBrain` `NeoDefaultBrain` |
| 环境键 | `\.dyXxx` | `\.dyHingeClosed` `\.neoBrain` |
| 通知名 | `neox.<域>.changed.<key>` | `neox.store.changed.<key>` |
| 文件名 | 与主类型同名 | `DYDisplayPlan.swift` |
| 门脚本 | `scripts/test_<域>.py` | `test_display_plan.py` |

## 三、纪律

1. **单写者**：所有写经 `DYStore`；视图与大脑都不许 `UserDefaults.set` / `write(to:)`。
2. **单取消归属**：任务的取消由 `DYCancellable` 持有，视图不留 `Task?` 字段。
3. **列表更新走计划**：`DYDisplayPlan` 出 insert/delete/update/move，不许整表重来。
4. **视图不认引擎**：一律 `@Environment(\.neoBrain)`。
5. **判据只看代码行**：门里的「禁某字符串」必须跳过 `//` 注释行（已两次绊到自己）。
