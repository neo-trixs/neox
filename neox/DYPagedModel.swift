import SwiftUI
import Combine
import AVFoundation
import Photos


@MainActor
final class DYPagedModel: ObservableObject {
    typealias PagePayload = (items: [DYAweme], cursor: String, hasMore: Bool)
    @Published var items: [DYAweme] = []
    @Published var loading = false
    @Published var error: String?
    @Published var hasMore = true
    private(set) var hasLoadedFirstPage = false
    private var cursor = "0"
    private let fetch: (String) async throws -> PagePayload
    private let reconcile: ((_ reqCursor: String, _ server: PagePayload, _ existing: PagePayload, _ explicit: Bool) -> PagePayload)?

    init(
        fetch: @escaping (String) async throws -> PagePayload,
        reconcile: ((_ reqCursor: String, _ server: PagePayload, _ existing: PagePayload, _ explicit: Bool) -> PagePayload)? = nil
    ) {
        self.fetch = fetch
        self.reconcile = reconcile
    }

    func reset() { items = []; cursor = "0"; hasMore = true; error = nil; hasLoadedFirstPage = false }

    /// 下拉刷新：重新拉第一页。拉到了才替换（旧内容先留着，失败也不清空页面）
    func refresh(explicit: Bool = true) async {
        while loading { try? await Task.sleep(for: .milliseconds(100)) }
        loading = true
        defer { loading = false }
        do {
            let r = try await fetch("0")
            let playable = r.items.filter { $0.play != nil || !$0.images.isEmpty }
            let serverHasMore = r.hasMore && !r.items.isEmpty && r.cursor != "0"
            hasLoadedFirstPage = true
            if let reconcile {
                let next = reconcile("0", (playable, r.cursor, serverHasMore), (items, cursor, hasMore), explicit)
                items = next.items
                cursor = next.cursor
                hasMore = next.hasMore
            } else {
                items = playable
                hasMore = serverHasMore
                cursor = r.cursor
            }
            error = nil
        } catch {
            if items.isEmpty { self.error = error.localizedDescription }
            DYLiveModel.log("DDMINE refresh err " + error.localizedDescription)
        }
    }

    @discardableResult
    func loadMore() async -> [DYAweme] {
        guard !loading, hasMore else { return [] }
        let reqCursor = cursor
        loading = true
        defer { loading = false }
        do {
            let r = try await fetch(reqCursor)
            let playable = r.items.filter { $0.play != nil || !$0.images.isEmpty }
            let serverHasMore = r.hasMore && !r.items.isEmpty && r.cursor != reqCursor
            if reqCursor == "0", !hasLoadedFirstPage, let reconcile {
                hasLoadedFirstPage = true
                let next = reconcile("0", (playable, r.cursor, serverHasMore), (items, cursor, hasMore), false)
                items = next.items
                cursor = next.cursor
                hasMore = next.hasMore
                error = nil
                return next.items
            }
            if reqCursor == "0" { hasLoadedFirstPage = true }
            let seen = Set(items.map(\.id))
            let candidates = reconcile?(reqCursor, (playable, r.cursor, serverHasMore), (items, cursor, hasMore), false).items ?? playable
            let fresh = candidates.filter { !seen.contains($0.id) }
            items.append(contentsOf: fresh)
            hasMore = serverHasMore
            cursor = r.cursor
            error = nil
            return fresh
        } catch {
            self.error = error.localizedDescription
            hasMore = false
            return []
        }
    }
}

@MainActor
struct DYListTarget: Identifiable {
    let id = UUID()
    let title: String
    let model: DYPagedModel?
    let playback: DYListPlayback

    init(title: String, items: [DYAweme], start: Int, model: DYPagedModel?) {
        self.title = title
        self.model = model
        playback = DYListPlayback(items: items, start: start)
    }
}

// MARK: - 搜索

/// DYPagedModel 需要 bridge 才能建，StateObject 包一层延迟创建
@MainActor
final class DYPagedModelHolder: ObservableObject {
    private var m: DYPagedModel?
    private var sub: Any?
    func model(_ b: DouyinBridge) -> DYPagedModel {
        if let m { return m }
        let n = DYPagedModel { cur in try await b.followFeed(cursor: cur) }
        sub = n.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        m = n
        return n
    }

    func resetModel() {
        sub = nil
        m = nil
        objectWillChange.send()
    }
}
