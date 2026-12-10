# `app/ios/mobile/` —— iOS 手机版（iPhone / iPad）

**只放差异。** 共享源码在 `app/macos/desktop/neox/`（唯一真源）；本目录若出现共享逻辑的副本，
就是同一能力的第二处实现 ⇒ 判红方向（`app/README.md` 判据 2）。

## 为什么是 `app/ios/`，不是交接单写的 `app/macos/mobile/`

`~/Downloads/neox-handoff.md` 第 2 项写「构建代码搬到 `app/macos/mobile`」—— **该条与本案判据冲突，以判据为准**：

1. `app/macos/mobile/README.md` 明写「**macOS 没有手机版** …… ⛔ 落地前不许塞代码」，并把 iPhone/iPad 形态指向 iOS 平台位；
2. `app/README.md` 判据 3 把形态（desktop / mobile）定为**第二维**，平台是第一维 ⇒ iOS 是新平台位，不是 macOS 的形态位；
3. `config/dir-standard.json` 中 `app/macos/mobile` 的 reason 同样是「macos mobile 形态差异位」；
4. 两平台的**构建链毫无重叠**：iOS 走未签名 IPA（`xcodebuild` + `package_unsigned.py`），macOS 走 `.app` + 硬化运行时 + `notarytool` 公证。

四条一致 ⇒ 交接单第 2 项目标路径作废，落位为 `app/ios/mobile/`。

**没有 `app/ios/desktop`。** `project.yml` 的 `TARGETED_DEVICE_FAMILY = 1,2` = iPhone + iPad，两者同为触控形态 ⇒
本平台只有 mobile 一态。⛔ 不造空锚点（空壳目录 ≠ 布局锚点，是「假控件」的同族缺陷）。

## 本形态的真差异

1. **部署与 SDK 位**：`IPHONEOS_DEPLOYMENT_TARGET = 16.0`；`TARGETED_DEVICE_FAMILY = 1,2`；方向位 Portrait + Landscape（iPad 多一个倒置竖屏）。
2. **权限与 plist**：`NSCameraUsageDescription` / `NSMicrophoneUsageDescription` / `NSPhotoLibraryUsageDescription` /
   `NSPhotoLibraryAddUsageDescription`（发布作品用）；`ITSAppUsesNonExemptEncryption = NO`。
3. **后台行为**：`UIBackgroundModes = [audio]`，**默认切后台停声**，只有「更多」菜单打开「后台播放」才续响；
   ProMotion 必须 `CADisableMinimumFrameDurationOnPhone = true` 才跑 120Hz（否则弹幕/翻页锁 60Hz）。
4. **分发形态**：`xcodegen generate` → `xcodebuild`（关闭签名）→ `scripts/package_unsigned.py` 出未签名 IPA。
   与 macOS 的签名/公证链是两条互不替代的流水。
5. **依赖**：VLCKit 以 SPM xcframework 引入（`scripts/fetch-vlckit.sh` 拉 ~1GB，走 CI cache，**不进库**）。
6. **API 门**：iOS 26/27 专属 API（Duo 折痕 `reservedRegions`/`onHingeChange`、`toolbarVerticalBehavior`、`glassEffect`…）
   一律 `#if NEOX_DUO_APIS`（默认**不定义**），⛔ 不用 `compiler(>=6.2)` 判断。

## 当前状态（诚实，2026-12-09）

**已有真实代码（不再是空目录）**：

```
app/ios/mobile/
├── Package.swift     本地验证包（NtUI 库 + Neox 可执行 + NtUITests）
├── project.yml       XcodeGen 工程描述（真机/CI 用；Neox.xcodeproj 是生成物，不入库）
├── NtUI/             nt-ui 的 iOS 实现（Tokens / Primitives / Components / Chat / Lists / A11y）
├── Neox/             应用层（NeoxApp / RootView / ChatList / Chat / Settings）
├── scripts/          gen_tokens.py（token 生成+对账）· check.sh（4 道本地门）
└── docs/             NTUI_IOS_ARCH.md（骨架 + Telegram 吸收清单 + 缺口）
```

设计与吸收记录：
- **[`docs/NTUI_IOS_ARCH.md`](docs/NTUI_IOS_ARCH.md)** —— 骨架、Telegram 吸收清单、验证链
- **[`docs/INTERACTION_ABSORPTION.md`](docs/INTERACTION_ABSORPTION.md)** —— 13 类交互原则逐条落点台账（✅62 / 🟡28 / ⬜46）
- **[`docs/VPHONE_UI_TEST.md`](docs/VPHONE_UI_TEST.md)** —— 虚拟 iPhone 评估记录（**未采用，已卸载**；替代路线是 XCUITest）

**本地一条命令验证**（不需要 Xcode）：

```bash
cd app/ios/mobile && scripts/check.sh
# ① token 对账（生成物 == design-tokens.json）
# ② swift build（NtUI + Neox 类型检查）
# ③ swift test（7 suites / 57 断言：token·对比度·气泡·分组·列表·冒烟）
# ④ xcodegen generate（project.yml 合法）
```

**像素核对**：`swift test --filter Snapshot` 会在
`NtUI/.build/snapshots/{gallery-light,gallery-dark}.png` 产出亮/暗两档画廊
（`ImageRenderer` 离屏渲染，同一份 NtUI 源码）。

**CI 已跑通（实跑记录，不是描述）**：

`neo-trixs/neox` 的 `ntui-ios.yml`，**run 48428452313 —— 五个 job 全绿**：

| job | 内容 | 结果 |
|-----|------|------|
| gate-tokens | 生成物 == 真源副本 | ✅ |
| gate-swift | `swift build` + `swift test`（**91 断言 / 11 suites**） | ✅ |
| gate-package | `xcodegen` + 模拟器构建 + `iphoneos` Release + 未签名 IPA | ✅ 576 KB |
| gate-shots | 装模拟器 → 冻结状态栏 → 截图（亮/暗 × 列表/会话/设置）→ **与基线逐像素比对** | ✅ 4 张，差异 0.000% |
| gate-ui | XCUITest **9 条**：进入会话 / 点气泡出回复横幅并取消 / 输入发送 / 切设置 / 换主题 / 搜索零结果救援 / 未读清零 / 大字号可用 | ✅ 9 tests，201s |

构建位说明：本仓只放**真源**；CI 用 `scripts/mirror_to_neox.sh` 单向镜像到
`neo-trixs/neox:ntui-ios/`（与那仓的 `neox/` 应用完全隔离：不同目录、不同工程
`NeoxNtUI.xcodeproj`、不同 bundle id `com.neotrixs.neox.ntui`）。

**⛔ 仍不成立的**（不许当成已完成）：
3. **媒体只做了图片**（等比占位 + 高度上限 + 图上时间戳），语音/文件/贴纸未做；
   列表过渡是降级的（淡入+轻推，无尺寸插值）；没有声音反馈（详见架构文档 §5）。
4. **交互路径已验证（9 条 XCUITest），仍有空白**：覆盖「点行→进入会话」
   「点气泡→回复横幅→取消」「输入→发送」「切设置」「换主题」
   「搜索零结果→救援按钮恢复」「打开会话→未读清零」「辅助功能 XL 字号下仍可发送」。
   未覆盖：长按/滑动删除、深链接、超长消息换行、RTL 语言下的真实排版、
   iPad 分栏。虚拟 iPhone 方案已评估并卸载（见 `docs/VPHONE_UI_TEST.md`）。
5. **镜像需手动推**：改完本仓代码要跑 `scripts/mirror_to_neox.sh` + 推分支，
   CI 才会验 —— 这一步还没自动化成 push 钩子。
6. **像素基线比对已跑通**：CI `gate-shots` 在**两次独立运行**之间得到
   **0.000%** 差异（阈值 0.05%），前提是冻结了模拟器状态栏（否则右上角时钟
   每分钟抖 0.1–0.25%，会把阈值逼成假绿）。

**工具链妥协（会消失，但现在必须在）**：CLT 的 SwiftUI 模块不带宏插件，
`@State` / `#Preview` 编译不过 ⇒ 框架内统一 `@NtState` / `NtStateObject`，
previews 全部移除。接上 CI 后一次性换回（架构文档 §5.3 有清单）。

## 落地前置（更新：只剩 CI 腿）

原五条（CI 腿归属、不带 `.git`、五处路径改写、干净树迁移、单测随迁）中，
后四条已随本次落地消解 —— 代码是在本仓**原生写**的，不是从 `/tmp/douduo`
拷贝，因此不存在 gitlink / 路径改写 / 携带在途改动的问题。

**唯一剩余前置**：在 `Neo` 的 CI 里加 ios 腿 —— `macos-15` + Xcode 16.4 +
`iphoneos18.5`，步骤为

```bash
python3 app/ios/mobile/scripts/gen_tokens.py --check
cd app/ios/mobile && xcodegen generate
xcodebuild -project Neox.xcodeproj -scheme Neox -sdk iphoneos \
           -configuration Release CODE_SIGNING_ALLOWED=NO \
           -derivedDataPath build build
```

绿了之后才能说「iOS 归位」。

## 消费者（改这里要一起跑）

- `app/README.md` 判据表（布局树与判据 3 的平台位清单）
- `config/dir-standard.json` 的 `roots.app` 与 `roots["app/ios/mobile"]`
- `plugins/scripts/check-layout.sh` 的 `ALLOW_DIRS`（`app` 为根，已登记）
- 根 `Cargo.toml`：⛔ 本目录**不含 Rust crate**，不得登记为 `members`
- `.github/workflows/`：前置 1 定下后才有本目录的腿
