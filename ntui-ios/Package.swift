// swift-tools-version: 6.0
// app/ios/mobile —— neox iOS 的本地验证包。
//
// 角色分工：
//   · NtUI      ：nt-ui 的 iOS 实现（框架层，见 docs/NTUI_IOS_ARCH.md）
//   · Neox      ：应用层（屏幕装配，只消费 NtUI）
//   · NtUITests ：L1/L2 门（token 对账、气泡合并、分组、列表数学、对比度）
//
// 本机只有 CommandLineTools（无 iOS SDK / XCTest），所以这里用 macOS 目标做
// 「类型检查 + 单测」的验证腿；真机 .ipa 由 CI（Xcode）按 project.yml 构建。
// 应用代码不按平台分叉（SwiftUI 跨平台），iOS 专属部分在源码内用
// `#if canImport(UIKit)` 包起来。

import PackageDescription

let package = Package(
    name: "NeoxIOS",
    platforms: [
        .iOS(.v16),
        .macOS(.v14),
    ],
    products: [
        .library(name: "NtUI", targets: ["NtUI"]),
        .executable(name: "Neox", targets: ["Neox"]),
    ],
    targets: [
        .target(name: "NtUI", path: "NtUI/Sources/NtUI"),
        .testTarget(
            name: "NtUITests",
            dependencies: ["NtUI"],
            path: "NtUI/Tests/NtUITests",
            resources: [.copy("Fixtures")]
        ),
        .executableTarget(
            name: "Neox",
            dependencies: ["NtUI"],
            path: "Neox"
        ),
    ],
    swiftLanguageModes: [.v6]
)
