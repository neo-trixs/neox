//
//  DYMangoTab.swift
//  DouDuo
//
//  首页「瓜果」标签（2026-12）：展示 Neo 媒体源的社媒数据，按 图 / 文 / 视频 / 音频 四分类。
//
//  数据来自 DYMediaStore（见 DYMediaSource.swift），本文件只做展示与筛选，
//  不发任何网络请求 —— 抓取与解析在 scripts/extract_guoapp_sources.mjs 里完成。
//

import SwiftUI

struct DYMangoTab: View {
    @Environment(\.horizontalSizeClass) private var hSize
    @State private var feed = DYMediaFeed()
    @State private var kind: DYMediaKind = .image
    @State private var sourceID: String?
    @State private var query = ""
    @State private var detail: DYMediaItem?
    /// Neo 大脑：标签权重来自「浏览选择 + 搜索 X」，反过来给这条融合流排序。
    /// 视图只认大脑，不直接碰 DYRecommendEngine.shared（换实现/测试塞假大脑都不动这里）。
    @Environment(\.neoBrain) private var brain
    /// 标签条选中态：本地持有，避免对 @Environment 拿到的 get-only 协议属性赋值
    @State private var selectedTopic: String?

    private var columns: [GridItem] {
        let count = hSize == .regular ? 4 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 10), count: count)
    }

    private var baseItems: [DYMediaItem] {
        feed.items(kind: kind, source: sourceID, query: query)
    }

    /// 先按 kind / 来源 / 搜索词过滤，再交给推荐引擎按兴趣排序（选中标签时只留该标签）。
    private var currentItems: [DYMediaItem] {
        brain.rank(baseItems)
    }

    private var topicTab: DYTopicTab? {
        guard let sel = brain.selectedTopic else { return nil }
        return topicTabs.first { $0.id == sel }
    }

    /// 标签条：画像里够格的标签排前面，不足时用当前源的高频标签补位（冷启动）。
    private var topicTabs: [DYTopicTab] {
        brain.tabs(seed: DYRecommendEngine.seedTags(from: feed.items))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                if !topicTabs.isEmpty {
                    DYTopicBar(tabs: topicTabs, selected: Binding(
                        get: { selectedTopic },
                        set: { selectedTopic = $0 })) { t in
                        // 显式点选 = 最强信号，直接熔进画像
                        brain.absorbPick(t.title)
                        selectedTopic = t.id
                    }
                }
                kindPicker
                if !feed.sources.isEmpty { sourcePicker }
                content
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color(.systemBackground))
        // 下拉刷新：重新读一遍 media_feed.json（Documents 覆盖优先，其次包内），
        // 换源后不用重启 App。点标题旁那个 ⟳ 也是同一条路径。
        .refreshable { reloadMedia() }
        .onAppear { if feed.items.isEmpty { feed = DYMediaStore.load() } }
        .sheet(item: $detail) { item in
            DYMediaDetail(item: item)
        }
        // 搜索 X 也是兴趣来源：提交即吸收（不打断输入，不清空列表）
        .onSubmit(of: .search) { brain.absorbSearch(query) }
        .ddOnChange(of: detail?.id) { _, _ in
            if let detail { brain.absorbBrowse(detail, completion: 0.8, liked: false) }
        }
    }

    // MARK: - 顶部

    /// 刷新媒体信息：重新读一份媒体源。
    /// 选中源在新数据里已经不存在时清掉筛选，否则列表会一直空（「刷新了反而什么都没有」）。
    private func reloadMedia() {
        let fresh = DYMediaStore.load()
        feed = fresh
        if let selected = sourceID, !fresh.sources.contains(where: { $0.id == selected }) {
            sourceID = nil
        }
        DYMangoLog.record("手动刷新：源 \(fresh.sources.count) / 条 \(fresh.items.count)")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("瓜果")
                        .font(.title2.weight(.bold))
                    Text(feed.generatedAt.map { "媒体源更新于 \($0)" } ?? "Neo 媒体源")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button { reloadMedia() } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.footnote.weight(.semibold))
                        .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("刷新媒体信息")
                .accessibilityIdentifier("mango.refresh")
                Text("\(currentItems.count)")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜标题、标签、来源", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground)))
        }
    }

    private var kindPicker: some View {
        HStack(spacing: 8) {
            ForEach(DYMediaKind.allCases) { k in
                let count = feed.items(kind: k, source: sourceID, query: query).count
                Button { kind = k } label: {
                    HStack(spacing: 4) {
                        Image(systemName: k.symbol).font(.caption)
                        Text(k.title).font(.subheadline.weight(kind == k ? .semibold : .regular))
                        Text("\(count)").font(.caption2.monospacedDigit()).opacity(0.7)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule().fill(kind == k ? Color.primary.opacity(0.9) : Color(.secondarySystemBackground))
                    )
                    .foregroundStyle(kind == k ? Color(.systemBackground) : Color.primary)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("mango.kind.\(k.rawValue)")
            }
            Spacer(minLength: 0)
        }
    }

    private var sourcePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                sourceChip(nil, title: "全部")
                ForEach(feed.sources) { s in
                    sourceChip(s.id, title: s.name)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func sourceChip(_ id: String?, title: String) -> some View {
        Button { sourceID = id } label: {
            Text(title)
                .font(.footnote)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(
                    Capsule().stroke(sourceID == id ? Color.accentColor : Color.secondary.opacity(0.35),
                                     lineWidth: sourceID == id ? 1.5 : 0.8)
                )
                .foregroundStyle(sourceID == id ? Color.accentColor : Color.secondary)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("mango.source.\(id ?? "all")")
    }

    // MARK: - 内容

    @ViewBuilder private var content: some View {
        if currentItems.isEmpty {
            emptyState
        } else if kind == .image || kind == .video {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(currentItems) { item in
                    Button { detail = item } label: { gridCell(item) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("mango.item.\(item.id)")
                }
            }
        } else {
            LazyVStack(spacing: 10) {
                ForEach(currentItems) { item in
                    Button { detail = item } label: { rowCell(item) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("mango.item.\(item.id)")
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: kind.symbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            Text(emptyTitle)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            if kind == .audio {
                Text("音频类暂无可用站源：guoapp 现有模块都只出「剧集/视频」，没有纯音频源。\n新增音频源后，运行 scripts/extract_guoapp_sources.mjs 重新生成 media_feed.json 即可出现在这里。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private var emptyTitle: String {
        if feed.items.isEmpty { return "还没有媒体源数据。\n把 media_feed.json 放进 App 的 Documents，或运行提取脚本生成后重新打包。" }
        if !query.isEmpty { return "没有匹配「\(query)」的\(kind.title)内容" }
        return "这一类还没有内容"
    }

    private func gridCell(_ item: DYMediaItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(.secondarySystemBackground))
                CachedAsyncImage(url: item.cover.flatMap(URL.init(string:)), thumbnailMaxPixel: 480) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: item.kind.symbol).foregroundStyle(.tertiary)
                }
                .clipShape(RoundedRectangle(cornerRadius: 10))

                if item.kind == .video {
                    Image(systemName: "play.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.white, .black.opacity(0.35))
                }
            }
            .aspectRatio(3.0 / 4.0, contentMode: .fit)

            Text(item.title)
                .font(.footnote.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .foregroundStyle(.primary)
            HStack(spacing: 4) {
                Text(item.sourceName).lineLimit(1)
                if let extra = item.durationText ?? item.scoreText {
                    Text("·")
                    Text(extra).lineLimit(1)
                }
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    private func rowCell(_ item: DYMediaItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color(.secondarySystemBackground))
                CachedAsyncImage(url: item.cover.flatMap(URL.init(string:)), thumbnailMaxPixel: 240) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Image(systemName: item.kind.symbol).foregroundStyle(.tertiary)
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .frame(width: 64, height: 64)

            VStack(alignment: .leading, spacing: 4) {
                Text(item.title).font(.subheadline.weight(.medium)).lineLimit(2)
                if let summary = item.summary, !summary.isEmpty {
                    Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
                HStack(spacing: 6) {
                    Text(item.sourceName)
                    if let d = item.publishDate { Text(d) }
                    if let d = item.durationText { Text(d) }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.quaternary)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemBackground).opacity(0.6)))
    }
}

/// 条目详情：图/文就地展示，视频/音频给播放入口（点开原站或播放地址）。
private struct DYMediaDetail: View {
    let item: DYMediaItem
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var playURL: URL? { item.mediaURL.flatMap(URL.init(string:)) ?? item.pageURL.flatMap(URL.init(string:)) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let cover = item.cover.flatMap(URL.init(string:)) {
                        CachedAsyncImage(url: cover) { image in
                            image.resizable().scaledToFit()
                        } placeholder: {
                            RoundedRectangle(cornerRadius: 12)
                                .fill(Color(.secondarySystemBackground))
                                .frame(height: 220)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    Text(item.title).font(.title3.weight(.semibold))

                    HStack(spacing: 8) {
                        Text(item.sourceName)
                        if let d = item.publishDate { Text(d) }
                        if let s = item.scoreText { Text("评分 \(s)") }
                        if let d = item.durationText { Text(d) }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    if let summary = item.summary, !summary.isEmpty {
                        Text(summary).font(.callout)
                    }

                    if !item.tags.isEmpty {
                        WrapTags(tags: item.tags)
                    }

                    if let url = playURL {
                        Button {
                            openURL(url)
                        } label: {
                            Label(item.kind == .audio ? "打开音频地址" : "打开原页 / 播放",
                                  systemImage: item.kind == .audio ? "waveform" : "play.fill")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(16)
            }
            .navigationTitle(item.kind.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

private struct WrapTags: View {
    let tags: [String]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 6)], alignment: .leading, spacing: 6) {
            ForEach(tags, id: \.self) { tag in
                Text(tag)
                    .font(.caption2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color(.tertiarySystemBackground)))
                    .foregroundStyle(.secondary)
            }
        }
    }
}
