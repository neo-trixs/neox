// 运行时反证：`#if NEOX_DUO_APIS` 缺 `#else` 时，SwiftUI 真的什么都不画。
//
// 为什么需要这一条（静态门 test_duo_api_fallbacks.py 只管文本形状）：
// 这类缺陷的辩护理由永远是「EmptyView 也无所谓吧」。这里用真 SwiftUI 的
// ImageRenderer 在 macOS 上离屏渲染一次，数非透明像素：
//   · 修复前的形状（body 只有 #if / modifier 把 content 包在只有 #if 的 body 里）→ 0 像素
//   · 补上 #else 兜底 → 与不套修饰器的基准一致
// 不需要 iOS SDK、不需要模拟器、不联网。CI 的 core-package 腿（macOS runner）直接跑。
//
//    swiftc -parse-as-library -o /tmp/duo-probe scripts/test_duo_api_fallback_render.swift && /tmp/duo-probe

import SwiftUI
import AppKit

// MARK: - 修复前的形状

/// 视图 body 里只有一段 #if —— 宏未定义 ⇒ EmptyView（首页根视图就是这样白掉的）
struct OldBodyOnly: View {
    var body: some View {
        #if NEOX_DUO_APIS
        Color.blue
        #endif
    }
}

/// 修饰器把 content 包在只有 #if 的 body 里 —— 宏未定义 ⇒ 被包住的 content 一起消失
struct OldContentSwallow: ViewModifier {
    func body(content: Content) -> some View {
        #if NEOX_DUO_APIS
        content
        #endif
    }
}

// MARK: - 修复后的形状

struct NewBodyOnly: View {
    var body: some View {
        #if NEOX_DUO_APIS
        Color.blue
        #else
        Color.blue
        #endif
    }
}

struct NewContentPassThrough: ViewModifier {
    func body(content: Content) -> some View {
        #if NEOX_DUO_APIS
        content
        #else
        content
        #endif
    }
}

// MARK: - 数像素

@MainActor
func nonClearPixels<V: View>(_ view: V) -> Int {
    let renderer = ImageRenderer(content: view.frame(width: 120, height: 120))
    renderer.scale = 1
    // 什么都没画时连位图都不给 ⇒ 按 0 像素算（这正是白屏）
    guard let cg = renderer.cgImage else { return 0 }
    let rep = NSBitmapImageRep(cgImage: cg)
    var count = 0
    for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.01 {
            count += 1
        }
    }
    return count
}

@main
struct DuoApiFallbackProbe {
    @MainActor
    static func main() {
        let baseline = nonClearPixels(Color.blue)
        let oldBody = nonClearPixels(OldBodyOnly())
        let oldWrapped = nonClearPixels(Color.blue.modifier(OldContentSwallow()))
        let newBody = nonClearPixels(NewBodyOnly())
        let newWrapped = nonClearPixels(Color.blue.modifier(NewContentPassThrough()))

        print("基准=\(baseline)  修复前(只有 #if)=\(oldBody)  修复前(修饰器吞 content)=\(oldWrapped)  "
              + "修复后(body)=\(newBody)  修复后(修饰器)=\(newWrapped)")

        var failures: [String] = []
        if baseline <= 1000 { failures.append("基准渲染异常（\(baseline) 像素），本机离屏渲染不可用") }
        if oldBody != 0 { failures.append("缺 #else 的 body 居然画出了 \(oldBody) 像素 —— 反证失效") }
        if oldWrapped != 0 { failures.append("缺 #else 的修饰器没有吞掉 content（\(oldWrapped) 像素）—— 反证失效") }
        if newBody != baseline { failures.append("补 #else 后 body 仍不正常：\(newBody) vs \(baseline)") }
        if newWrapped != baseline { failures.append("补 #else 后修饰器仍吞 content：\(newWrapped) vs \(baseline)") }

        if failures.isEmpty {
            print("PASS 缺 #else ⇒ 0 像素（白屏）；补 #else ⇒ 与基准一致")
            exit(0)
        }
        for f in failures { print("FAIL " + f) }
        exit(1)
    }
}
