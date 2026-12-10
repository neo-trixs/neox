//
//  DYVideoLongPressPanel.swift
//  长按视频弹出的动作面板（液态玻璃）：下载 / 不感兴趣 / 分享 / 收藏。
//
//  为什么不放右侧栏：这些不是"看着就想点"的动作。常驻在画面上只会一直挡内容，
//  而长按是一个明确的"我要对这条视频做点什么"的意图 —— 这时候再给选项才不打扰。
//  外观走全站同一套 token（DYDesign），圆角/间距/字号都不在视图里写死。
//

import SwiftUI

struct DYVideoLongPressPanel: View {
    let item: DYAweme
    let collected: Bool
    let saving: Bool
    var onCollect: () -> Void
    var onSave: () -> Void
    var onShare: () -> Void
    var onDislike: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: DYDesign.Space.l) {
            HStack(spacing: DYDesign.Space.s) {
                Text(item.author.name.isEmpty ? "这条视频" : item.author.name)
                    .font(DYDesign.Font.rowTitle)
                    .lineLimit(1)
                Spacer(minLength: DYDesign.Space.s)
                Text("长按操作")
                    .font(DYDesign.Font.tiny)
                    .foregroundStyle(DYDesign.Palette.textSecondary)
            }

            // 只留两件事：下载（拿走内容）+ 不感兴趣（让它别再出现）。
            // 点赞/评论/收藏/分享是高频动作，留在右栏一眼可点；塞进长按面板反而更难找。
            HStack(spacing: DYDesign.Space.m) {
                action("下载", icon: "arrow.down.to.line", tint: DYDesign.Palette.textPrimary, id: "douyin.save", run: onSave)
                    .accessibilityIdentifier("douyin.save")
                if let onDislike {
                    action("不感兴趣", icon: "hand.thumbsdown", tint: DYDesign.Palette.danger,
                           id: "douyin.dislike", run: onDislike)
                        .accessibilityIdentifier("douyin.dislike")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(DYDesign.Space.l)
        .accessibilityIdentifier("douyin.longpress.panel")
    }

    private func action(_ title: String, icon: String, tint: Color, id: String,
                        run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: DYDesign.Space.s) {
                Image(systemName: saving && id == "douyin.save" ? "hourglass" : icon)
                    .font(.system(size: 20, weight: .regular))
                Text(title).font(DYDesign.Font.caption)
            }
            .foregroundStyle(tint)
            .frame(maxWidth: .infinity, minHeight: 68)
            .background(.ultraThinMaterial,
                        in: RoundedRectangle(cornerRadius: DYDesign.Radius.card, style: .continuous))
        }
        .buttonStyle(DYDesign.Swell())
        .disabled(saving && id == "douyin.save")
        .accessibilityIdentifier(id)
    }
}
