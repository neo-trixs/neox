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
cd DouDuo-ios16
./scripts/build_unsigned_ipa.sh                 # Release
CONFIGURATION=Debug ./scripts/build_unsigned_ipa.sh
```

- 需要 **Xcode 26 / iOS 26 SDK** 才能编出真液态玻璃；低版本 Xcode 也能编，`DDCompat` 里 iOS 26 分支已被 `#if compiler(>=6.2)` 裁掉，自动走 `ultraThinMaterial` 降级。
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

1. **iOS 26 专属符号**（`Glass` / `glassEffect` / `scrollEdgeEffectHidden` / `.glassProminent`）：只出现在 `DDCompat.swift`，已用 `#if compiler(>=6.2)` 包住；老 Xcode 上自动降级，不再因缺符号编译失败。
2. **`#available(iOS 27.1, *)` 段**（30 处，用了 `onHingeChange` / `reservedRegions` 这类新 API）：需要含这些符号的 SDK 才能编。若 CI 报 "cannot find 'onHingeChange' in scope" 一类错误，把它们按同样方式收进 `#if compiler(>=…)` 即可 —— 贴报错给我，我按批改。

## 装法

1. 取 `dist/*.ipa`（或 CI Artifacts 里的同名文件）。
2. TrollStore → 直接安装；或用爱思/全能签/一键签 自签后安装。
3. 首次启动需在「设置 → 通用 → VPN与设备管理」信任证书（自签时）。
