// swift-tools-version:5.9
//
//  NeoxCore —— 纯逻辑层（无 UIKit / SwiftUI / WebKit 依赖）。
//
//  为什么把它做成 SPM 包：
//   1) 它能在 **macOS 上直接 `swift test`**，不用模拟器、不用 dyld fallback。CI 实测
//      模拟器跑单测要 5min14s（含 boot 与 WebKit bug 变通），这里预计个位数秒。
//   2) 增量编译：包内改动只重编本包，不再牵动 200 个视图文件。
//   3) 一条硬边界：本包**不许** import UIKit/SwiftUI —— 想偷懒把视图逻辑塞进来会直接编不过。
//
import PackageDescription

let package = Package(
    name: "NeoxCore",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [.library(name: "NeoxCore", targets: ["NeoxCore"])],
    targets: [
        .target(name: "NeoxCore", path: "Sources/NeoxCore"),
        .testTarget(name: "NeoxCoreTests", dependencies: ["NeoxCore"], path: "Tests/NeoxCoreTests"),
    ]
)
