import SwiftUI
import WebKit
import CryptoKit


struct DYChatWorkPlayer: View {
    let bridge: DouyinBridge
    let play: DYMessagePlay
    @ObservedObject var chat: DYNativeChatModel
    @StateObject private var playback: DYListPlayback
    @State private var resolved: Set<String>
    @State private var failed: Set<String> = []
    @State private var toast: String?

    init(bridge: DouyinBridge, play: DYMessagePlay, chat: DYNativeChatModel) {
        self.bridge = bridge
        self.play = play
        self.chat = chat
        _playback = StateObject(wrappedValue: DYListPlayback(items: play.items, start: play.start))
        _resolved = State(initialValue: Set(play.items.filter { $0.play != nil || !$0.images.isEmpty }.map(\.id)))
    }

    var body: some View {
        ZStack(alignment: .top) {
            DYListPlayer(bridge: bridge, title: "聊天视频", playback: playback,
                         loadOlder: { await loadOlderCards() },
                         onAuthor: { _ in }, hardStopOnDismiss: true, presentsAuthor: true)
            if let toast {
                Text(toast).font(.footnote.weight(.medium)).foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Capsule().fill(.black.opacity(0.62)))
                    .padding(.top, 60)
                    .allowsHitTesting(false)
            }
        }
        .ddOnChange(of: playback.currentID) { _, new in
            if let new { resolveAround(new) }
        }
        .onAppear { if let id = playback.currentID { resolveAround(id) } }
    }

    @MainActor private func resolveAround(_ id: String) {
        guard let i = playback.items.firstIndex(where: { $0.id == id }) else { return }
        for j in max(0, i - 1)...min(playback.items.count - 1, i + 1) {
            resolve(playback.items[j].id)
        }
    }

    @MainActor private func resolve(_ id: String) {
        guard !resolved.contains(id), !failed.contains(id) else { return }
        resolved.insert(id)
        Task {
            do {
                let item = try await bridge.awemeDetail(id)
                if let i = playback.items.firstIndex(where: { $0.id == id }) { playback.items[i] = item }
            } catch {
                resolved.remove(id)
                failed.insert(id)
                if playback.currentID == id { showToast("视频不可用") }
                DYLiveModel.log("DDMSGVIDEO resolve fail \(id): \(error.localizedDescription)")
            }
        }
    }

    @MainActor private func loadOlderCards() async -> [DYAweme] {
        let known = Set(playback.items.map(\.id))
        await chat.loadOlder()
        return chat.sharedWorkCards.filter { !known.contains($0.id) }
    }

    @MainActor private func showToast(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(for: .seconds(2))
            if toast == text { toast = nil }
        }
    }
}
