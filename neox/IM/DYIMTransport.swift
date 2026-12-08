//
//  DYIMTransport.swift
//  无中心服务器的传输层：局域网直连优先，自建中继兜底。
//
//  三条硬规矩（判据 scripts/test_im_network.py 会盯）：
//  1. 代码里不许出现「我们的服务器」——中继地址只能来自用户配置。
//  2. 载荷一律先加密再出门（AES-GCM + HKDF 从房间口令派生密钥），中继只看得到密文。
//  3. 传输是可插拔的：路由按「局域网在就局域网，不在才中继」选择，两个实现都实现同一个协议。
//
//  与 Telegram 的差别：官方是「客户端 ↔ 自己的数据中心」；这里是「客户端 ↔ 客户端」，
//  所以信封要自带发送者与序号（没有服务器帮着排序），密钥也由用户自己约定。
//

import Foundation
import Network

// MARK: - 传输协议

enum DYIMTransportState: Equatable {
    case idle, connecting, ready, failed(String)
}

protocol DYIMTransport: AnyObject {
    var name: String { get }
    var state: DYIMTransportState { get }
    /// 收到一条信封（已解密前）
    var onEnvelope: ((DYIMEnvelope) -> Void)? { get set }
    func start()
    func stop()
    func send(_ envelope: DYIMEnvelope)
}

// MARK: - 局域网直连（Bonjour，不经过任何服务器）

/// 同 Wi-Fi 下直接连：`_neoxim._tcp` 用 Bonjour 发现，谁先发现谁当服务端。
/// 没有 DHT、没有 STUN、没有中心节点 —— 只在同一广播域内工作，这是刻意的取舍：
/// 宁可「同一网络下能聊」，也不要「必须经过我们的服务器才能聊」。
final class DYIMLANTransport: NSObject, DYIMTransport {
    let name = "局域网直连"
    private(set) var state: DYIMTransportState = .idle { didSet { onState?(state) } }
    var onEnvelope: ((DYIMEnvelope) -> Void)?
    var onState: ((DYIMTransportState) -> Void)?

    private let serviceType = "_neoxim._tcp"
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var connections: [NWConnection] = []
    private let queue = DispatchQueue(label: "neox.im.lan")

    func start() {
        guard case .idle = state else { return }
        state = .connecting
        // 一边当服务端（别人连我），一边当客户端（我去连别人）
        if let listener = try? NWListener(using: .tcp) {
            listener.service = NWListener.Service(name: Host.current().localizedName ?? "neox", type: serviceType)
            listener.newConnectionHandler = { [weak self] connection in
                self?.adopt(connection)
            }
            listener.stateUpdateHandler = { [weak self] listenerState in
                if case .ready = listenerState { self?.markReady() }
            }
            listener.start(queue: queue)
            self.listener = listener
        }
        let browser = NWBrowser(for: .bonjour(type: serviceType, domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self, self.connections.count < 4 else { return }
            for result in results.prefix(4) {
                let connection = NWConnection(to: result.endpoint, using: .tcp)
                self.adopt(connection)
            }
        }
        browser.start(queue: queue)
        self.browser = browser
    }

    private func adopt(_ connection: NWConnection) {
        // 同一对端可能被双方各连一次，重复连接不致命：多一条回声路径而已，按 sender 去重
        connection.stateUpdateHandler = { [weak self] connectionState in
            if case .ready = connectionState { self?.markReady(); self?.receive(on: connection) }
        }
        connection.start(queue: queue)
        connections.append(connection)
    }

    private func markReady() {
        if state != .ready { state = .ready }
    }

    private func receive(on connection: NWConnection) {
        frame(connection)
    }

    /// 4 字节大端长度 + JSON：TCP 是字节流，没有边界就必须自己框
    private func frame(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] head, _, _, error in
            guard let self, let head, head.count == 4, error == nil else { return }
            let length = head.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
            guard length > 0, length < 1 << 20 else { return }
            connection.receive(minimumIncompleteLength: Int(length), maximumLength: Int(length)) { body, _, _, error in
                defer { self.frame(connection) }
                guard let body, body.count == Int(length), error == nil else { return }
                if let envelope = try? JSONDecoder().decode(DYIMEnvelope.self, from: body) {
                    self.onEnvelope?(envelope)
                }
            }
        }
    }

    func send(_ envelope: DYIMEnvelope) {
        guard let payload = try? JSONEncoder().encode(envelope) else { return }
        var framed = Data()
        var length = UInt32(payload.count).bigEndian
        withUnsafeBytes(of: &length) { framed.append(contentsOf: $0) }
        framed.append(payload)
        for connection in connections { connection.send(content: framed, completion: .idempotent) }
    }

    func stop() {
        listener?.cancel(); browser?.cancel()
        connections.forEach { $0.cancel() }
        listener = nil; browser = nil; connections = []
        state = .idle
    }
}

// MARK: - 自建中继（地址由用户填，代码里没有「默认服务器」）

/// 中继只是一个转发管道：它看到 chatID/sender/密文，看不到正文。
/// 你可以部署在任意 VPS、树莓派、家里路由器上 —— 我们不提供，也不需要一个。
final class DYIMRelayTransport: NSObject, DYIMTransport {
    let name = "自建中继"
    private(set) var state: DYIMTransportState = .idle { didSet { onState?(state) } }
    var onEnvelope: ((DYIMEnvelope) -> Void)?
    var onState: ((DYIMTransportState) -> Void)?

    private let url: URL
    private var task: URLSessionWebSocketTask?

    init(url: URL) { self.url = url }

    func start() {
        state = .connecting
        let task = URLSession.shared.webSocketTask(with: url)
        self.task = task
        task.resume()
        receive()
        // WebSocket 没有「已连接」回调，第一条 ping 成功就算通了
        task.sendPing { [weak self] error in
            DispatchQueue.main.async {
                self?.state = error == nil ? .ready : .failed(error?.localizedDescription ?? "中继连不上")
            }
        }
    }

    private func receive() {
        task?.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                let data: Data?
                switch message {
                case .data(let d): data = d
                case .string(let s): data = Data(s.utf8)
                @unknown default: data = nil
                }
                if let data, let envelope = try? JSONDecoder().decode(DYIMEnvelope.self, from: data) {
                    DispatchQueue.main.async { self.onEnvelope?(envelope) }
                }
                self.receive()
            case .failure(let error):
                DispatchQueue.main.async { self.state = .failed(error.localizedDescription) }
            }
        }
    }

    func send(_ envelope: DYIMEnvelope) {
        guard let data = try? JSONEncoder().encode(envelope),
              let text = String(data: data, encoding: .utf8) else { return }
        task?.send(.string(text)) { _ in }
    }

    func stop() {
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        state = .idle
    }
}

// MARK: - 路由（先局域网，后中继）

/// 选择顺序固定：局域网有路就走局域网（不花流量、不经任何第三方），
/// 局域网没路才走中继。中继地址为空 = 只做局域网，这仍然是可用的完整形态。
final class DYIMTransportRouter {
    private(set) var lan: DYIMLANTransport?
    private(set) var relay: DYIMRelayTransport?
    private(set) var lastUsed: String?

    var onEnvelope: ((DYIMEnvelope) -> Void)?
    var onState: ((String, DYIMTransportState) -> Void)?

    func configure(relayURL: URL?) {
        lan?.stop(); relay?.stop()
        let lan = DYIMLANTransport()
        lan.onEnvelope = { [weak self] in self?.onEnvelope?($0) }
        lan.onState = { [weak self] in self?.onState?(lan.name, $0) }
        lan.start()
        self.lan = lan

        if let relayURL {
            let relay = DYIMRelayTransport(url: relayURL)
            relay.onEnvelope = { [weak self] in self?.onEnvelope?($0) }
            relay.onState = { [weak self] in self?.onState?(relay.name, $0) }
            relay.start()
            self.relay = relay
        }
    }

    /// 局域网 ready 就走它；否则有中继走中继；都没有就什么都不发（不假装成功）
    @discardableResult
    func send(_ envelope: DYIMEnvelope) -> Bool {
        if let lan, lan.state == .ready {
            lan.send(envelope); lastUsed = lan.name; return true
        }
        if let relay, case .ready = relay.state {
            relay.send(envelope); lastUsed = relay.name; return true
        }
        return false
    }

    func stop() { lan?.stop(); relay?.stop() }
}

// MARK: - 网络配置（用户的，不是我们的）

enum DYIMNetworkStore {
    private static let key = "neox.im.network"
    private static let secretAccount = "room-secret"

    static func load() -> DYIMNetworkConfig {
        guard let data = UserDefaults.standard.data(forKey: key),
              let config = try? JSONDecoder().decode(DYIMNetworkConfig.self, from: data) else {
            return DYIMNetworkConfig()
        }
        return config
    }

    static func save(_ config: DYIMNetworkConfig) {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    /// 房间口令只在 Keychain 里躺着；用户不填就没有，别人也就进不来
    static var roomSecret: String { DYIMKeychain.secret(secretAccount) }
    static func setRoomSecret(_ value: String) { DYIMKeychain.setSecret(value, account: secretAccount) }
}

/// 运行期：把配置变成真的连接，并把状态交给界面显示
@MainActor
final class DYIMNetworkRuntime {
    static let shared = DYIMNetworkRuntime()

    private let router = DYIMTransportRouter()
    private(set) var lanState: DYIMTransportState = .idle
    private(set) var relayState: DYIMTransportState = .idle
    /// 最近一次投递走了哪条路；空表示还没发过
    private(set) var lastRoute: String?

    /// 点「发送」之后由 DYIMFeed 调用：加密 → 选路 → 投递。
    /// 返回 false 表示两条路都不通（界面该说「没连上」，而不是假装发出去了）。
    @discardableResult
    func deliver(text: String, chatID: String) -> Bool {
        let config = DYIMNetworkStore.load()
        guard !DYIMNetworkStore.roomSecret.isEmpty else { return false }
        guard let envelope = try? DYIMCrypto.seal(text, chatID: chatID, sender: config.displayName,
                                                  room: config.room,
                                                  secret: DYIMNetworkStore.roomSecret) else { return false }
        let ok = router.send(envelope)
        lastRoute = ok ? router.lastUsed : nil
        return ok
    }

    func connect() {
        let config = DYIMNetworkStore.load()
        router.onState = { [weak self] name, state in
            Task { @MainActor in
                guard let self else { return }
                if name.contains("局域网") { self.lanState = state } else { self.relayState = state }
            }
        }
        router.onEnvelope = { [weak self] envelope in
            Task { @MainActor in self?.receive(envelope) }
        }
        let url = config.relayIsValid ? URL(string: config.relayURL) : nil
        if config.lanEnabled || url != nil {
            router.configure(relayURL: url)
        }
    }

    func disconnect() {
        router.stop()
        lanState = .idle
        relayState = .idle
    }

    /// 收到对端消息：解密后写进 store（失败就丢掉并计数，不猜内容）
    private func receive(_ envelope: DYIMEnvelope) {
        let config = DYIMNetworkStore.load()
        let secret = DYIMNetworkStore.roomSecret
        guard !secret.isEmpty,
              let text = try? DYIMCrypto.open(envelope, room: config.room, secret: secret) else {
            droppedCount += 1
            return
        }
        DYIMStore.shared.appendMessage(DYIMChatMessage(
            id: "wire-\(envelope.sentAtMS)-\(envelope.sender)",
            conversationID: envelope.chatID,
            author: .peer,
            kind: .text,
            text: text,
            attachment: nil,
            sentAt: Double(envelope.sentAtMS) / 1000,
            state: .delivered,
            failure: nil,
            toolSteps: []
        ))
    }

    private(set) var droppedCount = 0
}
