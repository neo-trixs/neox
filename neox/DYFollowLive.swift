import SwiftUI
import UIKit
import Combine
import AVFoundation
import NeoxCore


@MainActor
private final class DYFollowLiveList: ObservableObject {
    enum Phase: Equatable {
        case idle, loading, ready, empty, notLoggedIn, failed, decodeFailed, filtered
    }

    @Published var rooms: [DYLiveRoom] = []
    @Published private(set) var phase: Phase = .idle
    @Published var resolvingID: String?
    @Published var selectionMessage: String?
    private var token = UUID()
    private var task: Task<Void, Never>?
    private var resolveTask: Task<Void, Never>?
    private var selection = DYFollowSelection()
    private var didRetryStale = false

    func reload(_ bridge: DouyinBridge, refresh: Bool = false) {
        task?.cancel()
        resolveTask?.cancel()
        selection.cancel()
        resolvingID = selection.resolvingID
        selectionMessage = nil
        let token = UUID()
        self.token = token
        #if DEBUG
        if let mocked = Self.mocked() {
            rooms = mocked.rooms
            phase = mocked.phase
            return
        }
        #endif
        phase = .loading
        let started = ProcessInfo.processInfo.systemUptime
        task = Task {
            let result = await bridge.followLiveResult(ignoreCache: refresh)
            guard !Task.isCancelled, token == self.token else { return }
            if result.stale {
                guard !didRetryStale else {
                    rooms = []
                    phase = .failed
                    return
                }
                didRetryStale = true
                reload(bridge)
                return
            }
            didRetryStale = false
            switch result.kind {
            case .rooms where !result.items.isEmpty:
                rooms = result.items
                phase = .ready
            case .nobodyLive:
                rooms = []
                phase = .empty
            case .notLoggedIn:
                rooms = []
                phase = .notLoggedIn
            case .filtered:
                rooms = []
                phase = .filtered
            case .requestFailed:
                rooms = []
                phase = .failed
            case .rooms, .decodeFailed, .unexpectedShape:
                rooms = []
                phase = .decodeFailed
            }
            let elapsed = String(format: "%.3f", ProcessInfo.processInfo.systemUptime - started)
            DYLiveModel.log("DDFOLLOWLIST phase=\(self.phase) n=\(self.rooms.count) elapsed=\(elapsed) cache=\(result.fromCache ? 1 : 0) listRequests=\(result.fromCache ? 0 : 1) detailRequests=0")
        }
    }

    func pick(_ room: DYLiveRoom, bridge: DouyinBridge, open: @escaping (DYLiveRoom) -> Void) {
        resolveTask?.cancel()
        selectionMessage = nil
        let ticket = selection.begin(roomID: room.id, webRid: room.webRid, hasStream: !room.liveStreams.isEmpty)
        resolvingID = selection.resolvingID
        guard room.liveStreams.isEmpty else {
            guard selection.isCurrent(roomID: room.id, token: ticket) else { return }
            DYLiveModel.log("DDFOLLOWPLAY outcome=ready reused=1 detailRequests=0 elapsed=0.000")
            open(room)
            return
        }
        guard !room.webRid.isEmpty else {
            selectionMessage = DYFollowSelectionFailure.unavailable.message
            return
        }
        selection.startResolving(roomID: room.id)
        resolvingID = selection.resolvingID
        let started = ProcessInfo.processInfo.systemUptime
        resolveTask = Task {
            let result = await bridge.resolveFollowRoom(webRid: room.webRid)
            guard selection.complete(roomID: room.id, token: ticket) else { return }
            resolvingID = selection.resolvingID
            guard !Task.isCancelled else { return }
            let elapsed = String(format: "%.3f", ProcessInfo.processInfo.systemUptime - started)
            if result.stale { return }
            if result.kind == .notLoggedIn {
                DYLiveModel.log("DDFOLLOWPLAY outcome=notLoggedIn reused=0 detailRequests=1 elapsed=\(elapsed)")
                rooms = []
                phase = .notLoggedIn
                return
            }
            if result.kind == .rooms, let resolved = result.items.first, !resolved.liveStreams.isEmpty {
                DYLiveModel.log("DDFOLLOWPLAY outcome=ready reused=0 detailRequests=1 elapsed=\(elapsed)")
                open(DYLiveRoom(playback: resolved, fallback: room))
                return
            }
            let failure = DYFollowSelectionFailure.from(kind: result.kind, hasPlayableRoom: false) ?? .unavailable
            DYLiveModel.log("DDFOLLOWPLAY outcome=\(failure) reused=0 detailRequests=1 elapsed=\(elapsed)")
            selectionMessage = failure.message
        }
    }

    func cancel() {
        task?.cancel()
        resolveTask?.cancel()
        selection.cancel()
        token = UUID()
        resolvingID = selection.resolvingID
    }

    #if DEBUG
    private static func mocked() -> (phase: Phase, rooms: [DYLiveRoom])? {
        switch ProcessInfo.processInfo.environment["DOUDUO_FOLLOWMOCK"] {
        case "rooms": return (.ready, DYLiveRoom.debugFollowed())
        case "empty": return (.empty, [])
        case "login": return (.notLoggedIn, [])
        case "failed": return (.failed, [])
        case "decode": return (.decodeFailed, [])
        case "filtered": return (.filtered, [])
        default: return nil
        }
    }
    #endif
}

// MARK: - follow-live-sheet-layout
enum DYFollowLiveSheetLayout {
    static let minimumTap: CGFloat = 44
    static let ringWidth: CGFloat = 2
    static let expandedContentWidth: CGFloat = 520
    static let navigationChrome: CGFloat = 64
    static let bottomAllowance: CGFloat = 36
    static let messageHeight: CGFloat = 44

    static func avatarSide(regularWidth: Bool) -> CGFloat { regularWidth ? 64 : 56 }
    static func rowSpacing(regularWidth: Bool) -> CGFloat { regularWidth ? 12 : 6 }
    static func rowVerticalPadding(regularWidth: Bool) -> CGFloat { regularWidth ? 8 : 6 }
    static let listVerticalPadding: CGFloat = 8
    static func maximumSheetHeight(regularWidth: Bool) -> CGFloat { regularWidth ? 640 : 520 }

    static func contentMaxWidth(regularWidth: Bool) -> CGFloat {
        regularWidth ? expandedContentWidth : .infinity
    }

    static func rowHeight(regularWidth: Bool) -> CGFloat {
        let avatar = avatarSide(regularWidth: regularWidth) + ringWidth * 2
        let padded = avatar + rowVerticalPadding(regularWidth: regularWidth) * 2
        return max(padded, minimumTap)
    }

    /// 按行数估算 sheet 高度，并限制在一屏可放下的上限内。人少时不拉高，人多时只让列表滚动。
    static func sheetHeight(rowCount: Int, regularWidth: Bool, showsMessage: Bool) -> CGFloat {
        let maximum = maximumSheetHeight(regularWidth: regularWidth)
        let message = showsMessage ? messageHeight : 0
        guard rowCount > 0 else {
            return min(navigationChrome + bottomAllowance + 168 + message, maximum)
        }
        let spacing = rowSpacing(regularWidth: regularWidth)
        let rows = CGFloat(rowCount) * rowHeight(regularWidth: regularWidth)
        let gaps = CGFloat(rowCount - 1) * spacing
        let raw = navigationChrome + bottomAllowance + message + rows + gaps + listVerticalPadding * 2
        return min(max(raw, navigationChrome + minimumTap), maximum)
    }
}
// MARK: - follow-live-sheet-layout-end

struct DYFollowLiveSheet: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var hSize
    @ObservedObject var bridge: DouyinBridge
    let onPick: (DYLiveRoom) -> Void
    let onLogin: () -> Void
    @StateObject private var model = DYFollowLiveList()
    @State private var foldActive = false
    private var foreground: Color { Color.primary }
    private var secondary: Color { Color.secondary }
    private var regularWidth: Bool { hSize == .regular && !foldActive }
    private var sheetDetent: CGFloat {
        DYFollowLiveSheetLayout.sheetHeight(
            rowCount: model.phase == .ready ? model.rooms.count : 0,
            regularWidth: regularWidth,
            showsMessage: model.selectionMessage != nil)
    }

    var body: some View {
        NavigationStack {
            Group {
                switch model.phase {
                case .idle, .loading:
                    ProgressView("加载我的关注…").tint(foreground)
                case .ready:
                    VStack(alignment: .leading, spacing: 0) {
                        if let message = model.selectionMessage {
                            Text(message)
                                .font(.footnote)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 24)
                                .padding(.top, 8)
                                .accessibilityIdentifier("live.follow.selection")
                        }
                        list
                    }
                case .empty:
                    notice("关注的人现在没有在直播", id: "live.follow.empty", action: "刷新") { model.reload(bridge, refresh: true) }
                case .notLoggedIn:
                    notice("抖音未登录，登录后才能看到关注的直播", id: "live.follow.login", action: "网页版 / 登录", actionID: "live.follow.login.button", onLogin)
                case .failed:
                    notice("我的关注加载失败", id: "live.follow.failed", action: "重试") { model.reload(bridge, refresh: true) }
                case .decodeFailed:
                    notice("直播数据无法解析", id: "live.follow.decode", action: "重试") { model.reload(bridge, refresh: true) }
                case .filtered:
                    notice("关注的人正在直播，但暂时没有可播放的线路", id: "live.follow.filtered", action: "重试") { model.reload(bridge, refresh: true) }
                }
            }
            .frame(maxWidth: DYFollowLiveSheetLayout.contentMaxWidth(regularWidth: regularWidth), maxHeight: .infinity, alignment: .top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .foregroundStyle(foreground)
            .navigationTitle("我的关注")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("刷新") { model.reload(bridge, refresh: true) }
                        .disabled(model.phase == .loading)
                        .accessibilityIdentifier("live.follow.refresh")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("live.follow.close")
                }
            }
        }
        .background {
            DYFollowFoldReader { foldActive = $0 }
        }
        .background(Color.ddBackground.ignoresSafeArea())
        .presentationDetents([.height(sheetDetent)])
        .ddPresentationBackground(Color.ddBackground)
        .presentationDragIndicator(.visible)

        .task { model.reload(bridge) }
        .ddOnChange(of: bridge.followSession) { _, _ in
            model.rooms = []
            model.reload(bridge)
        }
        .onDisappear { model.cancel() }
    }

    @Environment(\.dismiss) private var dismiss

    private var list: some View {
        let side = DYFollowLiveSheetLayout.avatarSide(regularWidth: regularWidth)
        return ScrollView {
            LazyVStack(spacing: DYFollowLiveSheetLayout.rowSpacing(regularWidth: regularWidth)) {
                ForEach(model.rooms) { room in
                    Button { model.pick(room, bridge: bridge, open: onPick) } label: {
                        HStack(spacing: 12) {
                            liveAvatar(room, side: side)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(room.owner.isEmpty ? "未命名主播" : room.owner)
                                    .font(.body.weight(.semibold))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                HStack(spacing: 8) {
                                    Text("直播中")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(Color.primary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(theme.status.danger.color(for: scheme)))
                                    if !room.viewers.isEmpty {
                                        Text("\(room.viewers) 在看")
                                            .font(.subheadline)
                                            .foregroundStyle(secondary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            Spacer(minLength: 8)
                            if model.resolvingID == room.id {
                                ProgressView().controlSize(.small).tint(foreground)
                            } else {
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(secondary.opacity(0.75))
                                    .accessibilityHidden(true)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, DYFollowLiveSheetLayout.rowVerticalPadding(regularWidth: regularWidth))
                        .frame(maxWidth: .infinity, minHeight: DYFollowLiveSheetLayout.minimumTap, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("live.follow.room.\(room.id)")
                    .accessibilityLabel(rowLabel(room))
                }
            }
            .padding(.vertical, DYFollowLiveSheetLayout.listVerticalPadding)
        }
        .ddScrollBounceBehavior(.basedOnSize)
        .accessibilityIdentifier("live.follow.list")
    }

    private func rowLabel(_ room: DYLiveRoom) -> String {
        let name = room.owner.isEmpty ? "未命名主播" : room.owner
        if room.viewers.isEmpty { return "\(name)，直播中" }
        return "\(name)，直播中，\(room.viewers) 在看"
    }

    private func liveAvatar(_ room: DYLiveRoom, side: CGFloat) -> some View {
        CachedAsyncImage(url: room.avatar.flatMap(URL.init(string:))) { $0.resizable().scaledToFill() }
            placeholder: { theme.media.chromeFill.color(for: scheme) }
            .frame(width: side, height: side)
            .clipShape(Circle())
            .padding(DYFollowLiveSheetLayout.ringWidth)
            .overlay(Circle().stroke(theme.status.danger.color(for: scheme), lineWidth: DYFollowLiveSheetLayout.ringWidth))
    }

    private func notice(_ text: String, id: String, action: String, actionID: String? = nil, _ run: @escaping () -> Void) -> some View {
        VStack(spacing: 16) {
            Text(text).font(.footnote).multilineTextAlignment(.center).accessibilityIdentifier(id)
            Button(action, action: run)
                .buttonStyle(.bordered)
                .accessibilityIdentifier(actionID ?? "\(id).action")
        }
        .padding(24)
    }
}

private struct DYFollowFoldReader: View {
    var onChange: (Bool) -> Void

    var body: some View {
        GeometryReader { geo in
            let active = DYDuoMetrics.foldIsActive(geo)
            Color.clear
                .onAppear { onChange(active) }
                .ddOnChange(of: active) { _, value in onChange(value) }
        }
        .allowsHitTesting(false)
    }
}
