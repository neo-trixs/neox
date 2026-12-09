//
//  DYDiscoverScreen.swift
//  「发现」标签：媒体只是这里的一个小模块，不是整个 App 的全部。
//
//  为什么不再让视频占满首屏：这个 App 现在首先是个通讯工具（会话在第一格），
//  媒体退成「想刷的时候点进来」的东西 —— 所以它在这里是一块架子（shelf），
//  点进去才全屏刷。要刷视频：点第一张卡片或右上角「全屏」。
//

import SwiftUI

struct DYDiscoverScreen: View {
    @Environment(\.dyIMPresentation) private var presentation
    @Environment(\.colorScheme) private var scheme
    var onClose: () -> Void
    var onOpenFeed: () -> Void

    @State private var feed = DYMediaStore.load()
    @State private var kind: DYMediaKind = .video
    @State private var query = ""
    /// 点某个来源就只看它（再点一次取消）——「发现」里找内容最快的方式
    @State private var sourceFilter: String?

    /// 只列真有数据的类型：0 条的分类点进去只是一句「暂时没有」，那是死标签
    private var availableKinds: [DYMediaKind] {
        let kinds = DYMediaKind.allCases.filter {
            !feed.items(kind: $0, source: sourceFilter, query: query).isEmpty
        }
        // 全空时保留当前选中项，免得 Picker 无选项（SwiftUI 会崩）
        return kinds.isEmpty ? [kind] : kinds
    }

    private var items: [DYMediaItem] {
        Array(feed.items(kind: kind, source: sourceFilter, query: query).prefix(24))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    mediaModule
                    sourceModule
                }
                .padding(.vertical, 12)
            }
            .background(presentation.color(.listBackground))
            .navigationTitle("发现")
            .navigationBarTitleDisplayMode(.large)
            .searchable(text: $query, prompt: Text("搜标题 / 来源"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { onClose() }
                        .accessibilityIdentifier("discover.close")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        onOpenFeed()
                    } label: {
                        Label("全屏刷", systemImage: "play.rectangle.fill")
                    }
                    .accessibilityIdentifier("discover.openFeed")
                }
            }
            .accessibilityIdentifier("discover.screen")
        }
        .dyIMPresentation(scheme)
    }

    // MARK: - 媒体（小模块）

    private var mediaModule: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("媒体")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(presentation.color(.title))
                Spacer()
                Picker("类型", selection: $kind) {
                    ForEach(availableKinds) { kind in
                        Text(label(for: kind)).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: CGFloat(availableKinds.count) * 62 + 8)
                .accessibilityIdentifier("discover.kind")
            }
            .padding(.horizontal, 16)

            if items.isEmpty {
                Text("这个类型下暂时没有条目。")
                    .font(.system(size: 14))
                    .foregroundStyle(presentation.color(.subtitle))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 20)
                    .accessibilityIdentifier("discover.empty")
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(items) { item in
                            card(item)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .frame(height: 176)
            }
        }
        .accessibilityIdentifier("discover.media")
    }

    private func card(_ item: DYMediaItem) -> some View {
        Button {
            onOpenFeed()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(presentation.color(.accent).opacity(0.14))
                    // 有封面就显示真图（缩略图下采样，滚动不抖）；没有才退回图标
                    if let cover = item.cover.flatMap(URL.init(string:)) {
                        CachedAsyncImage(url: cover, thumbnailMaxPixel: 320) { image in
                            image.resizable().aspectRatio(contentMode: .fill)
                        } placeholder: {
                            Image(systemName: icon(for: item.kind))
                                .font(.system(size: 22, weight: .light))
                                .foregroundStyle(presentation.color(.accent))
                        }
                        .frame(width: 132, height: 104)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else {
                        Image(systemName: icon(for: item.kind))
                            .font(.system(size: 26, weight: .light))
                            .foregroundStyle(presentation.color(.accent))
                    }
                }
                .frame(width: 132, height: 104)
                Text(item.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(presentation.color(.title))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(sourceName(item.sourceID))
                    .font(.system(size: 11))
                    .foregroundStyle(presentation.color(.subtitle))
                    .lineLimit(1)
            }
            .frame(width: 132, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("discover.card.\(item.id)")
    }

    private func sourceName(_ id: String) -> String {
        feed.sources.first { $0.id == id }?.name ?? id
    }

    private func count(of sourceID: String) -> Int {
        feed.items.filter { $0.sourceID == sourceID }.count
    }

    private func label(for kind: DYMediaKind) -> String {
        switch kind {
        case .video: "视频"
        case .image: "图片"
        case .text: "文字"
        case .audio: "音频"
        }
    }

    private func icon(for kind: DYMediaKind) -> String {
        switch kind {
        case .video: "play.circle"
        case .image: "photo"
        case .text: "text.alignleft"
        case .audio: "waveform"
        }
    }

    // MARK: - 来源（让用户知道内容从哪来）

    private var sourceModule: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("来源")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(presentation.color(.title))
            ForEach(Array(feed.sources.prefix(8))) { source in
                Button {
                    sourceFilter = sourceFilter == source.id ? nil : source.id
                } label: {
                    HStack(spacing: 10) {
                        Circle()
                            .fill(presentation.color(.accent).opacity(sourceFilter == source.id ? 1 : 0.45))
                            .frame(width: 8, height: 8)
                        Text(source.name)
                            .font(.system(size: 15, weight: sourceFilter == source.id ? .semibold : .regular))
                            .foregroundStyle(presentation.color(.title))
                        Spacer()
                        Text("\(count(of: source.id)) 条")
                            .font(.system(size: 13))
                            .foregroundStyle(presentation.color(.subtitle))
                        if sourceFilter == source.id {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(presentation.color(.accent))
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("discover.source.\(source.id)")
            }
        }
        .padding(16)
        .background(presentation.color(.listRow), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 16)
        .accessibilityIdentifier("discover.sources")
    }
}
