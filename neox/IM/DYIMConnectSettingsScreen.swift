//
//  DYIMConnectSettingsScreen.swift
//  「模型与网络」：把两件事放在一页，因为它们是同一件事的两半 ——
//  和谁说话（模型），以及怎么把话送出去（网络）。
//
//  这一页里没有一行是「我们的服务器」：接口地址、中继地址都由用户填，
//  留空也照样能用（模型留空 = 纯本地对话记录；中继留空 = 只走局域网）。
//

import SwiftUI

struct DYIMConnectSettingsScreen: View {
    @Environment(\.dyIMPresentation) private var presentation
    @Environment(\.colorScheme) private var scheme

    @State private var config = DYIMLLMStore.load()
    @State private var network = DYIMNetworkStore.load()
    @State private var apiKey = DYIMKeychain.apiKey()
    @State private var roomSecret = DYIMNetworkStore.roomSecret
    @State private var testState: TestState = .idle
    @State private var savedAt: Date?

    private enum TestState: Equatable {
        case idle, running, ok(String), failed(String)
    }

    var body: some View {
        Form {
            modelSection
            networkSection
            privacySection
        }
        .navigationTitle("模型与网络")
        .navigationBarTitleDisplayMode(.inline)
        .dyIMPresentation(scheme)
        .onDisappear(perform: persist)
        .accessibilityIdentifier("im.connect.settings")
    }

    // MARK: - 模型

    private var modelSection: some View {
        Section {
            TextField("接口地址（OpenAI 兼容）", text: $config.baseURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityIdentifier("im.llm.base")
            TextField("模型名", text: $config.model)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("im.llm.model")
            SecureField("密钥（存在 Keychain）", text: $apiKey)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("im.llm.key")
            TextField("系统提示", text: $config.systemPrompt, axis: .vertical)
                .lineLimit(2...4)
                .accessibilityIdentifier("im.llm.system")

            Button {
                persist()
                testConnection()
            } label: {
                HStack {
                    Text("测试连接")
                    Spacer()
                    switch testState {
                    case .idle: EmptyView()
                    case .running: ProgressView()
                    case .ok(let host): Label(host, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green).labelStyle(.titleAndIcon)
                    case .failed(let why): Label(why, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange).labelStyle(.titleAndIcon)
                    }
                }
            }
            .accessibilityIdentifier("im.llm.test")
        } header: {
            Text("模型（直连你自己的接口）")
        } footer: {
            Text("请求从这台设备直接发到你填的地址，不经过任何中转。密钥只存 Keychain，日志与错误文案里都不会出现它。")
        }
    }

    // MARK: - 网络

    private var networkSection: some View {
        Section {
            Toggle("局域网直连（同一 Wi-Fi 下自动发现）", isOn: $network.lanEnabled)
                .accessibilityIdentifier("im.net.lan")
            TextField("自建中继地址（ws:// 或 wss://，可留空）", text: $network.relayURL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityIdentifier("im.net.relay")
            TextField("房间", text: $network.room)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("im.net.room")
            SecureField("房间口令（至少 6 位，双方要一致）", text: $roomSecret)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("im.net.secret")
            TextField("设备名", text: $network.displayName)
                .accessibilityIdentifier("im.net.name")

            HStack {
                Text("连接")
                Spacer()
                Text(routeLabel)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("im.net.state")
            }
            Button(routeLabel == "未连接" ? "连接" : "重新连接") {
                persist()
                let runtime = DYIMNetworkRuntime.shared
                runtime.disconnect()
                runtime.connect()
            }
            .accessibilityIdentifier("im.net.connect")
        } header: {
            Text("网络（无中心服务器）")
        } footer: {
            Text("语气比较直：没有「我们的服务器」。同一 Wi-Fi 下走局域网直连；跨网络需要你自己部署一个中继（任意 VPS / 树莓派都行），它只转发密文。房间口令用于端到端加密，中继看不到内容。")
        }
    }

    private var routeLabel: String {
        let runtime = DYIMNetworkRuntime.shared
        switch (runtime.lanState, runtime.relayState) {
        case (.ready, _): return "局域网已连"
        case (_, .ready): return "中继已连"
        case (.failed(let why), _), (_, .failed(let why)): return "连不上：\(why)"
        case (.connecting, _), (_, .connecting): return "连接中…"
        default: return "未连接"
        }
    }

    // MARK: - 说明

    private var privacySection: some View {
        Section {
            LabeledContent("加密", value: "AES-GCM + HKDF")
            LabeledContent("密钥派生", value: "口令 + 房间名")
            LabeledContent("中继可见", value: "仅房间/设备名/密文")
            if let savedAt {
                LabeledContent("已保存", value: savedAt.formatted(date: .omitted, time: .shortened))
            }
        } header: {
            Text("这条链路上谁看得到什么")
        } footer: {
            Text("消息先在本机加密再出门；中继或同网段的旁观者只能看到「某设备往某房间发了一段密文」。")
        }
    }

    // MARK: - 动作

    private func persist() {
        DYIMLLMStore.save(config)
        DYIMKeychain.setAPIKey(apiKey)
        DYIMNetworkStore.save(network)
        DYIMNetworkStore.setRoomSecret(roomSecret)
        savedAt = Date()
    }

    private func testConnection() {
        testState = .running
        Task {
            do {
                var first = ""
                for try await piece in DYIMLLM(config: config, apiKey: apiKey)
                    .stream([DYIMLLMTurn(role: .user, text: "只回复两个字：收到")]) {
                    first += piece
                    break
                }
                testState = first.isEmpty ? .failed("没有返回内容") : .ok("通了：\(config.hostLabel)")
            } catch {
                testState = .failed((error as NSError).localizedDescription)
            }
        }
    }
}
