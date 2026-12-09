//
//  DYBilibiliPasswordLogin.swift
//  B 站「账号密码 + 验证码」登录（原生，不依赖网页登录桥）。
//
//  为什么单独一份而不是塞进扫码服务：扫码是"看一眼手机"，密码登录是"填三个框"，
//  两件事的错误面完全不同（密码错 / 验证码错 / 风控 / 需要二次验证），
//  混在一个服务里，错误提示就只能写成"登录失败"。
//
//  流程（公开 web 接口，和网页登录同一套）：
//    1) GET  /x/passport-login/web/key        → { hash, key(RSA 公钥 PEM) }
//    2) 用公钥 PKCS#1 v1.5 加密 "hash + 明文密码"（Base64）
//    3) POST /x/passport-login/web/login      → Set-Cookie: SESSDATA / bili_jct / DedeUserID
//    4) 凭证只经 DYIdentityStore（Keychain）落盘，内存里不留明文
//
//  验证码：B 站密码登录在风险环境会要求极验（geetest）。这里先取
//  `/x/passport-login/captcha?source=main_web` 的 token；拿到 gt/challenge 说明
//  需要验证码 —— 这时**不假装成功**，而是把"需要验证码"如实抛给界面，
//  由界面提示改用扫码（扫码那条路已经能用）。
//
//  判据：scripts/test_bilibili_login.py
//

import Foundation
import Security

enum DYBilibiliLoginError: LocalizedError {
    case badPassword          // -629
    case badCaptcha           // -105
    case riskControl          // 86038 / -352
    case needCaptcha(gt: String, challenge: String, token: String)
    case server(String)
    case badResponse
    case crypto

    var errorDescription: String? {
        switch self {
        case .badPassword: return "账号或密码不对"
        case .badCaptcha: return "验证码不对"
        case .riskControl: return "触发了风控：换个网络，或改用扫码登录"
        case .needCaptcha: return "这次登录需要验证码：请改用扫码登录（需要验证码的路径还没接极验）"
        case .server(let m): return m
        case .badResponse: return "登录服务返回了看不懂的内容"
        case .crypto: return "密码加密失败"
        }
    }
}

struct DYBilibiliCaptcha {
    var token: String
    var gt: String
    var challenge: String
}

enum DYBilibiliPasswordLogin {
    /// 判定"这次要验证码"的阈值：接口给了 gt 就是有
    static func captcha(from data: Data) -> DYBilibiliCaptcha? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = root["data"] as? [String: Any],
              let type = d["type"] as? String else { return nil }
        // type 为 "geetest" 时才有 gt/challenge；type null/empty 表示这次不要验证码
        guard type == "geetest", let gt = d["geetest"] as? [String: Any] else { return nil }
        return DYBilibiliCaptcha(token: (d["token"] as? String) ?? "",
                                 gt: (gt["gt"] as? String) ?? "",
                                 challenge: (gt["challenge"] as? String) ?? "")
    }

    /// RSA 公钥（PEM）→ SecKey。B 站给的是 PKCS#1 的 "-----BEGIN PUBLIC KEY-----"。
    static func publicKey(pem: String) throws -> SecKey {
        let body = pem
            .replacingOccurrences(of: "-----BEGIN PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "-----END PUBLIC KEY-----", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: "\r", with: "")
        guard let der = Data(base64Encoded: body) else { throw DYBilibiliLoginError.crypto }
        let attrs: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
        ]
        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateWithData(der as CFData, attrs as CFDictionary, &error) else {
            throw DYBilibiliLoginError.crypto
        }
        return key
    }

    /// "hash + 明文密码" → PKCS#1 v1.5 → Base64（B 站网页就是这么算的）
    static func encryptedPassword(_ password: String, hash: String, pem: String) throws -> String {
        let key = try publicKey(pem: pem)
        let plain = Data((hash + password).utf8)
        var error: Unmanaged<CFError>?
        guard let cipher = SecKeyCreateEncryptedData(key, .rsaEncryptionPKCS1, plain as CFData, &error)
        else { throw DYBilibiliLoginError.crypto }
        return (cipher as Data).base64EncodedString()
    }

    /// 从 Set-Cookie 里挑出真正需要的三个（其余（如 buvid）不影响登录态）
    static func cookies(from headers: [String]) -> [String: String] {
        var out: [String: String] = [:]
        // 多块 Set-Cookie 有时被中间层合并成一行（逗号分隔），先拆开再解析
        let expanded = headers.flatMap { line -> [String] in
            line.contains("SESSDATA=") && line.contains(", ") ? line.components(separatedBy: ", ") : [line]
        }
        for line in expanded {
            let first = line.split(separator: ";").first.map(String.init) ?? line
            let parts = first.split(separator: "=", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            let name = parts[0].trimmingCharacters(in: .whitespaces)
            if ["SESSDATA", "bili_jct", "DedeUserID", "DedeUserID__ckMd5"].contains(name) {
                out[name] = parts[1]
            }
        }
        return out
    }

    /// 把接口错误码翻译成人能看懂的话（别把 -629 直接甩给用户）
    static func error(forCode code: Int, message: String) -> DYBilibiliLoginError? {
        switch code {
        case 0: return nil
        case -629: return .badPassword
        case -105: return .badCaptcha
        case 86038, -352, 86203: return .riskControl
        default: return .server(message.isEmpty ? "登录失败（\(code)）" : message)
        }
    }
}

// MARK: - 网络流程（三步）+ 落盘

extension DYBilibiliPasswordLogin {
    /// 1) 公钥
    static func key(session: URLSession = .shared) async throws -> (hash: String, pem: String) {
        guard let url = DYIdentityConfig.url("/x/passport-login/web/key") else {
            throw DYBilibiliLoginError.server("登录服务地址不可用")
        }
        let (data, _) = try await session.data(from: url)
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let d = root["data"] as? [String: Any],
              let hash = d["hash"] as? String, let pem = d["key"] as? String else {
            throw DYBilibiliLoginError.server("没拿到登录公钥")
        }
        return (hash, pem)
    }

    /// 2) 这次要不要验证码（要就如实抛给界面，不硬试）
    static func captcha(session: URLSession = .shared) async -> DYBilibiliCaptcha? {
        guard let url = DYIdentityConfig.url("/x/passport-login/captcha", query: ["source": "main_web"])
        else { return nil }
        guard let (data, _) = try? await session.data(from: url) else { return nil }
        return captcha(from: data)
    }

    /// 3) 提交。成功返回 cookie 字典；失败按错误码翻译。
    static func submit(username: String, password: String,
                       validate: String? = nil, seccode: String? = nil,
                       session: URLSession = .shared) async throws -> [String: String] {
        let (hash, pem) = try await key(session: session)
        let encrypted = try encryptedPassword(password, hash: hash, pem: pem)

        guard let url = DYIdentityConfig.url("/x/passport-login/web/login") else {
            throw DYBilibiliLoginError.server("登录服务地址不可用")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("https://www.bilibili.com", forHTTPHeaderField: "Referer")
        // 设备指纹随请求一起发：新设备/无异地的差异主要就体现在这几个 cookie 上，
        // 不带的话同一条密码也会被判成危险登录（这不是"猜"，是接口的要求）。
        let device = DYAnonymousIdentity.cookies
            .merging(DYIdentityStore.load().cookies) { anonymous, _ in anonymous }
            .map { "\($0.key)=\($0.value)" }
            .sorted()
            .joined(separator: "; ")
        if !device.isEmpty { request.setValue(device, forHTTPHeaderField: "Cookie") }
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) "
                         + "AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1",
                         forHTTPHeaderField: "User-Agent")
        var form = URLComponents()
        var items = [
            URLQueryItem(name: "username", value: username),
            URLQueryItem(name: "password", value: encrypted),
            URLQueryItem(name: "key", value: hash),
            URLQueryItem(name: "go_url", value: "https://www.bilibili.com"),
            URLQueryItem(name: "source", value: "main-feature"),
        ]
        // 过过验证码的话，把极验的 validate / seccode 一起带上重试
        if let validate, !validate.isEmpty {
            items.append(URLQueryItem(name: "validate", value: validate))
            items.append(URLQueryItem(name: "seccode", value: validate + "|jordan"))
        }
        form.queryItems = items
        request.httpBody = form.percentEncodedQuery?.data(using: .utf8)

        let (data, response) = try await session.data(for: request)
        let headers = (response as? HTTPURLResponse)?.allHeaderFields ?? [:]
        let setCookies = headers.compactMap { key, value -> String? in
            (key as? String)?.lowercased() == "set-cookie" ? (value as? String) : nil
        }

        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DYBilibiliLoginError.badResponse
        }
        let code = (root["code"] as? Int) ?? -1
        if let error = error(forCode: code, message: (root["message"] as? String) ?? "") {
            throw error
        }
        let found = cookies(from: setCookies)
        guard found["SESSDATA"] != nil else {
            throw DYBilibiliLoginError.server("登录返回成功但没有拿到 SESSDATA")
        }
        return found
    }
}
