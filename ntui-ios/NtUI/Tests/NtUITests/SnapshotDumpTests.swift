// SnapshotDump —— 像素级自查（不只是「能编译」）。
//
// 本机没有 iOS 模拟器，但 macOS 上有 SwiftUI 的 ImageRenderer：把同一套
// NtUI 视图（与 iOS 完全同一份源码）离屏渲染成 PNG，用来肉眼/视觉模型核对
// 形状（尾巴、合并圆角）、层级（hairline、投影）、配色（亮/暗两档）。
//
// 输出位置：.build/snapshots/*.png（构建目录，不入库）。
// 渲染失败不静默：写文件失败即测试红。

import SwiftUI
import Testing
@testable import NtUI

@Suite("Snapshot dump")
@MainActor
struct SnapshotDumpTests {
    struct Gallery: View {
        let theme: NtTheme

        var body: some View {
            VStack(alignment: .leading, spacing: 0) {
                NtDaySeparator("今天")
                    .frame(maxWidth: .infinity)

                // 对方三条（合并圆角 + 只末条带尾巴）
                bubble("它是这样合并的：", incoming: true, neighbors: .first)
                bubble("中间条用辅助圆角 8", incoming: true, neighbors: .middle)
                bubble("末条才画尾巴。", incoming: true, neighbors: .last)

                // 自己两条
                bubble("明白，尾巴只在组末条。", incoming: false, neighbors: .first)
                bubble("那时间戳呢？", incoming: false, neighbors: .last)

                // 回复引用 + 发送失败态
                NtBubble(
                    message: NtChatMessage(
                        id: "r", authorId: "u", authorName: "nt-ui", isOutgoing: false,
                        text: "用 tabular-nums，数字宽度不抖。",
                        date: Date(), replyTo: NtReplyPreviewModel(author: "我", snippet: "那时间戳呢？")
                    ),
                    corners: .canonical(theme: theme),
                    containerWidth: 340
                )
                NtBubble(
                    message: NtChatMessage(
                        id: "f", authorId: "me", authorName: "我", isOutgoing: true,
                        text: "这条没发出去", date: Date(), delivery: .failed
                    ),
                    corners: .canonical(theme: theme),
                    containerWidth: 340
                )

                // 图片消息（占位色 + caption + 图上时间戳）
                NtMediaBubble(
                    message: NtChatMessage(
                        id: "p", authorId: "u", authorName: "nt-ui", isOutgoing: false,
                        text: "", date: Date(), photo: NtPhotoPayload(
                            aspectRatio: 4.0 / 3.0,
                            placeholder: NtRGBA.token("#2A3B4D"),
                            accessibilityDescription: "示意图",
                            caption: "图片与文字共用同一套圆角与尾巴规则。"
                        )
                    ),
                    photo: NtPhotoPayload(
                        aspectRatio: 4.0 / 3.0,
                        placeholder: NtRGBA.token("#2A3B4D"),
                        accessibilityDescription: "示意图",
                        caption: "图片与文字共用同一套圆角与尾巴规则。"
                    ),
                    corners: .canonical(theme: theme),
                    containerWidth: 340
                )

                // 列表行 / 角标 / 按钮
                NtCell(
                    title: "nt-ui 框架",
                    subtitle: "合并圆角改完了，尾巴只留组末条",
                    timeText: "10:24",
                    avatar: NtAvatar(initials: "NT", seed: "ntui", presence: .online),
                    badge: 2,
                    isUnread: true,
                    isPinned: true
                )

                HStack(spacing: 8) {
                    NtButton("主行动", variant: .primary) {}
                    NtButton("次级", variant: .secondary) {}
                    NtButton("危险", variant: .danger) {}
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                HStack(spacing: 8) {
                    NtButton("三级", variant: .tertiary) {}
                    NtButton("幽灵", variant: .ghost) {}
                    NtButton("文本 →", variant: .text) {}
                }
                .padding(.horizontal, 16)
            }
            .padding(.vertical, 8)
            .frame(width: 390, height: 780, alignment: .top)
            .background(theme.chat.canvas.color)
            .ntTheme(theme)
        }

        private func bubble(_ text: String, incoming: Bool, neighbors: NtBubbleNeighbors) -> some View {
            NtBubble(
                message: NtChatMessage(
                    id: text, authorId: incoming ? "u" : "me", authorName: incoming ? "nt-ui" : "我",
                    isOutgoing: !incoming, text: text, date: Date(), delivery: .read
                ),
                neighbors: neighbors,
                corners: .canonical(theme: theme),
                containerWidth: 340
            )
        }
    }

    @Test("渲染亮/暗两档画廊 PNG")
    func dumpGallery() throws {
        let dir = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent(".build/snapshots", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        for (name, theme) in [("gallery-light", NtTheme.light), ("gallery-dark", NtTheme.dark)] {
            let renderer = ImageRenderer(content: Gallery(theme: theme))
            renderer.scale = 2
            #if os(macOS)
            guard let image = renderer.nsImage else {
                Issue.record("ImageRenderer 未产出图像（\(name)）")
                return
            }
            guard
                let tiff = image.tiffRepresentation,
                let rep = NSBitmapImageRep(data: tiff),
                let png = rep.representation(using: .png, properties: [:])
            else {
                Issue.record("PNG 编码失败（\(name)）")
                return
            }
            let url = dir.appendingPathComponent("\(name).png")
            try png.write(to: url)
            print("snapshot:", url.path)
            #endif
        }
    }
}
