# 测试打包（调用 iOS SDK 出未签名 IPA）

## 一句话

`./scripts/build_unsigned_ipa.sh` 一条命令：取 VLCKit → `xcodegen generate` → `xcodebuild -sdk iphoneos`（关签名）→ `scripts/package_unsigned.py` 出 `dist/neox-…-unsigned.ipa`。没 Xcode 的机器走 CI：`.github/workflows/build-unsigned-ipa.yml`（手动触发 + 推 `main`/`ios16-port` 自动跑，产物在 Actions 的 Artifacts（artifact 名 `neox-unsigned-ipa`））。

## 为什么本机（这台 Mac）编不了

实测过，不是猜的：

| 检查 | 结果 |
| --- | --- |
| `xcodebuild -version` | `error: tool 'xcodebuild' requires Xcode`（`xcode-select -p` 指向 Command Line Tools） |
| `/Applications` 里有没有 Xcode | 没有 |
| 本地唯一可用的 iOS SDK | theos 的**桩 SDK**（`iPhoneOS14.5/15.6/16.5.sdk`，只有头文件与 `.tbd`，无 Xcode） |
| 用桩 SDK 编 SwiftUI | `swiftc -target arm64-apple-ios16.0 -sdk …iPhoneOS16.5.sdk` → **`this SDK is not supported by the compiler`**（SDK 的 Swift 模块是 Swift 5.8 编的，本机编译器是 6.4.2） |

结论：SwiftUI App 的编译**必须**有真 Xcode（含 iOS SDK + `actool`/`codesign`/`xcodebuild`），桩 SDK 只够编 ObjC dylib。

## 本机有 Xcode 时

```sh
cd neox
./scripts/build_unsigned_ipa.sh                 # Release
CONFIGURATION=Debug ./scripts/build_unsigned_ipa.sh
```

- 需要 **Xcode 26 / iOS 26 SDK** 才能编出真液态玻璃；低版本 Xcode 也能编：iOS 26/27 专属符号已被仓库自己的开关 `#if NEOX_DUO_APIS` 隔离（默认**不定义**，`DDCompat` 自动走 `ultraThinMaterial` 降级）。要用 Xcode 27 打带全套 Duo 特性的包，把 `project.yml` 里的 `SWIFT_ACTIVE_COMPILATION_CONDITIONS` 那行取消注释即可。
- 关闭签名（`CODE_SIGNING_ALLOWED=NO`），产物是未签名 IPA，TrollStore 直接装，或用自签工具签。
- 产物：`dist/neox-<营销版本>-build<构建号>-unsigned.ipa` + `.sha256`（`IPA_NAME` 可改名，默认 `neox`）。
包名 `me.rrmm.neox`、可执行名 `neox`、桌面显示名 `neox`；旧版 `me.rrmm.douduo` 可并存安装（数据不互通）。

## 没有 Xcode 时（CI）

`.github/workflows/build-unsigned-ipa.yml`：

- runner：`macos-15`（自带真 Xcode）；步骤：装 XcodeGen → 取 VLCKit（带 `actions/cache`，key `vlckit-3.6.0`）→ `xcodegen generate` → `xcodebuild`（关签名）→ 打包 → `upload-artifact`。
- 触发：`workflow_dispatch`（可选 Release/Debug）+ 推 `main` / `ios16-port`。
- 失败时额外上传 `xcodebuild.log`，便于贴回来定位。
- 注意：VLCKit 约 1GB，首次跑会比较久；`macos-15` 若没有 iOS 26 SDK，编译会退到降级分支（不影响出包）。

## 可能踩到的两类坑（都已埋好处理位）

1. **iOS 26 专属符号**（`Glass` / `glassEffect` / `scrollEdgeEffectHidden` / `.glassProminent`）：只出现在 `DDCompat.swift`，已用 `#if NEOX_DUO_APIS` 包住，宏未定义时自动降级，不再因缺符号编译失败。
2. **`#available(iOS 27.1, *)` 段**（用了 `onHingeChange` / `reservedRegions` / `toolbarVerticalBehavior` 一类新 API）：只在 `#if NEOX_DUO_APIS` 内侧出现。**每条都必须有 `#else` 降级分支** —— 见下一节。

## 装完是空白界面（白屏）—— 2026-12-07 已修，别复发

**现象**：IPA 装得上、点得开，但整屏什么都没有（不闪退、无报错、日志里也没有异常）。

**真因**（不是加载失败，是**编译期**把界面裁掉了）：把 Duo 专属代码换成 `#if NEOX_DUO_APIS` 时，一批「整个 body 就是这一块」的位置没留 `#else`：

```swift
var body: some View {
    #if NEOX_DUO_APIS
    ...新界面...
    #endif          // ← 少了 #else content
}
```

宏未定义时这个 body 变成空视图（`EmptyView` 合法，编译绿、单测也绿）。最致命的是挂在 App 根视图上的 `DYHingeStateRoot` 与根视图 `DouyinFeedScreen` 自己 —— 两者一空，整个 App 就是白屏。改前实测 **12 处**（根视图 2、信息页 1、右侧栏/折痕避让/评论栏/独立页导航栏/系统 Tab 栏/搜索返回/直播铰链 9）。

**两层防线**：

| 层 | 位置 | 判据 |
| --- | --- | --- |
| 静态门（秒级，编译前） | `scripts/test_duo_api_fallbacks.py`（CI 的 ipa / core-package 两条腿都跑） | ①`#if NEOX_DUO_APIS` 若是某个花括号块的唯一内容且无 `#else` ⇒ 红；②12 个具名面必须各留一个降级分支；③根视图在宏之外必须落到 `DYUpstreamFeedScreen` |
| 运行时反证（0.5s，只靠 macOS SwiftUI） | `scripts/test_duo_api_fallback_render.swift`（core-package 腿） | 离屏 `ImageRenderer` 数非透明像素：缺 `#else` 的 body / 修饰器 = **0 像素**，补上后与基准 14400 像素一致 |
| 真机/模拟器回归 | `neoxUITests/DYBlankScreenTests.swift` | 启动 30 秒内顶栏两个页签必须存在（根视图空时一个都没有）；视频页必须有右侧功能栏；瓜果页刷新媒体信息后条数不回零 |

本地跑静态门 + 运行时反证（不需要 Xcode）：

```sh
python3 scripts/test_duo_api_fallbacks.py
swiftc -parse-as-library -o /tmp/duo-api-probe scripts/test_duo_api_fallback_render.swift && /tmp/duo-api-probe
```

反证（确认它真能抓住）：在未修的提交上跑会红 12 条；修好后 3 条用例全绿。


## 装法

1. 取 `dist/*.ipa`（或 CI Artifacts 里的同名文件）。
2. TrollStore → 直接安装；或用爱思/全能签/一键签 自签后安装。
3. 首次启动需在「设置 → 通用 → VPN与设备管理」信任证书（自签时）。

## 取回构建产物：别用 `curl -C -`

实测（2026-12-08，24,358,893 字节的 IPA）：

| 现象 | 真相 |
| --- | --- |
| `curl -L -C -` 报 `doesn't support byte ranges` | `api.github.com/.../artifacts/<id>/zip` 是 **302**，重定向那一跳不支持 Range |
| 直连整包下载到 22/24 MB 就停 | 长连接被掐；断开后不能续传，只能整包重来 |
| Azure Blob 直链 | **支持 Range**（`Accept-Ranges: bytes`） |

正确做法：`scripts/fetch_artifact.sh <run_id> <artifact_name> <输出文件>`
先取重定向后的 blob 直链，再按 1 MB 分块 Range 取，每块校验 `206` + 字节数，
SAS 过期（403）就重新取直链。实测拼出来 `unzip -t` 无错误。

顺带一条：没必要用公共代理。实测 190 个 HTTP + 202 个 SOCKS5 免费代理，
只有 3 个能连 api.github.com，且没有一个能连 Azure Blob 主机；
而分块 Range 直连一次就跑通了 —— 少一层第三方看到你的签名直链。

## 更省事的路：直接下 Release 附件

CI 现在每次构建都会把 IPA 挂到 Release（tag `build-<run_number>`，latest）。

```
gh release list --repo neo-trixs/neox --limit 1
gh release download build-177 --repo neo-trixs/neox --pattern "*.ipa" -D ~/Downloads
```

为什么优先用这条：release asset 的服务端支持 Range（实测 `206` + `accept-ranges: bytes`），
弱网断了能续传；artifact 的下载地址是 302，重定向那一跳不支持 Range，只能整包重来。

实测（24,446,358 字节，本机 ~35KB/s）：Release 分块续传约 12 分钟拿完，一次成功。

## 一条命令（不用再手敲分块循环）

```
python3 scripts/fetch_ipa.py                 # 最新 Release → ~/Downloads，验过才落地
python3 scripts/fetch_ipa.py --tag build-193  # 指定构建
python3 scripts/fetch_ipa.py --check-only x.ipa  # 只验本地包
```

它把这条链路上我重复犯过的三个错都堵死了：

| 曾经的做法 | 结果 | 现在的规矩 |
| --- | --- | --- |
| `curl -C -` 直连 | 服务端忽略 Range 时也 append ⇒ 26MB 变 28MB | 只认 `206` + `Content-Range` 对得上，回 200 就从 0 重写 |
| 手敲分块脚本、两次一起跑 | 两个进程往同一文件 append ⇒ 同样超大 | 单进程单写者 `.part`，按盘上真实长度续传 |
| 「日志写了完成」就当完成 | `unzip -t` 才报错，人已经在等装 | 出口只有一条：`unzip -t` + `check_ipa.py` 都过才 rename |

落地路径与退出码是确定的：验不过时**不会**留下正式文件（只有 `.part`），
下一次跑自动续上。这四种形态由 `scripts/test_fetch_ipa.py`（CI 静态门）守着。
