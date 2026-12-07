# 真机自动化：吸收 `Derrors/iphone-control`

来源：<https://github.com/Derrors/iphone-control>（MIT，468★，Rust 139k 行，2026-12）。
它让 AI agent 通过 USB / Wi-Fi 操作**真机** iPhone / iPad：一个 Rust 单文件二进制，
MCP 服务端 + 可选实时看屏，**不需要 Xcode、不需要越狱、iOS 27+ 连 Apple ID 都不用**。

## 为什么我们要收

我们最大的坑一直是「本机没有 Xcode/iOS SDK ⇒ 只能在 CI 里编、装到手机上才看得见」。
白屏那次就是例子：编译过、测试过、装上才黑。而且模拟器上的 XCUITest **点不到**顶栏
频道页签（`kAXErrorCannotComplete`），`scripts/uitest_inventory.py` 里 364 个标识符
有一大批从来没有在真机上被点过一次。

iphone-control 补的正是这一块：真机上按 a11y id 点、等、读树、截图、看日志、拿崩溃报告。

## 收的架构（不是抄代码，是收结构）

三层，设备控制在核心：

| 层 | 做什么 | 我们要不要 |
| --- | --- | --- |
| 设备控制 | 常驻守护进程独占设备，隧道 / HID / 无障碍会话复用；MCP 与 CLI 只是薄客户端 | ✅ 直接用它 |
| 接入 | 本机 stdio MCP；跨机 `--url` / `/mcp` | ✅ 只用 stdio |
| 控制页 | 浏览器看实时画面（iOS 27+ 硬件 HEVC ~60fps）、人工接管 AI 任务 | ❌ 我们用不上 |

两条设备路线，按 iOS 版本选：

- **iOS 27+ 原生控制（默认）**：系统无障碍服务读屏幕，HID 送点击/滑动/按键，
  CoreDevice 拉起 App。手机上一行代码都不装，不用签名，几秒就绪。
- **iOS 17–26 WebDriverAgent**：免费 Apple ID 签名装 WDA，7 天到期自动重签。

吸收过来的三条硬经验（都写进 `scripts/device_drive.py` 了，`scripts/test_device_drive.py` 守着）：

1. **先看再动，不许 sleep 猜时间**。动作之后一律 `iphone_wait_for(id:)` 等目标出现。
   （我们旧 XCUITest 里大量 `sleep(2)` 是同一个毛病的另一种写法。）
2. **相信 `delivery`**。工具会回报 `sent` / `not_sent` / `unknown`。`unknown` 的意思是
   「可能已经生效」，此时**重试等于点两下**（下单、发帖那种就废了）。正确动作：截图看清楚，
   再决定。`not_sent` 才可以重试。
3. **读树 `incomplete` 时，缺的元素不等于不存在**。无障碍遍历会撞元素上限或超时，
   它自己会说 `incomplete: true`。此时别据此断言「按钮没了」，换截图或先滚动。

另外两条工具设计上的判断也吸收进了我们的脚本：坐标一律用**点（pt）**并随屏幕方向旋转；
一个动作可以带 `then: "elements"` 让服务端等画面稳定后同一次返回新状态（少一轮往返）。

## 怎么用

```bash
# 装（macOS/Linux，二选一）
curl -fsSL https://raw.githubusercontent.com/Derrors/iphone-control/main/install.sh | sh
# 或者从 releases 下二进制，或 IPHONE_CONTROL_BIN 指到已有二进制

# 看我们的冒烟路径要做什么（不需要真机，空转）
python3 scripts/device_drive.py --plan
python3 scripts/device_drive.py --ids           # 387 个运行时标识符（清单 + 两处插值展开）

# 真的驱动一台连着的手機
python3 scripts/device_drive.py --run
python3 scripts/device_drive.py --run --install ~/Downloads/neox-unsigned.ipa
python3 scripts/device_drive.py --run --only 我   # 只跑到「我」页
```

冒烟路径（`STEPS`）：

| # | 动作 | 等什么 |
| --- | --- | --- |
| 1 | `iphone_status` | — |
| 2 | 拉起 `me.rrmm.neox` | `douyin.tab.recommend` |
| 3 | 点「信息」页签 | `douyin.tab.messages` |
| 4 | 点「我」页签 | `douyin.mine.features` |
| 5 | 进功能中心 | `feature.center` |
| 6 | 拨「自动连播」 | —（可调 6 个开关之一） |
| 7 | 回「推荐」 | `douyin.tab.recommend` |

失败时报告目录（默认 `reports/device-<时间戳>/`）会落截图的结构化结果，不会静默跳过。

## 标识符只有一个真源

`scripts/uitest_inventory.py` 扫描源码得到清单；运行时会用到的插值 id 由
`device_drive.py` 展开：

- `douyin.tab.\(tab.rawValue)` → 从 `neox/DYBottomTab.swift` 的 `enum DYRootTab` 展开
- `feature.\(feature.id)` → 从 `neox/Features/DYFeature.swift` 的 20 个登记项展开

冒烟路径里出现清单里没有的 id 会**直接拒绝**（退出码 2），不假装点到了。

> 顺手修的一个真 bug：清单脚本原来只 `glob("neox/*.swift")`，**不递归**，
> `neox/Features/*.swift` 里的功能中心 id 一个都没进过清单（361 → 364 个）。
> 判据 `test_ids_come_from_inventory` 现在会守住这条。

## 不做什么

- **不用它的控制页/任务编排**（viewer、task run、内建 Claude/Codex runner）——
  我们的 agent 就在本机，stdio 直连就够。
- **不把它的守护进程塞进 CI**：GitHub runner 上没有真机。CI 里跑的是
  `scripts/test_device_drive.py`（假 MCP 服务端），验驱动逻辑；真机跑是开发者本地动作。
- **不接管它的 WDA 签名/Apple ID 逻辑**：iOS 27+ 原生路线不需要，旧的 iOS 我们自己不覆盖。

## 判据

```bash
python3 scripts/test_device_drive.py     # 7 项：握手 / 逐步点击 / delivery 不重试 / 超时中止 / 清单真源
```

CI 里挂在 `core-package` 作业（`scripts/test_device_drive.py`），不需要真机、不需要装 iphone-control。
