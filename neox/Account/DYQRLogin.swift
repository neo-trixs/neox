//
//  DYQRLogin.swift
//  扫码登录：生成 → 轮询 两段式（第三方客户端普遍用法，如 cilicili / PiliPlus 的 TV 扫码）。
//
//  为什么不让用户直接把 cookie 抄进来：cookie 是凭证，抄来抄去会泄露；
//  扫码时凭证只经过「服务端 Set-Cookie → Keychain」，中间不落任何文本。
//
//  这一层的两个纯函数（解析 Set-Cookie、判断轮询状态）刻意不碰网络：
//  登录流程最不能出错的就是这两步，而它们恰好可以单测。
//

import Foundation

/// Set-Cookie 解析：登录成功时服务端一次下发多个 cookie，必须全收下（少一个就处处 403）
enum DYCookieParser {
    /// 从若干 Set-Cookie 头里取出 name=value
    /// - 只取第一个 `=` 前的名字与它的值，忽略 Path/Domain/Expires 等属性
    /// - 空值不要（有些站点会下发 name=; 用来删除）
    static func cookies(fromSetCookieHeaders headers: [String]) -> [String: String] {
        var out: [String: String] = [:]
        for header in headers {
            // 一个响应头里可能挤了多个 Set-Cookie（用逗号分隔），但 Expires 里也有逗号，
            // 所以只在「看起来像新 cookie 的 name=」处切：简单的做法是按 "; name=" 之外不切。
            for piece in splitCookieHeader(header) {
                let pair = piece.split(separator: ";", maxSplits: 1).first.map(String.init) ?? ""
                let parts = pair.split(separator: "=", maxSplits: 1)
                guard parts.count == 2 else { continue }
                let name = parts[0].trimmingCharacters(in: .whitespaces)
                let value = parts[1].trimmingCharacters(in: .whitespaces)
                guard !name.isEmpty, !value.isEmpty else { continue }
                out[name] = value
            }
        }
        return out
    }

    /// 一个头里可能有多条 cookie：按 ", name=" 切（Expires 的逗号后面跟的是空格+星期，不会是 name=）
    static func splitCookieHeader(_ header: String) -> [String] {
        var pieces: [String] = []
        var current = ""
        let chars = Array(header)
        var index = 0
        while index < chars.count {
            let ch = chars[index]
            if ch == "," {
                // 看逗号后面是不是 " name=" 形态
                var look = index + 1
                while look < chars.count, chars[look] == " " { look += 1 }
                var nameLength = 0
                while look + nameLength < chars.count, chars[look + nameLength] != "=",
                      chars[look + nameLength] != ";" , nameLength < 40 {
                    nameLength += 1
                }
                let looksLikeCookie = nameLength > 0 && look + nameLength < chars.count
                    && chars[look + nameLength] == "="
                if looksLikeCookie {
                    pieces.append(current)
                    current = ""
                    index = look
                    continue
                }
            }
            current.append(ch)
            index += 1
        }
        if !current.isEmpty { pieces.append(current) }
        return pieces
    }
}

/// 轮询结果：服务端的 code 语义要在这一层翻成人话，别让界面自己猜
enum DYQRLoginStatus: Equatable {
    case waiting          // 还没扫
    case scanned          // 扫了没确认
    case expired          // 二维码过期，要重新生成
    case confirmed(cookies: [String: String], uid: String, nickname: String)

    /// 服务端返回码 → 状态（B 站 passport 的口径：86101 未扫码 / 86090 已扫码未确认 / 86038 过期）
    static func from(code: Int, cookies: [String: String]) -> DYQRLoginStatus {
        switch code {
        case 86101: return .waiting
        case 86090: return .scanned
        case 86038: return .expired
        case 0:
            let uid = cookies["DedeUserID"] ?? ""
            guard cookies["SESSDATA"] != nil, !uid.isEmpty else {
                // 说"成功"却没凭证 = 假成功，必须当失败处理
                return .expired
            }
            return .confirmed(cookies: cookies, uid: uid, nickname: "")
        default:
            return .waiting
        }
    }
}

/// 扫码登录会话：生成一次拿一个 key，之后只轮询这个 key
struct DYQRLoginTicket: Equatable {
    let key: String
    let url: String
    let issuedAt: TimeInterval
    /// 二维码有效期（秒）：过期就别再轮询了，直接让用户重新生成
    static let ttl: TimeInterval = 180

    var isExpired: Bool { Date().timeIntervalSince1970 - issuedAt > Self.ttl }
}
