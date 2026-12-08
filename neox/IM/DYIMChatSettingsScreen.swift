//
//  DYIMChatSettingsScreen.swift
//  一个会话的设置：用什么模型、扮演什么角色、叫什么名字。
//
//  留空 = 跟随全局。不在会话里复制全局值 —— 否则改了全局，旧会话还按老配置跑，
//  用户会以为"改了没用"。
//

import SwiftUI

struct DYIMChatSettingsScreen: View {
    @Environment(\.dyIMPresentation) private var presentation
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss

    let chatID: String

    @State private var config: DYIMChatConfig
    @State private var title: String
    private let global = DYIMLLMStore.load()

    init(chatID: String, title: String) {
        self.chatID = chatID
        self.title = title
        _config = State(initialValue: DYIMChatConfigStore.load(chatID))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("会话名称", text: $title)
                        .accessibilityIdentifier("im.chat.title")
                } header: {
                    Text("这个会话")
                }

                Section {
                    TextField(global.model, text: $config.model)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("im.chat.model")
                    TextField(global.systemPrompt, text: $config.systemPrompt, axis: .vertical)
                        .lineLimit(3...6)
                        .accessibilityIdentifier("im.chat.system")
                } header: {
                    Text("模型与角色")
                } footer: {
                    Text("留空就跟随全局设置（当前模型 \(global.model)）。不同会话可以用不同模型，比如一个查资料、一个写代码。")
                }

                Section {
                    Button("恢复跟随全局", role: .destructive) {
                        config = DYIMChatConfig()
                    }
                    .accessibilityIdentifier("im.chat.reset")
                }
            }
            .navigationTitle("会话设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        DYIMChatConfigStore.save(config, for: chatID)
                        DYIMStore.shared.rename(conversationID: chatID, to: title)
                        dismiss()
                    }
                    .accessibilityIdentifier("im.chat.settings.done")
                }
            }
            .dyIMPresentation(scheme)
        }
    }
}
