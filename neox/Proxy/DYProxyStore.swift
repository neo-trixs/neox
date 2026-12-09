//
//  DYProxyStore.swift
//  代理池的落地：读内置清单、存用户改动、逐个测速。
//
//  测速用 TCP 建连往返（NWConnection），不用 HTTP：
//   1. 代理可能是 SOCKS5，发 HTTP 请求根本测不到它；
//   2. 「能连上」是代理可用的必要条件，比「某个 URL 通」更接近用户要的答案。
//
//  默认不启用代理 —— 这一点在 DYProxySelection 里有明确断言，别在别处偷偷改。
//

import Foundation
import Network
import NeoxCore

enum DYProxyStore {
    private static let key = "neox.proxy.config"

    static func bundled() -> [DYProxyEndpoint] {
        guard let url = Bundle.main.url(forResource: "proxies", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = json["endpoints"] as? [[String: Any]] else {
            return [DYProxyEndpoint(id: "direct", kind: .direct, label: "直连")]
        }
        return raw.compactMap { item in
            guard let id = item["id"] as? String,
                  let label = item["label"] as? String,
                  let kind = DYProxyEndpoint.Kind(rawValue: item["kind"] as? String ?? "") else { return nil }
            return DYProxyEndpoint(id: id, kind: kind,
                                   host: item["host"] as? String ?? "",
                                   port: item["port"] as? Int ?? 0,
                                   label: label,
                                   bundled: item["bundled"] as? String)
        }
    }

    static func load() -> DYProxyConfig {
        var config: DYProxyConfig
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode(DYProxyConfig.self, from: data) {
            config = decoded
        } else {
            config = DYProxyConfig()
        }
        // 内置清单变了就补上新的候选，但不覆盖用户已有的同名端点
        var endpoints = bundled()
        for custom in config.endpoints where !endpoints.contains(where: { $0.id == custom.id }) {
            endpoints.append(custom)
        }
        config.endpoints = endpoints
        // 直连必须在：它是唯一的回退路径
        if !config.endpoints.contains(where: { $0.isDirect }) {
            config.endpoints.insert(DYProxyEndpoint(id: "direct", kind: .direct, label: "直连"), at: 0)
        }
        return config
    }

    static func save(_ config: DYProxyConfig) {
        // 内置那些不落盘：清单更新时它们应该跟着变
        var trimmed = config
        trimmed.endpoints = config.endpoints.filter { $0.bundled == nil }
        if let data = try? JSONEncoder().encode(trimmed) {
            UserDefaults.standard.set(data, forKey: key)
        }
        UserDefaults.standard.set(config.allowProxy, forKey: key + ".allow")
    }

    static var allowProxy: Bool {
        UserDefaults.standard.bool(forKey: key + ".allow")
    }

    /// 当前该走哪条路（用最近一次测速结果）
    static func activeEndpoint(probes: [String: DYProxyProbe] = lastProbes,
                               directIsFine: Bool = true) -> DYProxyEndpoint? {
        let config = load()
        return DYProxySelection.pick(endpoints: config.endpoints,
                                     probes: probes,
                                     allowProxy: config.allowProxy,
                                     directIsFine: directIsFine)
    }

    /// 所有需要跟随「当前路由」的请求都从这里拿 session。
    /// 没有单独为每个功能各配一份代理 —— 那会让"代理开着但某个模块还在直连"变成常态。
    static func session() -> URLSession {
        let config = URLSessionConfiguration.default
        if let endpoint = activeEndpoint(probes: restoredProbes(), directIsFine: true),
           let proxy = endpoint.proxyDictionary {
            config.connectionProxyDictionary = proxy
            config.timeoutIntervalForRequest = 20
        }
        return URLSession(configuration: config)
    }

    // MARK: - 测速

    private static let probeLock = NSLock()
    private static var lastProbesStorage: [String: DYProxyProbe] = [:]

    static var lastProbes: [String: DYProxyProbe] {
        probeLock.lock()
        defer { probeLock.unlock() }
        return lastProbesStorage
    }

    private static func store(_ probes: [String: DYProxyProbe]) {
        probeLock.lock()
        lastProbesStorage = probes
        probeLock.unlock()
        UserDefaults.standard.set(encoded(probes), forKey: key + ".probes")
    }

    static func restoredProbes() -> [String: DYProxyProbe] {
        guard let data = UserDefaults.standard.data(forKey: key + ".probes"),
              let raw = try? JSONDecoder().decode([String: ProbeDTO].self, from: data) else { return [:] }
        return raw.mapValues { $0.probe }
    }

    private struct ProbeDTO: Codable {
        let endpointID: String
        let milliseconds: Int?
        let failure: String?
        var probe: DYProxyProbe { DYProxyProbe(endpointID: endpointID, milliseconds: milliseconds, failure: failure) }
    }

    private static func encoded(_ probes: [String: DYProxyProbe]) -> Data? {
        let dto = probes.mapValues {
            ProbeDTO(endpointID: $0.endpointID, milliseconds: $0.milliseconds, failure: $0.failure)
        }
        return try? JSONEncoder().encode(dto)
    }

    /// 测一个端点：TCP 建连往返（代理本身不握手协议，所以这是最贴近"它在不在"的测法）
    static func probe(_ endpoint: DYProxyEndpoint, timeout: TimeInterval = 4) async -> DYProxyProbe {
        guard !endpoint.isDirect else {
            return DYProxyProbe(endpointID: endpoint.id, milliseconds: 0)
        }
        let started = Date()
        let ok = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let connection = NWConnection(host: NWEndpoint.Host(endpoint.host),
                                          port: NWEndpoint.Port(rawValue: UInt16(endpoint.port)) ?? 1,
                                          using: .tcp)
            var finished = false
            func finish(_ value: Bool) {
                guard !finished else { return }
                finished = true
                connection.cancel()
                continuation.resume(returning: value)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(true)
                case .failed, .cancelled: finish(false)
                default: break
                }
            }
            connection.start(queue: .global(qos: .utility))
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { finish(false) }
        }
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        var probes = lastProbes
        let result = ok ? DYProxyProbe(endpointID: endpoint.id, milliseconds: ms)
                        : DYProxyProbe(endpointID: endpoint.id, milliseconds: nil, failure: "连不上")
        probes[endpoint.id] = result
        store(probes)
        return result
    }
}
