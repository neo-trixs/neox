//
//  DYIdentity.swift
//  登录不是开关，是两套并存的取数身份：匿名身份 + 登录账号。
//
//  吸收的登录原理（cilicili / PiliPlus 那一类第三方客户端都在做同一件事）：
//   1. **匿名身份是一等公民**：设备先有一个稳定的匿名指纹（device id + buvid 之类的
//      cookie），不带任何账号也能拿到绝大多数内容。所以「没登录 = 不能用」是错的，
//      「没登录 = 少一部分内容」才对。
//   2. **登录 = 换一套 cookie**：登录后并不是重写所有请求，而是把请求的 cookie 换成
//      登录态那份；账号切换 = cookie 来源切换。
//   3. **cookie 只存在 Keychain**：它是凭证，跟密码同级，不进 UserDefaults。
//   4. **扫码登录是「生成 → 轮询」两段式**：客户端拿一个 key，用户在手机上确认，
//      客户端反复问这个 key 的状态，成功后服务端通过 Set-Cookie 把凭证发下来。
//
//  这里只做「身份与凭证」这一层，取数逻辑照旧；发现页把两套来源合并成一条流。
//

import Foundation

enum DYIdentityMode: String, Codable {
    case anonymous
    case signedIn

    var label: String {
        switch self {
        case .anonymous: return "匿名"
        case .signedIn: return "已登录"
        }
    }
}

/// 一套取数身份：匿名也有一套（只是没有 uid / cookie）
struct DYIdentitySession: Equatable {
    var mode: DYIdentityMode = .anonymous
    var uid: String = ""
    var nickname: String = ""
    var avatarURL: String = ""
    /// 凭证（SESSDATA / bili_jct / DedeUserID …），只在内存与 Keychain 里出现
    var cookies: [String: String] = [:]

    var isSignedIn: Bool { mode == .signedIn && !cookies.isEmpty }

    /// 请求时该带上的 Cookie 头。匿名身份也带 —— 这一条是「匿名也能取数」的关键。
    var cookieHeader: String {
        var all = DYAnonymousIdentity.cookies
        for (key, value) in cookies where !value.isEmpty {
            all[key] = value
        }
        return all
            .filter { !$0.value.isEmpty }
            .sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: "; ")
    }
}

/// 匿名身份：设备级、稳定、不可跨设备。
/// 为什么要持久化而不是每次随机：随机指纹在服务端看来是新设备，热门接口会直接降级。
enum DYAnonymousIdentity {
    private static let deviceKey = "neox.account.deviceID"
    private static let buvidKey = "neox.account.buvid"

    /// 设备指纹：装好 App 后第一次生成，之后不再变
    static var deviceID: String {
        if let existing = UserDefaults.standard.string(forKey: deviceKey), !existing.isEmpty {
            return existing
        }
        let made = UUID().uuidString.replacingOccurrences(of: "-", with: "").uppercased()
        UserDefaults.standard.set(made, forKey: deviceKey)
        return made
    }

    /// buvid 形态的匿名标记（服务端认这个字段）
    static var buvid: String {
        if let existing = UserDefaults.standard.string(forKey: buvidKey), !existing.isEmpty {
            return existing
        }
        let hex = deviceID.prefix(16)
        let made = "\(hex)\(String(format: "%04X", abs(deviceID.hashValue % 0xFFFF)))infoc"
        UserDefaults.standard.set(made, forKey: buvidKey)
        return made
    }

    static var cookies: [String: String] {
        ["buvid3": buvid, "b_nut": "0"]
    }

    /// 退出登录时不动匿名身份 —— 它属于设备，不属于账号
    static func reset() {
        UserDefaults.standard.removeObject(forKey: deviceKey)
        UserDefaults.standard.removeObject(forKey: buvidKey)
    }
}

/// 账号存储：非机密（昵称/uid）进 UserDefaults，凭证进 Keychain
enum DYIdentityStore {
    private static let modeKey = "neox.account.mode"
    private static let uidKey = "neox.account.uid"
    private static let nicknameKey = "neox.account.nickname"
    private static let avatarKey = "neox.account.avatar"
    private static let cookieAccount = "account-cookies"

    static func load() -> DYIdentitySession {
        var session = DYIdentitySession()
        let raw = UserDefaults.standard.string(forKey: modeKey) ?? ""
        session.mode = DYIdentityMode(rawValue: raw) ?? .anonymous
        session.uid = UserDefaults.standard.string(forKey: uidKey) ?? ""
        session.nickname = UserDefaults.standard.string(forKey: nicknameKey) ?? ""
        session.avatarURL = UserDefaults.standard.string(forKey: avatarKey) ?? ""
        session.cookies = decodeCookies(DYIMKeychain.secret(cookieAccount))
        // 凭证丢了就退回匿名：宁可少一部分内容，也不拿空 cookie 冒充登录态
        if session.mode == .signedIn, session.cookies.isEmpty {
            session.mode = .anonymous
        }
        return session
    }

    static func save(_ session: DYIdentitySession) {
        UserDefaults.standard.set(session.mode.rawValue, forKey: modeKey)
        UserDefaults.standard.set(session.uid, forKey: uidKey)
        UserDefaults.standard.set(session.nickname, forKey: nicknameKey)
        UserDefaults.standard.set(session.avatarURL, forKey: avatarKey)
        DYIMKeychain.setSecret(encodeCookies(session.cookies), account: cookieAccount)
    }

    static func signOut() {
        UserDefaults.standard.set(DYIdentityMode.anonymous.rawValue, forKey: modeKey)
        for key in [uidKey, nicknameKey, avatarKey] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        DYIMKeychain.setSecret("", account: cookieAccount)
    }

    // 凭证序列化：只在这层出现 "k=v;k=v"，别处不要自己拼
    static func encodeCookies(_ cookies: [String: String]) -> String {
        cookies.sorted { $0.key < $1.key }
            .map { "\($0.key)=\($0.value)" }
            .joined(separator: ";")
    }

    static func decodeCookies(_ raw: String) -> [String: String] {
        var out: [String: String] = [:]
        for pair in raw.split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let key = parts[0].trimmingCharacters(in: .whitespaces)
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { out[key] = value }
        }
        return out
    }
}
