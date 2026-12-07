# 功能熔炼：从几份抖音插件里吸收「主模块 + 一张表 + 一堆开关」的骨架

日期：2026-12-07。对象：`~/Downloads/Telegram Desktop/` 下那七件东西。

> 只做**特性吸收**：从二进制里读出它们各自做了什么、开关怎么组织，然后用我们自己的实现
> 重做一遍。不搬它们的代码、不重打包它们的二进制。

## 1. 实际读到的东西（事实，不是猜）

| 文件 | 形态 | 目标 | 读到的特征（符号/字符串证据） |
| --- | --- | --- | --- |
| `修复抖音自动播放失败_0.0.1-15+debug.deb` | MobileSubstrate 插件（`AWEME.dylib`） | 官方抖音 | 单一修复项：自动播放失败 |
| `com.huami.dyyy_3.0.2.deb` | 插件（`DYYY.dylib`） | 官方抖音 | 同上一族的修补集 |
| `DY778-1.1-4-rootless.deb` + `DY778.dylib` | 插件 + 主 dylib | 官方抖音 | **直播间助手**：开奖/关注/免费领取/商品分类（鸡爪…奶茶、外套…衬衫）、`dy778_room_switch`、`hide_like_tab`、`download_addr/download_url`、音频增强（`AudioBoost-LICENSE.txt`） |
| `DYins-v1.0.7.dylib` | 通用二进制（arm64 + arm64e） | 官方抖音 `AWE*` | **界面净化**：`AFDPureModePage*`（纯模式页）、`AFDStroyDiverseDiggAnimationController`（点赞动画）、`account_switch_unfollowed/verified`、`di_home_live_pulse`、`dk_save_sticker` |
| `HJJHelper_v1.0.1.dylib` | 插件 | 官方抖音 `AWE*` | **播放器与清理**：`AWEDPlayerVideoController_Merge`（播放器合并）、`AWEDPlayerSpeedController`（倍速）、`AWEFeedIPhoneAutoPlayManager`（自动播放）、`AWEHotListDataController`（热榜）、`dai_v101_topbar_cleaner_enabled` / `dai_v101_topbar_hide_reddot`（顶栏净化 / 隐藏红点）、`dai_v104_auto_spark_enabled`、`dai_v104_video_meta_enabled`、`dai_v31_cleaner_*`（自动清理）、`auto_clean_cache_enabled` |
| `Coda-iOS-0.1.3.ipa` | 独立 App | — | 不是插件，是另一个客户端 |

## 2. 这几份东西的共同骨架（值得吸收的部分）

1. **一个主模块**：所有能力在一个 dylib 里，按版本前缀分代（`dai_v104_*`、`dai_v31_*`）。
2. **一张功能表**：能力不是散落在各处代码里，而是「表 + 键」；键名自带语义。
3. **开关即 API**：每个能力一个布尔开关，默认值集中声明，UI 只是这张表的渲染。
4. **同类合并**：倍速/自动播放/播放器合并都挂在同一个播放器控制器族上（`AWEDPlayer*`），
   顶栏净化与隐藏红点也同属「界面噪音」一类。

它们的弱点同样明显：**开关与接线脱钩** —— 有的键读不到任何实现，点了没反应也没人知道。

## 3. 我们在 neox 里怎么落（已实现）

| 吸收的骨架 | 落点 |
| --- | --- |
| 一个主模块 | `neox/Features/DYFeature.swift`：`DYFeature` + `DYFeatureCatalog` + `DYFeatureCenterScreen` |
| 一张功能表 | `DYFeatureCatalog.all`（16 项，四组：播放 / 界面 / 内容源 / 存储） |
| 开关即 API | `DYFeatureRow` 直接读写 `UserDefaults`，一改就写日志 `DDFEATURE <id>=<值>` |
| 同类合并 | 静音原先 3 处入口、缓存条数 2 处 → 全部收敛到这张表（键不变，旧入口继续可用） |
| 顶栏净化（HJJHelper） | 换成 INS 底部标签后顶栏整排删掉，比 hook 净化更彻底 |
| 隐藏红点（HJJHelper `topbar_hide_reddot`） | 登记为 `hidebadge`，**标「未接线」**（红点现在由 `noticeUnread` 驱动，要接进底部标签） |
| 自动清理（HJJHelper `auto_clean_cache_enabled`） | 由 `DYVideoCache` 的条数上限 + 启动清理承担；开关化留待下一批 |

**判据（`scripts/test_feature_catalog.py`，CI 跑）**：每个登记项必须有唯一 key、那个 key 必须在
catalog 之外真被读过、标 `planned` 的不许带 key、设置页必须有入口。
当前读数：登记 16 项 / 已接线 15 / 未接线 1（`hidebadge`）。

## 4. 明确不做的

- **不重打包、不反编译它们再分发**：能力照做一遍，代码是我们自己的（GPL-3.0）。
- **不 hook 官方抖音**：neox 是独立客户端，走公开接口与自有界面；
  它们的 AWE* 私有类/方法在我们这里没有对应物。
- `Coda-iOS-0.1.3.ipa` 是另一个完整 App，不进来。

## 5. 开关策略：默认厂商行为 + 少量自由开关（2026-12-07 定稿）

用户裁决：**默认特性自动按默认厂商行为走，只留几个可以自由选择的开关。**
落地成 `DYFeature.adjustable`：

| 类别 | 数量 | 行为 |
| --- | --- | --- |
| 可自由选择（`adjustable: true`） | 6 | 自动连播 / 默认静音 / 后台播放 / 自动缓存下一个视频 / 统一媒体源 / 离开应用自动画中画 —— 面板上只出现这 6 个（常用区 5 个 + 播放组 1 个） |
| 默认厂商行为（`adjustable: false`） | 14 | 环境光、弹幕、清晰度、弹幕密度、推荐插直播/广告/商品、隐藏红点、自动清理、竖屏 70%、横屏只横屏、后台直播声音、自动下载…… 不给入口 |

**关键一条**：不给入口 ≠ 让它暗地里生效。`DYFeatureCatalog.applyVendorDefaults()` 在
`NeoxApp.init()` 里跑一次，把非可调项的键**压回默认值** —— 旧版本留下的值不会继续在
看不见的地方起作用。设置页里对应的 4 个控制（环境光 / 弹幕 / Wi-Fi 清晰度 / 蜂窝清晰度 /
弹幕密度）已删除，只留一行指向功能中心。

判据（`scripts/test_feature_catalog.py`）：可调项必须在 3~8 个之间、`pinned` 不得多于可调项、
`applyVendorDefaults` 必须有实现且被 App 启动调用、设置页不许再留已搬走的键。
当下读数：登记 20 项 / 已接线 20 / 未接线 0 / 常用 5 / 可调 6。
