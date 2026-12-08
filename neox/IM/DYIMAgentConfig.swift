//
//  DYIMAgentConfig.swift
//  会话级配置：这个会话用什么模型、扮演什么角色。
//
//  为什么放在会话上而不是全局：全局只有一个模型时，
//  「一个助手查资料、另一个专门写代码」这件事就做不到；
//  而会话列表本来就是不同的对话对象 —— 配置跟着对话走最自然。
//
//  规矩：空值 = 跟随全局设置（不要在会话里复制一份全局值，否则改全局后旧会话不更新）。
//

import Foundation

enum DYIMChatConfigStore {
    private static let prefix = "neox.im.chatconfig."

    static func load(_ chatID: String) -> DYIMChatConfig {
        guard let data = UserDefaults.standard.data(forKey: prefix + chatID),
              let config = try? JSONDecoder().decode(DYIMChatConfig.self, from: data) else {
            return DYIMChatConfig()
        }
        return config
    }

    static func save(_ config: DYIMChatConfig, for chatID: String) {
        if let data = try? JSONEncoder().encode(config) {
            UserDefaults.standard.set(data, forKey: prefix + chatID)
        }
    }

    static func clear(_ chatID: String) {
        UserDefaults.standard.removeObject(forKey: prefix + chatID)
    }
}
