//
//  DYSourceCenterScreen.swift
//  数据源插件管理：一个源一行，三件事——能不能连、用哪套身份取、开不开。
//
//  为什么不做成一堆开关页：「源」是这个 App 的内容入口，
//  用户真正要知道的只有「它通不通」。所以每行就是一个状态点 + 一个测试键，
//  文字压到最少，剩下的问题（登录配置）点一次就展开。
//

import SwiftUI

enum DYSourcePreferenceStore {
    private static let prefix = "neox.sources.pref."

    static func load(_ id: String) -> DYSourcePreference {
        guard let data = UserDefaults.standard.data(forKey: prefix + id),
              let pref = try? JSONDecoder().decode(DYSourcePreference.self, from: data) else {
            return DYSourcePreference()
        }
        return pref
    }

    static func save(_ pref: DYSourcePreference, for id: String) {
        if let data = try? JSONEncoder().encode(pref) {
            UserDefaults.standard.set(data, forKey: prefix + id)
        }
    }
}

private enum DYSourceProbeState: Equatable {
    case idle
    case running
    case ok(milliseconds: Int)
    case failed(String)
}

struct DYSourceCenterScreen: View {
    @Environment(\.dyIMPresentation) private var presentation
    @Environment(\.colorScheme) private var scheme

    @State private var feed = DYMediaStore.load()
    @State private var probes: [String: DYSourceProbeState] = [:]
    @State private var account = DYIdentityStore.load()
    @State private var testingAll = false

    var body: some View {
        List {
            Section {
                identityRow
            } footer: {
                Text("匿名也能取数；登录只影响需要账号的来源。")
            }

            Section {
                ForEach(feed.sources) { source in
                    sourceRow(source)
                }
            } header: {
                HStack {
                    Text("数据源")
                    Spacer()
                    Button(testingAll ? "测试中…" : "全部测试") {
                        Task { await testAll() }
                    }
                    .font(.footnote)
                    .disabled(testingAll)
                    .accessibilityIdentifier("source.test.all")
                }
            } footer: {
                Text("\(feed.sources.filter { count(of: $0.id) > 0 }.count)/\(feed.sources.count) 个源本次有内容。")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("数据源")
        .navigationBarTitleDisplayMode(.inline)
        .dyIMPresentation(scheme)
        .accessibilityIdentifier("source.center")
    }

    private var identityRow: some View {
        HStack {
            Image(systemName: account.isSignedIn ? "person.crop.circle.fill" : "person.crop.circle")
                .foregroundStyle(presentation.color(.accent))
            VStack(alignment: .leading, spacing: 1) {
                Text(account.isSignedIn ? (account.nickname.isEmpty ? "已登录" : account.nickname) : "匿名身份")
                    .font(.system(size: 15, weight: .medium))
                Text(account.isSignedIn ? "凭证在本机钥匙串" : "设备指纹已生成")
                    .font(.system(size: 12))
                    .foregroundStyle(presentation.color(.subtitle))
            }
            Spacer()
            if account.isSignedIn {
                Button("退出") {
                    DYIdentityService.shared.signOut()
                    account = DYIdentityStore.load()
                }
                .font(.footnote)
                .accessibilityIdentifier("source.signout")
            }
        }
    }

    private func sourceRow(_ source: DYMediaSource) -> some View {
        let pref = DYSourcePreferenceStore.load(source.id)
        let state = probes[source.id] ?? .idle
        let count = count(of: source.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(dotColor(state: state, count: count))
                    .frame(width: 8, height: 8)
                Text(source.name)
                    .font(.system(size: 16))
                Spacer()
                Text("\(count)")
                    .font(.system(size: 13).monospacedDigit())
                    .foregroundStyle(presentation.color(.subtitle))
                Button {
                    Task { await test(source) }
                } label: {
                    Image(systemName: state == .running ? "hourglass" : "bolt.horizontal")
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("source.test.\(source.id)")
            }

            HStack(spacing: 12) {
                Toggle("启用", isOn: Binding(
                    get: { pref.enabled },
                    set: { newValue in
                        var updated = pref
                        updated.enabled = newValue
                        DYSourcePreferenceStore.save(updated, for: source.id)
                        feed = DYMediaStore.load()
                    }
                ))
                .labelsHidden()
                .accessibilityIdentifier("source.enable.\(source.id)")

                Picker("身份", selection: Binding(
                    get: { pref.preferAnonymous },
                    set: { newValue in
                        var updated = pref
                        updated.preferAnonymous = newValue
                        DYSourcePreferenceStore.save(updated, for: source.id)
                    }
                )) {
                    Text("匿名").tag(true)
                    Text("账号").tag(false)
                }
                .pickerStyle(.segmented)
                .frame(width: 132)
                .accessibilityIdentifier("source.auth.\(source.id)")

                Text(probeLabel(state))
                    .font(.system(size: 12))
                    .foregroundStyle(presentation.color(.subtitle))
                Spacer()
            }
        }
        .padding(.vertical, 2)
    }

    // MARK: - 连通性测试

    private func test(_ source: DYMediaSource) async {
        probes[source.id] = .running
        guard let raw = source.baseURL, let url = URL(string: raw) else {
            // 没有主机地址的源（例如本地目录）用「有没有内容」判断通不通
            probes[source.id] = count(of: source.id) > 0 ? .ok(milliseconds: 0)
                                                         : .failed("没有可测地址，且没有内容")
            return
        }
        var request = URLRequest(url: url)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 8
        let started = Date()
        do {
            let (_, response) = try await DYProxyStore.session().data(for: request)
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
                probes[source.id] = .failed("HTTP \(http.statusCode)")
            } else {
                probes[source.id] = .ok(milliseconds: elapsed)
            }
        } catch {
            probes[source.id] = .failed(shortReason(error))
        }
    }

    private func testAll() async {
        testingAll = true
        defer { testingAll = false }
        for source in feed.sources {
            await test(source)
        }
    }

    private func shortReason(_ error: Error) -> String {
        let ns = error as NSError
        switch ns.code {
        case NSURLErrorTimedOut: return "超时"
        case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost: return "解析不了"
        case NSURLErrorNotConnectedToInternet: return "没有网络"
        default: return ns.localizedDescription.prefix(24).description
        }
    }

    private func dotColor(state: DYSourceProbeState, count: Int) -> Color {
        switch state {
        case .ok: return .green
        case .failed: return .red
        case .running: return presentation.color(.subtitle)
        case .idle: return count > 0 ? presentation.color(.accent) : presentation.color(.separator)
        }
    }

    private func probeLabel(_ state: DYSourceProbeState) -> String {
        switch state {
        case .idle: return ""
        case .running: return "测试中"
        case .ok(let ms): return ms > 0 ? "\(ms) ms" : "通"
        case .failed(let reason): return reason
        }
    }

    private func count(of sourceID: String) -> Int {
        feed.items.filter { $0.sourceID == sourceID }.count
    }
}
