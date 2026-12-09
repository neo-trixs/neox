//
//  DYMediaPlayerViews.swift
//  两个形态共用一份状态（DYMediaPlayerStore）：底部迷你条（收起）+ 大面板（展开）。
//  行为照音乐播放器：迷你条一直在，点它展开；展开后能拖进度、关掉整条。
//

import SwiftUI

/// 收起态：一条贴在底部的迷你条（封面 / 标题 / 播放暂停 / 关闭）
struct DYMiniPlayerBar: View {
    @ObservedObject private var store = DYMediaPlayerStore.shared
    @Environment(\.dyIMPresentation) private var presentation

    var body: some View {
        if let item = store.item {
            HStack(spacing: 10) {
                cover(44)
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(item.sourceName).font(.system(size: 11))
                        .foregroundStyle(presentation.color(.subtitle)).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button {
                    store.toggle()
                } label: {
                    Image(systemName: store.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("player.toggle")
                Button {
                    store.stop()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 32, height: 36)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("player.close")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: DYDesign.Radius.card, style: .continuous))
            .padding(.horizontal, 12)
            .contentShape(Rectangle())
            .onTapGesture { store.expanded = true }
            .accessibilityIdentifier("player.mini")
        }
    }

    @ViewBuilder
    private func cover(_ side: CGFloat) -> some View {
        if let url = store.coverURL {
            CachedAsyncImage(url: url) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                RoundedRectangle(cornerRadius: DYDesign.Radius.small).fill(.quaternary)
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: DYDesign.Radius.small, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: DYDesign.Radius.small)
                .fill(.quaternary)
                .frame(width: side, height: side)
                .overlay(Image(systemName: "waveform").font(.system(size: 16)))
        }
    }
}

/// 展开态：大封面 + 进度 + 控制在底部（和音乐 App 一样的层级）
struct DYMediaPlayerPanel: View {
    @ObservedObject private var store = DYMediaPlayerStore.shared
    @Environment(\.dyIMPresentation) private var presentation
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 18) {
            Capsule().fill(.secondary.opacity(0.4))
                .frame(width: 36, height: 4).padding(.top, 8)

            if let url = store.coverURL {
                CachedAsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    RoundedRectangle(cornerRadius: DYDesign.Radius.panel).fill(.quaternary)
                }
                .frame(maxWidth: .infinity)
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: DYDesign.Radius.panel, style: .continuous))
                .padding(.horizontal, 24)
            } else {
                RoundedRectangle(cornerRadius: DYDesign.Radius.panel).fill(.quaternary)
                    .aspectRatio(1, contentMode: .fit)
                    .overlay(Image(systemName: "waveform").font(.system(size: 48)))
                    .padding(.horizontal, 24)
            }

            VStack(spacing: 4) {
                Text(store.title).font(.system(size: 19, weight: .semibold)).lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(store.subtitle).font(.system(size: 13))
                    .foregroundStyle(presentation.color(.subtitle))
            }
            .padding(.horizontal, 24)

            VStack(spacing: 6) {
                Slider(value: Binding(get: { store.progress },
                                      set: { store.seek(to: $0) }),
                       in: 0 ... max(store.duration, 1))
                    .tint(presentation.color(.accent))
                    .accessibilityIdentifier("player.seek")
                HStack {
                    Text(clock(store.progress))
                    Spacer()
                    Text(clock(max(store.duration, 0)))
                }
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(presentation.color(.subtitle))
            }
            .padding(.horizontal, 24)

            HStack(spacing: 36) {
                Button { store.seek(to: store.progress - 15) } label: {
                    Image(systemName: "gobackward.15").font(.system(size: 26))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("player.back15")
                Button { store.toggle() } label: {
                    Image(systemName: store.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 62))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("player.bigtoggle")
                Button { store.seek(to: store.progress + 15) } label: {
                    Image(systemName: "goforward.15").font(.system(size: 26))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("player.fwd15")
            }
            .padding(.bottom, 12)

            if let failed = store.failed {
                Text(failed).font(.system(size: 12)).foregroundStyle(.orange)
                    .padding(.bottom, 8)
            }
            Spacer(minLength: 0)
        }
        .background(presentation.color(.listBackground))
        .accessibilityIdentifier("player.panel")
        .onDisappear { }
    }

    private func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
