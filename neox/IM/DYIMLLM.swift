//
//  DYIMLLM.swift
//  自带钥匙的大模型对话：直连用户自己的接口，不经过任何中转。
//
//  三条规矩：
//  1. 端点/模型/密钥全部由用户填，代码里没有「默认服务商」的地址。
//  2. 密钥存 Keychain，不落 UserDefaults（判据 test_im_network.py 会查）。
//  3. 任何日志/错误文案里都不出现 key 的值 —— 报错只说「鉴权失败（401）」这种。
//
//  兼容 OpenAI Chat Completions 的接口都行（OpenAI / DeepSeek / 自建 vLLM / Ollama 的 /v1）。
//

import Foundation
import Security

// MARK: - 配置

// MARK: - Keychain（密钥只住这里）

enum DYIMKeychain {
    private static let service = "com.neox.im.llm"

    /// 通用读取：模型密钥与房间口令都住 Keychain，都不进 UserDefaults
    static func secret(_ account: String) -> String { apiKey(account) }

    static func setSecret(_ value: String, account: String) { setAPIKey(value, account: account) }

    static func apiKey(_ account: String = "api-key") -> String {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data, let text = String(data: data, encoding: .utf8) else { return "" }
        query.removeAll()
        return text
    }

    static func setAPIKey(_ value: String, account: String = "api-key") {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var insert = base
        insert[kSecValueData as String] = Data(value.utf8)
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(insert as CFDictionary, nil)
    }
}

// MARK: - 持久化（非敏感字段才在 UserDefaults）

enum DYIMLLMStore {
    private static let key = "neox.im.llm.config"

    static func load() -> DYIMLLMConfig {
        guard let data = UserDefaults.standard.data(forKey: key),
              let config = try? JSONDecoder().decode(DYIMLLMConfig.self, from: data) else {
            return DYIMLLMConfig()
        }
        return config
    }

    /// 真正可用 = 配置齐全 且 密钥在 Keychain 里
    static var isReady: Bool { load().isConfigured && !DYIMKeychain.apiKey().isEmpty }

    static func save(_ config: DYIMLLMConfig) {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }
}

// MARK: - 客户端

/// 一条对话消息（只带 LLM 需要的角色与内容）
struct DYIMLLMTurn: Equatable {
    enum Role: String { case system, user, assistant }
    var role: Role
    var text: String
}

final class DYIMLLM {
    enum Failure: LocalizedError {
        case notConfigured
        case auth
        case http(Int, String)
        case empty

        var errorDescription: String? {
            switch self {
            case .notConfigured: "还没配置模型：去 设置 →「模型与网络」填接口地址和密钥"
            case .auth: "接口拒绝了这个密钥（401/403）"
            case .http(let code, let detail): "接口返回 \(code)：\(detail)"
            case .empty: "模型没有返回内容"
            }
        }
    }

    private let config: DYIMLLMConfig
    private let apiKey: String
    /// 会话级覆盖：不同会话可以用不同的模型/角色（同一个接口下换模型是最常见的用法）
    private let modelOverride: String?
    private let systemOverride: String?

    init(config: DYIMLLMConfig = DYIMLLMStore.load(),
         apiKey: String = DYIMKeychain.apiKey(),
         model: String? = nil,
         systemPrompt: String? = nil) {
        self.config = config
        self.apiKey = apiKey
        self.modelOverride = model
        self.systemOverride = systemPrompt
    }

    private var effectiveModel: String {
        let m = (modelOverride ?? "").trimmingCharacters(in: .whitespaces)
        return m.isEmpty ? config.model : m
    }

    private var effectiveSystemPrompt: String {
        let s = (systemOverride ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? config.systemPrompt : s
    }

    private var endpoint: URL? {
        URL(string: config.baseURL.hasSuffix("/") ? config.baseURL + "chat/completions"
                                                 : config.baseURL + "/chat/completions")
    }

    /// 流式对话：边收边显示（SSE）。网络/接口出错时抛错，由界面决定怎么提示。
    func stream(_ turns: [DYIMLLMTurn]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            guard config.isConfigured, !apiKey.isEmpty, let endpoint else {
                continuation.finish(throwing: Failure.notConfigured); return
            }
            var request = URLRequest(url: endpoint)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
            let payload: [String: Any] = [
                "model": effectiveModel,
                "stream": true,
                "temperature": config.temperature,
                "messages": ([DYIMLLMTurn(role: .system, text: effectiveSystemPrompt)] + turns)
                    .map { ["role": $0.role.rawValue, "content": $0.text] },
            ]
            request.httpBody = try? JSONSerialization.data(withJSONObject: payload)

            let task = URLSession.shared.dataTask(with: request) { data, response, error in
                defer { continuation.finish() }
                if let error { continuation.finish(throwing: error); return }
                guard let http = response as? HTTPURLResponse else { return }
                if http.statusCode == 401 || http.statusCode == 403 {
                    continuation.finish(throwing: Failure.auth); return
                }
                guard (200..<300).contains(http.statusCode), let data else {
                    let detail = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                    continuation.finish(throwing: Failure.http(http.statusCode, String(detail.prefix(120))))
                    return
                }
                // SSE：按行切，`data: {...}` 里取 delta.content；`[DONE]` 结束
                for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                    guard line.hasPrefix("data:") else { continue }
                    let body = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    if body == "[DONE]" { return }
                    guard let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any],
                          let choices = json["choices"] as? [[String: Any]],
                          let delta = choices.first?["delta"] as? [String: Any],
                          let piece = delta["content"] as? String, !piece.isEmpty else { continue }
                    continuation.yield(piece)
                }
            }
            task.resume()
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
