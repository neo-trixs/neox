//
//  DYProxySettingsScreen.swift
//  代理配置：一行一个端点，一个测速键，一个总开关。
//
//  文字尽量少：用户要知道的只有三件事——现在走哪条路、每条通不通、怎么加一条。
//

import NeoxCore
import SwiftUI

struct DYProxySettingsScreen: View {
    @Environment(\.dyIMPresentation) private var presentation
    @Environment(\.colorScheme) private var scheme

    @State private var config = DYProxyStore.load()
    @State private var probes = DYProxyStore.restoredProbes()
    @State private var testing: Set<String> = []
    @State private var adding = false
    @State private var newHost = ""
    @State private var newPort = ""
    @State private var newKind: DYProxyEndpoint.Kind = .http

    var body: some View {
        List {
            Section {
                Toggle("启用代理", isOn: Binding(
                    get: { config.allowProxy },
                    set: { value in
                        config.allowProxy = value
                        DYProxyStore.save(config)
                    }
                ))
                .accessibilityIdentifier("proxy.toggle")

                Text(DYProxySelection.explain(chosen: active,
                                              probes: probes,
                                              allowProxy: config.allowProxy))
                    .font(.footnote)
                    .foregroundStyle(presentation.color(.subtitle))
                    .accessibilityIdentifier("proxy.route")
            } footer: {
                Text("默认直连。代理能看到你要访问的地址，所以只有你主动打开才会走；直连永远保留当回退。")
            }

            Section {
                ForEach(config.endpoints) { endpoint in
                    row(endpoint)
                }
            } header: {
                Text("端点")
            }

            Section {
                Button(testing.isEmpty ? "全部测速" : "测速中…") {
                    Task { await testAll() }
                }
                .disabled(!testing.isEmpty)
                .accessibilityIdentifier("proxy.test.all")
                Button("手动添加") { adding.toggle() }
                    .accessibilityIdentifier("proxy.add")
            }

            if adding {
                Section("新增端点") {
                    TextField("主机（如 127.0.0.1）", text: $newHost)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("proxy.add.host")
                    TextField("端口", text: $newPort)
                        .keyboardType(.numberPad)
                        .accessibilityIdentifier("proxy.add.port")
                    Picker("类型", selection: $newKind) {
                        ForEach(DYProxyEndpoint.Kind.allCases, id: \.rawValue) { kind in
                            Text(kind.label).tag(kind)
                        }
                    }
                    .accessibilityIdentifier("proxy.add.kind")
                    Button("加入") { addEndpoint() }
                        .disabled(newHost.isEmpty || Int(newPort) == nil)
                        .accessibilityIdentifier("proxy.add.save")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("网络与代理")
        .navigationBarTitleDisplayMode(.inline)
        .dyIMPresentation(scheme)
        .accessibilityIdentifier("proxy.center")
    }

    private var active: DYProxyEndpoint? {
        DYProxySelection.pick(endpoints: config.endpoints, probes: probes,
                              allowProxy: config.allowProxy, directIsFine: true)
    }

    private func row(_ endpoint: DYProxyEndpoint) -> some View {
        let probe = probes[endpoint.id]
        return HStack(spacing: 8) {
            Circle()
                .fill(dotColor(endpoint: endpoint, probe: probe))
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(endpoint.label)
                    .font(.system(size: 15))
                Text(endpoint.display)
                    .font(.system(size: 11).monospaced())
                    .foregroundStyle(presentation.color(.subtitle))
            }
            Spacer()
            if let probe {
                Text(probe.isAlive ? "\(probe.milliseconds ?? 0) ms" : (probe.failure ?? "失败"))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(presentation.color(.subtitle))
            }
            if !endpoint.isDirect {
                Button {
                    Task { await test(endpoint) }
                } label: {
                    Image(systemName: testing.contains(endpoint.id) ? "hourglass" : "bolt.horizontal")
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("proxy.test.\(endpoint.id)")
                Button(role: .destructive) {
                    remove(endpoint)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("proxy.remove.\(endpoint.id)")
            }
        }
        .padding(.vertical, 1)
    }

    private func dotColor(endpoint: DYProxyEndpoint, probe: DYProxyProbe?) -> Color {
        if endpoint.isDirect { return presentation.color(.accent) }
        guard let probe else { return presentation.color(.separator) }
        return probe.isAlive ? .green : .red
    }

    private func test(_ endpoint: DYProxyEndpoint) async {
        testing.insert(endpoint.id)
        defer { testing.remove(endpoint.id) }
        let result = await DYProxyStore.probe(endpoint)
        probes[endpoint.id] = result
    }

    private func testAll() async {
        for endpoint in config.endpoints {
            await test(endpoint)
        }
    }

    private func addEndpoint() {
        guard let port = Int(newPort), !newHost.isEmpty else { return }
        let endpoint = DYProxyEndpoint(id: "custom-\(UUID().uuidString.prefix(6))",
                                       kind: newKind, host: newHost, port: port,
                                       label: "\(newKind.label) \(newHost):\(port)")
        config.endpoints.append(endpoint)
        DYProxyStore.save(config)
        newHost = ""; newPort = ""; adding = false
    }

    private func remove(_ endpoint: DYProxyEndpoint) {
        config.endpoints.removeAll { $0.id == endpoint.id }
        DYProxyStore.save(config)
        probes[endpoint.id] = nil
    }
}
