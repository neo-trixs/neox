//
//  DYProxyPool.swift
//  代理池：网络被挡时的兜底路径。
//
//  吸收的原则（参考 Unredacted 那类代理目录的做法）：
//   1. **从来不只有一个端点**：目录式的代理服务从不承诺单个地址可用，
//      而是一次给一批，客户端自己挑活着的。
//   2. **每个端点自己测**：可用性必须先证明（能连上、往返够快），
//      否则「配了代理反而更慢」比「没配」更糟。
//   3. **不做隐式信任**：代理能看到你的明文目标地址，所以默认必须是**直连**，
//      代理只在用户明确启用（或直连失败后才）使用，且界面上要说清楚。
//   4. **直连永远保留**：代理全挂了要能退回直连，而不是把自己锁死在墙外。
//
//  这一层只算「选谁」，不做网络请求 —— 纯函数才能测。
//

import Foundation

public struct DYProxyEndpoint: Equatable, Identifiable, Codable {
    public enum Kind: String, Codable, CaseIterable {
        case direct      // 直连（永远在列表里，用来回退）
        case http
        case socks5

        public var label: String {
            switch self {
            case .direct: return "直连"
            case .http: return "HTTP"
            case .socks5: return "SOCKS5"
            }
        }
    }

    public let id: String
    public var kind: Kind
    public var host: String
    public var port: Int
    public var label: String
    /// 预置来源（例如内置清单）；用户自己加的为 nil
    public var bundled: String?

    public init(id: String, kind: Kind, host: String = "", port: Int = 0,
                label: String, bundled: String? = nil) {
        self.id = id
        self.kind = kind
        self.host = host
        self.port = port
        self.label = label
        self.bundled = bundled
    }

    /// 直连没有主机地址，恒为可用
    public var isDirect: Bool { kind == .direct }

    public var display: String {
        isDirect ? "直连" : "\(host):\(port)"
    }

    /// URLSession 的 connectionProxyDictionary 内容。直连返回 nil。
    /// SOCKS 的键名是 CoreFoundation 的老写法，拼错就是"代理配了但没生效"，所以集中在这里。
    public var proxyDictionary: [String: Any]? {
        guard !isDirect, !host.isEmpty, port > 0 else { return nil }
        switch kind {
        case .direct:
            return nil
        case .http:
            return [
                "HTTPEnable": 1, "HTTPProxy": host, "HTTPPort": port,
                "HTTPSEnable": 1, "HTTPSProxy": host, "HTTPSPort": port,
            ]
        case .socks5:
            return [
                "SOCKSEnable": 1, "SOCKSProxy": host, "SOCKSPort": port,
            ]
        }
    }

    public var urlString: String? {
        guard !isDirect, !host.isEmpty, port > 0 else { return nil }
        let scheme = kind == .http ? "http" : "socks5"
        return "\(scheme)://\(host):\(port)"
    }
}

/// 一次测速结果
public struct DYProxyProbe: Equatable {
    public let endpointID: String
    /// 往返毫秒；nil 表示失败
    public let milliseconds: Int?
    public let failure: String?

    public init(endpointID: String, milliseconds: Int?, failure: String? = nil) {
        self.endpointID = endpointID
        self.milliseconds = milliseconds
        self.failure = failure
    }

    public var isAlive: Bool { milliseconds != nil }
}

public enum DYProxySelection {
    /// 选用的阈值：超过这个往返时间就当"能用但很慢"，排在直连之后
    public static let usableMilliseconds = 1500

    /// 从测速结果里挑一个用
    /// - Parameters:
    ///   - endpoints: 候选（含直连）
    ///   - probes: 最近一次测速
    ///   - allowProxy: 用户是否允许走代理（默认 false → 只用直连）
    ///   - directIsFine: 直连本身是否可用（不可用时才值得冒险用代理）
    public static func pick(endpoints: [DYProxyEndpoint],
                            probes: [String: DYProxyProbe],
                            allowProxy: Bool,
                            directIsFine: Bool) -> DYProxyEndpoint? {
        let direct = endpoints.first { $0.isDirect }

        // 用户没开代理：直连优先，直连不行也不偷偷换代理（偷偷换 = 用户不知道自己在用谁）
        guard allowProxy else { return direct }

        // 直连能用时，只有当某个代理明显更快（低于阈值）才换 —— 换的理由必须是"更好"
        let liveProxies = endpoints
            .filter { !$0.isDirect }
            .compactMap { endpoint -> (DYProxyEndpoint, Int)? in
                guard let probe = probes[endpoint.id],
                      let ms = probe.milliseconds,
                      ms <= usableMilliseconds else { return nil }
                return (endpoint, ms)
            }
            .sorted { $0.1 < $1.1 }

        guard let best = liveProxies.first else { return direct }
        if directIsFine, best.1 >= usableMilliseconds { return direct }
        return best.0
    }

    /// 给用户看的账：为什么现在是这条路
    public static func explain(chosen: DYProxyEndpoint?,
                               probes: [String: DYProxyProbe],
                               allowProxy: Bool) -> String {
        guard allowProxy else { return "直连（未启用代理）" }
        guard let chosen else { return "没有可用路径" }
        if chosen.isDirect {
            let live = probes.values.filter { $0.isAlive }.count
            return live == 0 ? "直连（代理均未通过测试）" : "直连（代理更慢）"
        }
        if let ms = probes[chosen.id]?.milliseconds {
            return "\(chosen.label) \(chosen.display) · \(ms) ms"
        }
        return "\(chosen.label) \(chosen.display)"
    }
}
