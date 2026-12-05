import QuartzCore
import SwiftUI
import Combine
import WebKit
import AVFoundation
import PhotosUI
import NeoxCore


/// 当前条后面 N 条提前建好 AVPlayer 并缓冲开头几秒（不出声、不播放），滑到时页面直接接管 → 秒开。
/// 封面同时预取。窗口外的立即释放（硬解码会话有限，不能无限开）。
@MainActor
final class DYPreloader {
    /// 提前暖几条 = 设置里的缓存条数（5 条缓存就暖 5 个播放器，上限 10）；
    /// 只有过热/极热才降档省电
    static let maxPlayers = 3
    static var ahead: Int {
        min(maxPlayers, DYNetPolicy.current.preload)
    }
    /// 最近几条做「预解码首帧 + preroll」（更远的只备播放器）；但**数据一到就登记可播**，
    /// 这样「下一条没加载好就滑不动」不会变成每次都要滑两次
    /// 只给紧挨着的下一条预解码首帧（preroll 会把解码器跑起来）；再往后的只备好数据，划到前一条时自然轮到它。
    /// 以前 5 条都 preroll = 屏外同时开着好几个解码器（抖音做法：只解码可见页 + 下一页）
    static let prerollAhead = 1
    private var players: [String: AVPlayer] = [:]
    private var handedOut: Set<String> = []
    private var obs: [String: NSKeyValueObservation] = [:]
    /// 当前预热窗口里的条目（页面归还播放器时用来判断还要不要留着）
    private var window: [String: DYAweme] = [:]
    private var last: (items: [DYAweme], index: Int, localOnly: Bool)?
    #if DEBUG
    var disabled = ProcessInfo.processInfo.environment["WUWEI_DEBUG_DOUYIN_NOPRELOAD"] == "1"
    #else
    let disabled = false
    #endif

    func update(_ items: [DYAweme], current index: Int, localOnly: Bool = false) {
        guard !disabled, items.indices.contains(index) else { return }
        let th = ProcessInfo.processInfo.thermalState
        let ahead = th == .critical ? 1 : (th == .serious ? min(2, Self.ahead) : Self.ahead)
        let lo = index + 1, hi = min(items.count - 1, index + ahead)
        let window = lo <= hi ? Array(items[lo...hi]) : []
        let ids = Set(window.map(\.id))
        self.window = Dictionary(window.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        last = (items, index, localOnly)
        // 离开窗口的：释放没被领走的；已领走的只要离当前 ≥2 条就不再记账（页面已经销毁）
        for (id, p) in players where !ids.contains(id) { release(id, p) }
        let near = Set(items[max(0, index - 1)...min(items.count - 1, index + 1)].map(\.id))
        handedOut = handedOut.filter { near.contains($0) || ids.contains($0) }
        for a in window where players[a.id] == nil && !handedOut.contains(a.id) {
            guard a.images.isEmpty, let s = a.play, let url = URL(string: s) else {
                for c in a.images.prefix(4).compactMap(URL.init(string:)) { Task { _ = await ImageCache.shared.load(c) } }
                // 图文没有视频要解码，直接算「可播」，否则分页器会一直把它拦下（图文页根本划不过去）
                DYReadiness.mark(a.id)
                continue
            }
            let local = DYVideoCache.localURL(a.id)
            if localOnly, local == nil {
                DYReadiness.mark(a.id)
                continue
            }
            // 边下边播：预热的条经 ddstream 只取开头几秒（DYStreamPlan.horizon），划到才继续往后下
            let asset = local.map { AVURLAsset(url: $0) } ?? DYStream.asset(for: a, remote: url)
            let item = AVPlayerItem(asset: asset)
            // 紧挨着的下一条要「已经加载好」：不限制前向缓冲（0 = 交给系统，能把拿到的都先拿到）；
            // 再后面的留 15 秒够起播，省流量（边下边播时实际下多少由 ddstream 的允许范围决定）
            item.preferredForwardBufferDuration = index + 1 < items.count && a.id == items[index + 1].id ? 0 : 15
            let p = AVPlayer(playerItem: item)
            p.isMuted = true
            p.automaticallyWaitsToMinimizeStalling = true
            players[a.id] = p
            DDAudioPreloadPool.shared.prewarm(id: a.id, asset: asset, item: item)
            // 数据一到位就登记「可播」——分页器据此放行（这里是预热池，跟页面挂没挂载无关，
            // 所以窗口内的条目在滑到之前就已经是 ready 了）
            let nearIndex = window.firstIndex(where: { $0.id == a.id }) ?? 0
            obs[a.id] = item.observe(\.status, options: [.new]) { [weak self, weak p] it, _ in
                if it.status == .failed {
                    // 预热失败
                    let e = it.error as NSError?
                    let src = (it.asset as? AVURLAsset)?.url
                    DYLiveModel.log("DDPRELOADFAIL \(a.id.suffix(6)) local=\(src?.isFileURL ?? false) err=\(e?.domain ?? "-")/\(e?.code ?? 0) under=\((e?.userInfo[NSUnderlyingErrorKey] as? NSError).map { "\($0.domain)/\($0.code)" } ?? "-")")
                    if localOnly {
                        DYReadiness.mark(a.id)
                    } else {
                        DispatchQueue.main.async { [weak self, weak p] in
                            guard let self, let p, self.players[a.id] === p else { return }
                            self.retry(a, remote: url, wasLocal: src?.isFileURL ?? false)
                        }
                    }
                    return
                }
                guard it.status == .readyToPlay else { return }
                DYReadiness.mark(a.id)
                // 最近的几条再补一次 preroll，把首帧解码出来，滑过去就是真画面
                if nearIndex < Self.prerollAhead {
                    DispatchQueue.main.async { p?.preroll(atRate: 1) { _ in } }
                }
            }
            if let c = a.cover.flatMap(URL.init(string:)) { Task { _ = await ImageCache.shared.load(c) } }
        }
    }

    /// 页面起播时来领；领走后由页面负责释放
    func take(_ id: String) -> AVPlayer? {
        guard let p = players[id] else { return nil }
        // 失败的预热播放器不交给页面（交出去页面就拿着一个坏播放器等超时）
        if p.currentItem?.status == .failed { return nil }
        players.removeValue(forKey: id)
        obs.removeValue(forKey: id)?.invalidate()
        handedOut.insert(id)
        return p
    }

    /// 页面还没轮到播就被回收（惰性分页只留屏幕上那一两页）：把领走的播放器还回来，不销毁。
    /// 以前页面一回收播放器就跟着销毁，而这里还记着「已交给页面」不再重建 →
    /// 这条永远等不到「可播」，上滑被拦 3 次才放行（真机日志：刚启动时最常见）。
    /// 返回 false = 不收（已经不在预热窗口 / 播放器坏了），由页面自己销毁。
    func giveBack(_ id: String, _ p: AVPlayer) -> Bool {
        let wasOut = handedOut.remove(id) != nil
        guard !disabled, window[id] != nil, players[id] == nil,
              let item = p.currentItem, item.status != .failed,
              last?.localOnly != true || (item.asset as? AVURLAsset)?.url.isFileURL == true else {
            // 页面那份没了、这里也没有：窗口内的重新备一份
            if wasOut, window[id] != nil, players[id] == nil {
                DispatchQueue.main.async { [weak self] in
                    guard let self, let last = self.last, self.window[id] != nil else { return }
                    self.update(last.items, current: last.index, localOnly: last.localOnly)
                }
            }
            return false
        }
        p.pause()
        p.isMuted = true
        players[id] = p
        if item.status == .readyToPlay {
            DYReadiness.mark(id)
        } else {
            obs[id] = item.observe(\.status, options: [.new]) { [weak self, weak p] it, _ in
                if it.status == .readyToPlay { DYReadiness.mark(id) }
                else if it.status == .failed {
                    DispatchQueue.main.async { [weak self, weak p] in
                        guard let self, let p, self.players[id] === p else { return }
                        self.retryReturned(id, player: p)
                    }
                }
            }
        }
        return true
    }

    private func retryReturned(_ id: String, player: AVPlayer) {
        if last?.localOnly == true {
            DYReadiness.mark(id)
            return
        }
        guard let a = window[id], let s = a.play, let url = URL(string: s) else { return }
        retry(a, remote: url, wasLocal: (player.currentItem?.asset as? AVURLAsset)?.url.isFileURL ?? false)
    }

    func clear() {
        for (id, p) in players { release(id, p) }
        DDAudioPreloadPool.shared.clear()
        handedOut.removeAll()
        window = [:]
        last = nil
    }

    /// 预热失败只重试一次：本地文件坏了就改用在线地址，在线失败就再建一次
    private var retried: Set<String> = []
    private func retry(_ a: DYAweme, remote: URL, wasLocal: Bool) {
        guard let old = players[a.id], !retried.contains(a.id) else { return }
        retried.insert(a.id)
        release(a.id, old)
        // 重试一律直连在线地址（ddstream 出问题时的退路）
        let item = AVPlayerItem(asset: DYMedia.asset(remote))
        item.preferredForwardBufferDuration = 15
        let p = AVPlayer(playerItem: item)
        p.isMuted = true
        p.automaticallyWaitsToMinimizeStalling = true
        players[a.id] = p
        obs[a.id] = item.observe(\.status, options: [.new]) { [weak p] it, _ in
            if it.status == .failed {
                DYLiveModel.log("DDPRELOADFAIL2 \(a.id.suffix(6)) err=\((it.error as NSError?).map { "\($0.domain)/\($0.code)" } ?? "-")")
                // 两次都不行就别拦着用户了，放行给页面自己处理
                DYReadiness.mark(a.id)
                return
            }
            guard it.status == .readyToPlay else { return }
            DYReadiness.mark(a.id)
            DispatchQueue.main.async { p?.preroll(atRate: 1) { _ in } }
        }
        DYLiveModel.log("DDPRELOADRETRY \(a.id.suffix(6)) wasLocal=\(wasLocal) → 在线")
    }

    private func release(_ id: String, _ p: AVPlayer) {
        // 播放器都被释放了，就别再说它「可播」（否则分页器会放行到一条其实没准备好的）
        if !handedOut.contains(id) { DYReadiness.clear(id) }
        obs.removeValue(forKey: id)?.invalidate()
        DDAudioPreloadPool.shared.discard(id: id)
        p.pause()
        p.replaceCurrentItem(with: nil)
        players[id] = nil
    }
}

// MARK: - 推荐流
