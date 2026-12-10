//
//  DYSourceCenterScreen.swift
//  数据源插件管理：一个源一行，三件事——能不能连、用哪套身份取、开不开。
//
//  为什么不做成一堆开关页：「源」是这个 App 的内容入口，
//  用户真正要知道的只有「它通不通」。所以每行就是一个状态点 + 一个测试键，
//  文字压到最少，剩下的问题（登录配置）点一次就展开。
//

import SwiftUI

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
    @ObservedObject private var remoteStore = DYRemoteSourceStore.shared
    /// 「添加外部源」表单
    @State private var addingRemote = false
    @State private var showLogin = false
    @State private var newName = ""
    @State private var newURL = ""
    @State private var newKind = "text"
    @State private var probeNote: (id: String, text: String, ok: Bool)?

    var body: some View {
        List {
            Section {
                identityRow
            } footer: {
                Text("匿名也能取数；登录只影响需要账号的来源。")
            }

            // 账号：登录合并进数据源（未登录时这里就是"去登录"的入口）
            Section {
                accountRow
            } header: {
                Text("账号")
            } footer: {
                Text("登录后才能取需要身份的内容（关注、收藏、私信）；匿名也能看公开内容。")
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

            // 外部源：一个地址 + 一份 JSON。加之前必须实测取得到条目（用户口径：验证过才收录）。
            Section {
                ForEach(remoteStore.sources) { source in
                    remoteRow(source)
                }
                Button {
                    addingRemote = true
                } label: {
                    Label("添加外部源", systemImage: "plus.circle")
                }
                .accessibilityIdentifier("source.remote.add")
            } header: {
                Text("外部源（自己加的地址）")
            } footer: {
                Text("填一个返回 JSON 列表的地址：外壳认 数组 / results / items，条目认 title / url / cover / summary / kind。"
                     + "加之前会先真取一次，取不到条目就不保存。")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background { DYDesign.GlassBackdrop() }
        .modifier(DYDesign.GlassBar())
        .navigationTitle("数据源")
        .navigationBarTitleDisplayMode(.inline)
        .dyIMPresentation(scheme)
        .accessibilityIdentifier("source.center")
        .sheet(isPresented: $showLogin) {
            DYBilibiliLoginScreen(onDone: {
                showLogin = false
                NotificationCenter.default.post(name: .dyAccountChanged, object: nil)
                feed = DYMediaStore.load()
            })
        }
        .sheet(isPresented: $addingRemote) {
            NavigationStack {
                List {
                    Section {
                        TextField("名字（例如：我的小说源）", text: $newName)
                            .accessibilityIdentifier("source.remote.name")
                        TextField("https://…（返回 JSON 列表）", text: $newURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .accessibilityIdentifier("source.remote.url")
                        Picker("默认分类", selection: $newKind) {
                            ForEach(DYMediaKind.allCases) { kind in
                                Text(kind.title).tag(kind.rawValue)
                            }
                        }
                        .accessibilityIdentifier("source.remote.kind")
                    } footer: {
                        Text("保存前会先真取一次；取不到条目就不保存（发现页里宁可少一个源，也不放一个点进去空的）。")
                    }
                    Section {
                        Button("测试并添加") { Task { await addRemote() } }
                            .accessibilityIdentifier("source.remote.save")
                    }
                }
                .navigationTitle("添加外部源")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { addingRemote = false }
                            .accessibilityIdentifier("source.remote.cancel")
                    }
                }
            }
        }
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

    /// 未接通的源：列出来 + 说清为什么（不然用户只会看到"这一项点了没用"）
    /// 账号行：未登录 = 登录入口；已登录 = 显示身份 + 退出
    @ViewBuilder
    private var accountRow: some View {
        let session = DYIdentityStore.load()
        if session.isSignedIn {
            HStack(spacing: 10) {
                Circle().fill(presentation.color(.accent)).frame(width: 28, height: 28)
                    .overlay(Text(String(session.nickname.prefix(1)))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white))
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.nickname.isEmpty ? "已登录" : session.nickname)
                        .font(DYDesign.Font.rowTitle)
                    Text("Bilibili 账号").font(DYDesign.Font.caption)
                        .foregroundStyle(presentation.color(.subtitle))
                }
                Spacer()
                Button("退出") {
                    var out = session
                    out.mode = .anonymous
                    out.cookies = [:]
                    DYIdentityStore.save(out)
                    NotificationCenter.default.post(name: .dyAccountChanged, object: nil)
                }
                .font(DYDesign.Font.caption)
                .foregroundStyle(DYDesign.Palette.danger)
                .accessibilityIdentifier("source.account.signout")
            }
            .accessibilityIdentifier("source.account.signedin")
        } else {
            Button {
                showLogin = true
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "person.crop.circle.badge.plus")
                    Text("登录 Bilibili 账号").font(DYDesign.Font.rowTitle)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
            }
            .accessibilityIdentifier("source.account.login")
        }
    }

    private func unwiredRow(_ id: String, reason: String) -> some View {
        HStack(spacing: 8) {
            Circle().fill(presentation.color(.subtitle)).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(id == "xiaohongshu" ? "小红书" : id).font(.system(size: 16))
                Text(reason).font(.system(size: 12)).foregroundStyle(presentation.color(.subtitle))
            }
            Spacer()
            Text("未接通").font(.system(size: 12)).foregroundStyle(presentation.color(.subtitle))
        }
        .accessibilityIdentifier("source.unwired.\(id)")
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

    private func remoteRow(_ source: DYRemoteSource) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(source.name).font(.system(size: 16))
                if source.builtin {
                    Text("内置").font(.system(size: 11))
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(presentation.color(.accent).opacity(0.15), in: Capsule())
                }
                Spacer()
                if let note = probeNote, note.id == source.id {
                    Text(note.text)
                        .font(.system(size: 12))
                        .foregroundStyle(note.ok ? .green : .red)
                }
                Button {
                    Task {
                        let result = await remoteStore.probe(source.url)
                        probeNote = (source.id, result.note, result.ok)
                    }
                } label: {
                    Image(systemName: "bolt.horizontal")
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("source.remote.test.\(source.id)")
                if !source.builtin {
                    Button(role: .destructive) {
                        remoteStore.remove(source)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("source.remote.remove.\(source.id)")
                }
            }
            Text(source.url)
                .font(.system(size: 12))
                .foregroundStyle(presentation.color(.subtitle))
                .lineLimit(1)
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

    private func addRemote() async {
        let result = await remoteStore.probe(newURL)
        guard result.ok else {
            probeNote = ("form", result.note, false)
            return
        }
        if let problem = remoteStore.add(name: newName, url: newURL, kindHint: newKind) {
            probeNote = ("form", problem, false)
            return
        }
        newName = ""; newURL = ""; newKind = "text"
        addingRemote = false
        feed = DYMediaStore.load()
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
