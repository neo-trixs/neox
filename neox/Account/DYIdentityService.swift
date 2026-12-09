//
//  DYIdentityService.swift
//  扫码登录的网络部分。只有三件事：生成二维码、轮询状态、把凭证存好。
//
//  规矩：
//  - 主机名只在一个地方（DYIdentityConfig.host），别处不许拼 URL ——
//    换镜像/换站点时只改这一处，判据也检查这一条。
//  - 凭证在内存里传 dict，落盘只走 DYIdentityStore（→ Keychain）。
//  - 轮询不做无限重试：过期就停，让用户重新生成（无限轮询是被风控的主要特征）。
//

import Foundation

enum DYIdentityConfig {
    /// 登录服务主机。写在这里是为了「一个地方可换」；不是散落在各处的字面量。
    static var host: String {
        UserDefaults.standard.string(forKey: "neox.account.passportHost") ?? "passport.bilibili.com"
    }

    static func url(_ path: String, query: [String: String] = [:]) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = host
        components.path = path
        if !query.isEmpty {
            components.queryItems = query.sorted { $0.key < $1.key }.map {
                URLQueryItem(name: $0.key, value: $0.value)
            }
        }
        return components.url
    }
}

enum DYIdentityError: LocalizedError {
    case notConfigured
    case badResponse
    case server(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "登录服务地址不可用"
        case .badResponse: return "登录服务返回了看不懂的内容"
        case .server(let message): return message
        }
    }
}

@MainActor
final class DYIdentityService {
    static let shared = DYIdentityService()

    private var ticket: DYQRLoginTicket?
    private let session: URLSession
    /// 跟随统一路由（代理设置）；注入自定义 session 的测试里关掉
    private let usesRoutedSession: Bool

    init(session: URLSession = .shared, usesRoutedSession: Bool = true) {
        self.session = session
        self.usesRoutedSession = usesRoutedSession
    }

    var currentTicket: DYQRLoginTicket? { ticket }

    /// 第一步：生成二维码（返回要显示给用户扫的 URL）
    func generateTicket() async throws -> DYQRLoginTicket {
        guard let url = DYIdentityConfig.url("/x/passport-login/web/qrcode/generate") else {
            throw DYIdentityError.notConfigured
        }
        var request = URLRequest(url: url)
        request.setValue(DYIdentitySession().cookieHeader, forHTTPHeaderField: "Cookie")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, _) = try await (usesRoutedSession ? DYProxyStore.session() : session).data(for: request)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = json["data"] as? [String: Any],
              let key = payload["qrcode_key"] as? String,
              let link = payload["url"] as? String else {
            throw DYIdentityError.badResponse
        }
        let made = DYQRLoginTicket(key: key, url: link, issuedAt: Date().timeIntervalSince1970)
        ticket = made
        return made
    }

    /// 第二步：问一次状态。成功时凭证直接从 Set-Cookie 里取 —— 不让用户碰到它。
    func poll() async throws -> DYQRLoginStatus {
        guard let ticket else { throw DYIdentityError.server("请先生成二维码") }
        if ticket.isExpired { return .expired }
        guard let url = DYIdentityConfig.url("/x/passport-login/web/qrcode/poll",
                                            query: ["qrcode_key": ticket.key]) else {
            throw DYIdentityError.notConfigured
        }
        var request = URLRequest(url: url)
        request.setValue(DYIdentitySession().cookieHeader, forHTTPHeaderField: "Cookie")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await (usesRoutedSession ? DYProxyStore.session() : session).data(for: request)

        var setCookies: [String] = []
        if let http = response as? HTTPURLResponse {
            // allHeaderFields 把同名头合并过，所以按值再切一次
            for (name, value) in http.allHeaderFields where "\(name)".lowercased() == "set-cookie" {
                setCookies.append("\(value)")
            }
        }
        let cookies = DYCookieParser.cookies(fromSetCookieHeaders: setCookies)

        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let payload = json["data"] as? [String: Any],
              let code = payload["code"] as? Int else {
            throw DYIdentityError.badResponse
        }
        let status = DYQRLoginStatus.from(code: code, cookies: cookies)
        if case .confirmed(let creds, let uid, _) = status {
            var account = DYIdentityStore.load()
            account.mode = .signedIn
            account.uid = uid
            account.cookies = creds
            if account.nickname.isEmpty { account.nickname = "uid \(uid)" }
            DYIdentityStore.save(account)
            setCookies.removeAll()
        }
        return status
    }

    func signOut() {
        ticket = nil
        DYIdentityStore.signOut()
    }
}
