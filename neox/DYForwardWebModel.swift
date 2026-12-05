import SwiftUI
import WebKit
import CryptoKit


/// 由官网已加载的分享组件处理选人、登录、签名与视频卡片协议；不拼造私信请求。
@MainActor final class DYForwardWebModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    static let cachedNative = DYForwardWebModel(nativeOnly: true)
    @Published private(set) var accountScope = ""
    @Published var message = "正在打开抖音官方分享面板…"
    @Published var loading = true
    @Published var fullPage = false
    @Published var contacts: [DYForwardContact] = []
    @Published var loginRequired = false
    @Published var sending = false
    @Published var sendIssue: String?
    @Published private(set) var unconfirmedShares = Set<String>()
    @Published var pickerReady = false
    @Published var pickStatus = ""
    var pickerStyle: [String: Any]?
    var onPickSent: ((DYForwardContact) -> Void)?
    private var pickPending: (contact: DYForwardContact, id: UUID)?
    private var pickerApply: Task<Void, Never>?
    let nativeOnly: Bool
    let layoutFixture: Bool
    var expectedID = ""
    weak var web: WKWebView?
    var retainedWeb: WKWebView?
    private var preparationCancelled = false
    private var dispatched = false
    private var readyForSend = false
    private var bridgeFailed = false
    private var navigationGeneration = UUID()
    private var lastRemoteRefresh: Date?
    private var opening: Task<Void, Never>?
    init(nativeOnly: Bool = false) {
        self.nativeOnly = nativeOnly
        #if DEBUG && targetEnvironment(simulator)
        self.layoutFixture = nativeOnly && ProcessInfo.processInfo.environment["DOUDUO_FORWARD_LAYOUT_FIXTURE"] == "1"
        #else
        self.layoutFixture = false
        #endif
        super.init()
        #if DEBUG && targetEnvironment(simulator)
        if layoutFixture {
            contacts = (1...9).map { .init(id: "layout-fixture-\($0)", name: "合成测试\($0)", avatar: nil, kind: $0 == 9 ? 2 : 1) }
            if DYMessageFixture.enabled {
                contacts = [.init(id: "1|fixture-user-a", name: ProcessInfo.processInfo.environment["DOUDUO_FORWARD_LONG_NAMES"] == "1" ? "用于验证动态字体与两行截断的长联系人名称" : "青禾", avatar: nil, kind: 1),
                    .init(id: "2|fixture-group", name: "一起去看海", avatar: nil, kind: 2)]
                accountScope = DYMessageFixture.scope
            }
            loading = false; message = "合成布局测试（不会发送消息）"
        }
        #endif
    }

    func restorePeople(scope: String) {
        if accountScope != scope {
            stop(); web?.navigationDelegate = nil; retainedWeb = nil; web = nil
            navigationGeneration = UUID(); accountScope = scope
            readyForSend = false; bridgeFailed = false; sending = false; lastRemoteRefresh = nil; expectedID = ""
        }
        let cache = DYPeopleCache.shared
        cache.activate(scope: scope)
        if contacts != cache.contacts { contacts = cache.contacts }
        loading = !cache.hasContactsSnapshot
        message = cache.hasContactsSnapshot ? "已恢复朋友缓存，后台同步变化" : "正在加载分享联系人…"
        DYLiveModel.log("DDPEOPLE restore contacts=\(contacts.count) warm=\(retainedWeb != nil)")
        if nativeOnly, DYNativeChat.enabled, !layoutFixture {
            refreshNativeContacts(scope: scope)
            return
        }
        if let web, !sending {
            // 官网没有好友变更游标：温上下文仅本地差异扫描，最多每5分钟后台校准一次来源快照。
            if lastRemoteRefresh.map({ Date().timeIntervalSince($0) >= 300 }) ?? true { web.reload() }
            else { openPanel() }
        }
    }
    private struct Snapshot: Decodable {
        let state: String; let items: [DYForwardContact]
        let isDelta: Bool?; let removed: [String]?; let revision: String?
    }
    private var nativeLoad: Task<Void, Never>?
    private var nativeConversationIDs: [String: String] = [:]
    private func refreshNativeContacts(scope: String) {
        nativeLoad?.cancel()
        nativeLoad = Task { [weak self] in
            let t0 = Date()
            do {
                let all = try await DYNativeIM.shared.loadConversations(maxPages: 10)
                guard let self, !Task.isCancelled, self.accountScope == scope else { return }
                let list = all.filter { !$0.hiddenInMainList && ($0.type == 1 || $0.type == 2) && !$0.onlySystem }
                    .sorted { ($0.last?.createdMS ?? 0) > ($1.last?.createdMS ?? 0) }
                var users: [String: DYIMUser] = [:]
                if let bridge = DouyinBridge.primary {
                    users = await DYNativeIM.shared.users(list.filter { $0.type == 1 }.map { ($0.peerUID, $0.peerSec) }, bridge: bridge)
                } else {
                    for c in list where c.type == 1 { if let u = DYNativeIM.shared.cachedUser(uid: c.peerUID) { users[String(c.peerUID)] = u } }
                }
                guard !Task.isCancelled, self.accountScope == scope else { return }
                var ids: [String: String] = [:]
                let rows: [DYForwardContact] = list.compactMap { c in
                    let u = users[String(c.peerUID)]
                    let name = c.type == 1 ? (u?.name ?? "") : (c.name.isEmpty ? "群聊" : c.name)
                    guard !name.isEmpty else { return nil }
                    let id = "\(c.type)|" + (c.type == 1 ? String(c.peerUID) : c.id)
                    ids[id] = c.id
                    return DYForwardContact(id: id, name: name, avatar: c.type == 1 ? u?.avatar : (c.avatar.isEmpty ? nil : c.avatar),
                                            kind: c.type, secUid: c.type == 1 ? (c.peerSec.isEmpty ? u?.sec : c.peerSec) : nil)
                }
                self.nativeConversationIDs = ids
                let cache = DYPeopleCache.shared
                cache.mergeContacts(rows, scope: scope, complete: false)
                self.contacts = cache.contacts
                self.loading = false; self.loginRequired = false
                if !self.sending { self.message = self.contacts.isEmpty ? "还没有可转发的私信朋友" : "选择朋友转发当前作品" }
                DYLiveModel.log("DDFORWARD native-list n=\(rows.count) groups=\(rows.filter { $0.kind == 2 }.count) convs=\(all.count) ms=\(Int(Date().timeIntervalSince(t0) * 1000))")
            } catch {
                guard let self, !Task.isCancelled, self.accountScope == scope else { return }
                self.loading = false
                if case DYIMError.noLogin = error {
                    self.loginRequired = true
                    self.message = "请先登录抖音，再选择朋友"
                } else {
                    self.message = self.contacts.isEmpty ? "朋友列表加载失败，请稍后重试" : "已显示朋友缓存"
                }
                DYLiveModel.log("DDFORWARD native-list fail \(error.localizedDescription)")
            }
        }
    }
    func send(to contact: DYForwardContact, itemURL: URL, note: String = "") async -> DYForwardReceipt? {
        #if DEBUG && targetEnvironment(simulator)
        if layoutFixture && DYMessageFixture.enabled && ProcessInfo.processInfo.environment["DOUDUO_SHARE_LAYOUT"] == "1" {
            guard !sending, contacts.contains(contact) else { return nil }
            sending = true; preparationCancelled = false; dispatched = false
            defer { sending = false; dispatched = false }
            let delay = ProcessInfo.processInfo.environment["DOUDUO_SHARE_DELAY"]
            dispatched = delay == "dispatched"
            try? await Task.sleep(for: .milliseconds(delay == nil ? 350 : 5000))
            guard !preparationCancelled, !Task.isCancelled else { return nil }
            dispatched = true
            return DYForwardReceipt(state: "sent", source: "callback", contact: contact,
                workID: itemURL.lastPathComponent, accountScope: DYMessageFixture.scope)
        }
        #endif
        guard !layoutFixture else { message = "合成布局测试：未发送任何消息"; return nil }
        guard !sending, !requiresVerification(contact, itemURL: itemURL), contacts.contains(where: { $0.id == contact.id }) else { return nil }
        let account = accountScope, target = itemURL.lastPathComponent
        var confirmed = false
        sendIssue = nil
        preparationCancelled = false; dispatched = false
        sending = true; message = "正在准备转发…"
        defer { if accountScope == account { sending = false; dispatched = false; if !confirmed { sendIssue = message } } }
        await DYMessageCache.shared.prepare()
        guard DYMessageCache.shared.accountScope == account else { message = "登录账号已变化，尚未发送，请重新打开分享"; return nil }
        let deadline = Date().addingTimeInterval(15)
        while web == nil && Date() < deadline {
            guard !Task.isCancelled, !preparationCancelled, accountScope == account else { return nil }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard let web, accountScope == account else { return nil }
        // A navigation to this work may already be in flight. Do not restart it.
        if expectedID != target {
            readyForSend = false; bridgeFailed = false; loginRequired = false; expectedID = target
            web.load(URLRequest(url: itemURL))
        }
        while !readyForSend && Date() < deadline && !loginRequired && !bridgeFailed {
            guard !Task.isCancelled, !preparationCancelled, accountScope == account, expectedID == target else { return nil }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard !Task.isCancelled, !preparationCancelled, accountScope == account, expectedID == target else { return nil }
        guard readyForSend else { message = loginRequired ? "请先登录抖音，尚未发送" : "转发组件尚未就绪，尚未发送，请稍后重试"; return nil }
        dispatched = true
        message = "正在发送，请稍候…可关闭面板"
        do {
            let raw = try await web.callAsyncJavaScript(
                "return JSON.stringify(await window.__ddNativeForward.send(expected, recipient, note));",
                arguments: ["expected": expectedID, "recipient": contact.id, "note": note], contentWorld: .page) as? String
            guard accountScope == account, expectedID == target else { return nil }
            let data = raw?.data(using: .utf8)
            let response = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
            if ["unconfirmed", "note-rejected", "note-unconfirmed"].contains(response?["state"] ?? "unconfirmed") {
                unconfirmedShares.insert(account + "|" + target + "|" + contact.id)
            }
            switch response?["state"] {
            case "sent":
                if let receipt = DYForwardReceipt(state: response?["state"], source: response?["source"], contact: contact,
                    workID: target, accountScope: account) {
                    confirmed = true
                    message = "分享成功"
                    return receipt
                }
                message = "发送未确认，请到抖音消息核对，勿重复发送"
            case "note-unavailable": message = "捎句话暂不可用，尚未发送，请稍后重试或清空附言"
            case "note-rejected": message = "视频已分享，但捎句话未发送成功，请到消息中核对，勿重复分享"
            case "note-unconfirmed": message = "视频已分享，捎句话发送结果未确认，请到消息中核对，勿重复分享"
            case "rejected": message = "抖音未接受本次转发，请到消息中核对"
            case "missing-recipient" where contact.kind == 2: message = "这个群暂时只能在抖音 App 里转发，尚未发送"
            case "not-ready", "wrong-work", "missing-recipient": message = "当前作品或朋友列表已变化，请重新打开转发"
            default: message = "发送未确认，请到抖音消息核对，勿重复发送"
            }
            DYLiveModel.log("DDFORWARD send=\(response?["state"] ?? "unconfirmed") kind=\(contact.kind) source=\(response?["source"] ?? "unknown") elapsed_ms=\(response?["elapsed_ms"] ?? "unknown")")
        } catch {
            guard accountScope == account, expectedID == target else { return nil }
            message = "发送未确认，请到抖音消息核对，勿重复发送"
            unconfirmedShares.insert(account + "|" + target + "|" + contact.id)
            let failure = error as NSError
            DYLiveModel.log("DDFORWARD send=unconfirmed source=webkit code=\(failure.code)")
        }
        return nil
    }

    func requiresVerification(_ contact: DYForwardContact, itemURL: URL) -> Bool {
        unconfirmedShares.contains(accountScope + "|" + itemURL.lastPathComponent + "|" + contact.id)
    }

    /// Closing cancels only preparation. An accepted request remains tracked and is never retried.
    func cancelPreparation() {
        guard sending, !dispatched else { return }
        preparationCancelled = true
        message = "已取消，尚未发送"
    }

    func stop() { cancelPreparation(); opening?.cancel(); opening = nil; web?.stopLoading() }
    /// 温启动：网页仍在上一条作品且分享组件已就绪，只做一次差异扫描，不重新加载页面。
    func warmPanel() {
        guard let web, web.url?.lastPathComponent == expectedID else { return }
        openPanel()
    }
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        navigationGeneration = UUID(); readyForSend = false; bridgeFailed = false; opening?.cancel()
        pickerReady = false
    }
    @Published var pickerCount = -1
    static var pickerFixture: Bool {
        #if DEBUG && targetEnvironment(simulator)
        ProcessInfo.processInfo.environment["DOUDUO_PICKER_FIXTURE"] == "1"
        #else
        false
        #endif
    }
    func searchPicker(_ q: String) {
        guard let web else { return }
        Task {
            let ok = (try? await web.callAsyncJavaScript("return window.__ddPicker ? window.__ddPicker.search(q) : false;",
                                                         arguments: ["q": q], contentWorld: .page) as? Bool) ?? false
            DYLiveModel.log("DDPICK search len=\(q.count) ok=\(ok)")
        }
    }
    func applyPicker() {
        pickerApply?.cancel()
        guard let style = pickerStyle, let web, !fullPage else { return }
        let generation = navigationGeneration, work = expectedID
        pickerApply = Task { [weak self, weak web] in
            // 网页容器可能先出现，好友行稍后才填入；独立等到网页完成，不依赖缓存扫描回调。
            let maxAttempts = 80
            for attempt in 0..<maxAttempts {
                guard let self, !Task.isCancelled, let web, self.web === web,
                      self.navigationGeneration == generation, self.expectedID == work,
                      web.url?.lastPathComponent == work else { return }
                let n = (try? await web.callAsyncJavaScript("return window.__ddPicker ? window.__ddPicker.apply(cfg) : -1;",
                                                             arguments: ["cfg": style], contentWorld: .page) as? Int) ?? -2
                guard !Task.isCancelled, self.web === web, self.navigationGeneration == generation,
                      self.expectedID == work, web.url?.lastPathComponent == work else { return }
                if n > 0 || attempt == maxAttempts - 1 { DYLiveModel.log("DDPICK apply n=\(n) attempt=\(attempt)") }
                if n > 0 { self.pickerReady = true; return }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }
    }
    private struct PickEvent: Decodable { let k: String; let uid: String?; let name: String?; let text: String?; let trusted: Bool?; let total: String? }
    func pickEvent(_ raw: String) {
        guard let e = raw.data(using: .utf8).flatMap({ try? JSONDecoder().decode(PickEvent.self, from: $0) }) else { return }
        switch e.k {
        case "focus":
            DYLiveModel.log("DDPICK webfocus \(e.text ?? "")")
        case "count":
            let n = Int(e.text ?? "") ?? -1
            if n != pickerCount { DYLiveModel.log("DDPICK count=\(n) total=\(e.total ?? "-")") }
            pickerCount = n
        case "tap":
            let uid = e.uid ?? "", name = e.name ?? ""
            DYLiveModel.log("DDPICK tap trusted=\(e.trusted ?? false) kind=\(contacts.first { $0.id.hasSuffix("|" + uid) }?.kind ?? 0)")
            guard !uid.isEmpty else { return }
            let contact = contacts.first { $0.id.hasSuffix("|" + uid) } ?? DYForwardContact(id: "1|" + uid, name: name, avatar: nil, kind: 1)
            let token = UUID()
            pickPending = (contact, token)
            pickStatus = "正在发送给\(contact.name)…"
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(12))
                guard let self, self.pickPending?.id == token else { return }
                self.pickPending = nil
                self.pickStatus = "已点发送，暂未收到抖音的结果"
                DYLiveModel.log("DDPICK result=timeout")
            }
        case "text":
            guard let pending = pickPending, let text = e.text else { return }
            if text.count <= 12 { DYLiveModel.log("DDPICK text=\(text)") }
            if text.range(of: "分享成功|发送成功|已分享|已发送", options: .regularExpression) != nil {
                pickPending = nil
                pickStatus = "已发送给\(pending.contact.name)"
                DYLiveModel.log("DDPICK result=sent")
                onPickSent?(pending.contact)
            } else if text.range(of: "失败|异常|频繁|重试|请登录|重新登录", options: .regularExpression) != nil {
                pickPending = nil
                pickStatus = "发送失败：\(text)"
                DYLiveModel.log("DDPICK result=fail")
            }
        default: break
        }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if Self.pickerFixture { loading = false; applyPicker(); return }
        guard webView.url?.lastPathComponent == expectedID else {
            DYLiveModel.log("DDFORWARD finish-mismatch url=\(webView.url?.path ?? "-") expected=\(expectedID.suffix(6))")
            return
        }
        lastRemoteRefresh = Date(); openPanel()
    }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { fail() }
    }
    private func fail() {
        DYLiveModel.log("DDFORWARD web-fail url=\(web?.url?.path ?? "-")")
        readyForSend = false; bridgeFailed = true; loading = false
        message = contacts.isEmpty ? "官网加载失败，请关闭后重试" : "已显示朋友缓存，后台同步暂时失败"
    }
    func toggleFullPage() {
        fullPage.toggle()
        if fullPage {
            opening?.cancel()
            web?.evaluateJavaScript("document.getElementById('dd-forward-focus')?.remove()")
            message = "抖音官网：请核对朋友后再发送"
            loading = false
        } else { openPanel() }
    }
    private var captchaAsked = false
    private func onCaptchaPage() async -> Bool {
        guard let web else { return false }
        let title = (try? await web.evaluateJavaScript("document.title") as? String) ?? ""
        return title.contains("验证码")
    }
    private func passCaptcha(generation: UUID, account: String, work: String) async {
        guard let url = web?.url, !captchaAsked else {
            loading = false; readyForSend = false; bridgeFailed = true
            message = "抖音要求安全验证，请稍后再试"
            DYLiveModel.log("DDFORWARD captcha skip asked=\(captchaAsked)")
            return
        }
        captchaAsked = true
        message = "抖音要求先完成安全验证"
        DYLiveModel.log("DDFORWARD captcha present")
        var lastReload = Date()
        let ok = await DYCaptchaPage.run(url: url, reason: "读取转发朋友", probe: { [weak self] in
            guard let self, let web = self.web else { return false }
            if await self.onCaptchaPage() {
                if !web.isLoading, Date().timeIntervalSince(lastReload) > 8 { lastReload = Date(); web.reload() }
                return false
            }
            let n = (try? await web.evaluateJavaScript("document.querySelectorAll('[data-e2e]').length") as? Int) ?? 0
            return n > 0
        })
        DYLiveModel.log("DDFORWARD captcha ok=\(ok)")
        guard navigationGeneration == generation, accountScope == account, expectedID == work else { return }
        if ok {
            if await onCaptchaPage() { web?.reload() }
            openPanel()
        } else {
            loading = false; readyForSend = false; bridgeFailed = true
            message = "需要先完成抖音安全验证才能读取朋友"
        }
    }
    private func openPanel() {
        opening?.cancel()
        guard !fullPage else { return }
        loading = nativeOnly ? !DYPeopleCache.shared.hasContactsSnapshot : true
        loginRequired = false; bridgeFailed = false
        if !sending { message = nativeOnly && !contacts.isEmpty ? "已显示朋友缓存，后台同步变化" : nativeOnly ? "正在加载分享联系人…" : "正在打开抖音官方分享面板…" }
        let generation = navigationGeneration, account = accountScope, work = expectedID
        DYLiveModel.log("DDFORWARD open-start work=\(work.suffix(6)) web=\(web != nil) inWindow=\(web?.window != nil) url=\(web?.url?.path ?? "-") scope=\(account.isEmpty ? "empty" : "ok") cache=\(DYPeopleCache.shared.scope == account)")
        opening = Task { [weak self] in
            var lastState = ""
            var startedPicker = false
            for round in 0..<80 {
                guard !Task.isCancelled, let self, let web = self.web,
                      self.navigationGeneration == generation, self.accountScope == account, self.expectedID == work else {
                    DYLiveModel.log("DDFORWARD open-abort round=\(round) cancelled=\(Task.isCancelled) web=\(self?.web != nil) gen=\(self?.navigationGeneration == generation) scope=\(self?.accountScope == account) work=\(self?.expectedID == work)")
                    return
                }
                let t0 = CACurrentMediaTime()
                let raw = try? await web.evaluateJavaScript(Self.openPanelJS) as? String
                let ms = Int((CACurrentMediaTime() - t0) * 1000)
                let state = raw.flatMap { $0.data(using: .utf8) }.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }?["state"] ?? "nil"
                if state != lastState || ms > 1500 {
                    DYLiveModel.log("DDFORWARD open-state round=\(round) state=\(state) jsMs=\(ms) url=\(web.url?.path ?? "-") inWindow=\(web.window != nil)")
                    lastState = state
                }
                if state != "ready", state != "login", round % 3 == 2, await self.onCaptchaPage() {
                    await self.passCaptcha(generation: generation, account: account, work: work)
                    return
                }
                if let raw,
                   let data = raw.data(using: .utf8),
                   let response = try? JSONSerialization.jsonObject(with: data) as? [String: String],
                   let state = response["state"], state == "ready" || state == "login" {
                    guard !Task.isCancelled, self.navigationGeneration == generation, self.accountScope == account, self.expectedID == work else { return }
                    if self.nativeOnly {
                        guard web.url?.lastPathComponent == work else { return }
                        if state == "login" {
                            DYLiveModel.log("DDFORWARD native login-required")
                            self.readyForSend = false; self.loginRequired = true; self.loading = false
                            self.message = self.contacts.isEmpty ? "登录抖音后显示可转发的朋友" : "已显示朋友缓存，登录抖音后可转发"
                            return
                        }
                        // 网页直接显示好友行，不需要等待原生缓存扫描或回执组件就绪。
                        if !startedPicker {
                            startedPicker = true
                            self.applyPicker()
                        }
                        let json = try? await web.callAsyncJavaScript("return JSON.stringify(window.__ddNativeForward.read(expected, true));", arguments: ["expected": work], contentWorld: .page) as? String
                        let parsed = json.flatMap { $0.data(using: .utf8) }.flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
                        if parsed?.state != lastState {
                            DYLiveModel.log("DDFORWARD read state=\(parsed?.state ?? (json == nil ? "js-nil" : "decode-fail")) items=\(parsed?.items.count ?? -1)")
                            lastState = parsed?.state ?? "nil"
                        }
                        if let snapshot = parsed,
                           snapshot.state == "ready" || snapshot.state == "empty" {
                            guard !Task.isCancelled, self.navigationGeneration == generation, self.accountScope == account, self.expectedID == work else { return }
                            let cache = DYPeopleCache.shared
                            guard cache.scope == account else { DYLiveModel.log("DDFORWARD drop scope-mismatch"); return }
                            if snapshot.isDelta == true, let removed = snapshot.removed, !removed.isEmpty {
                                let deleted = Set(removed)
                                cache.mergeContacts(cache.contacts.filter { !deleted.contains($0.id) } + snapshot.items, scope: account, complete: true)
                            } else {
                                cache.mergeContacts(snapshot.items, scope: account, complete: snapshot.isDelta != true && !self.nativeOnly)
                            }
                            if self.contacts != cache.contacts { self.contacts = cache.contacts }
                            self.loginRequired = false; self.loading = false; self.readyForSend = true
                            if !self.sending { self.message = self.contacts.isEmpty ? "官网暂无可读取的分享联系人" : "选择朋友转发当前作品" }
                            if let revision = snapshot.revision {
                                _ = try? await web.callAsyncJavaScript("return window.__ddNativeForward.ack(revision);", arguments: ["revision": revision], contentWorld: .page)
                            }
                            guard !Task.isCancelled, self.navigationGeneration == generation, self.accountScope == account, self.expectedID == work else { return }
                            self.captchaAsked = false
                            if !self.pickerReady { self.applyPicker() }
                            DYLiveModel.log("DDFORWARD native-contacts=\(self.contacts.count) groups=\(self.contacts.filter { $0.kind == 2 }.count) changed=\(snapshot.items.count) webGroups=\(snapshot.items.filter { $0.kind == 2 }.count) removed=\(snapshot.removed?.count ?? 0)")
                            return
                        }
                    } else {
                        self.loading = false
                        self.message = state == "login" ? "请先在下方登录抖音，再选择朋友" : "使用抖音官方分享面板；请核对朋友后再发送"
                        DYLiveModel.log("DDFORWARD panel=\(state)")
                        return
                    }
                }
                try? await Task.sleep(for: .milliseconds(350))
            }
            guard !Task.isCancelled, let self, self.navigationGeneration == generation, self.accountScope == account, self.expectedID == work else { return }
            if let diag2 = try? await self.web?.evaluateJavaScript("JSON.stringify({ready:document.readyState,title:document.title.slice(0,30),n:document.querySelectorAll('[data-e2e]').length,scripts:document.scripts.length,bodyLen:document.body?document.body.innerHTML.length:-1,text:document.body?document.body.innerText.slice(0,120):'',vw:innerWidth,vh:innerHeight,vis:document.visibilityState})") as? String {
                DYLiveModel.log("DDFORWARD page=\(diag2) webFrame=\(Int(self.web?.frame.width ?? -1))x\(Int(self.web?.frame.height ?? -1)) inWindow=\(self.web?.window != nil) loading=\(self.web?.isLoading ?? false)")
            }
            if let diag = try? await self.web?.evaluateJavaScript("JSON.stringify({path:location.pathname,entries:[...document.querySelectorAll('[data-e2e]')].map(e=>e.getAttribute('data-e2e')).filter(s=>/share/.test(s)),props:(()=>{const e=document.querySelector('[data-e2e=video-player-share]');const k=e&&Object.keys(e).find(k=>k.startsWith('__reactProps'));return k?Object.keys(e[k]):[]})(),panel:!!document.querySelector('[data-e2e=video-share-container]')})") as? String {
                DYLiveModel.log("DDFORWARD diag=\(diag)")
            }
            guard !Task.isCancelled, self.navigationGeneration == generation, self.accountScope == account else { return }
            self.loading = false; self.readyForSend = false; self.bridgeFailed = true
            self.message = self.nativeOnly ? (self.contacts.isEmpty ? "朋友同步暂未就绪，请稍后重试" : "已显示朋友缓存，后台同步暂未完成") : "暂未打开官网分享面板，可点“完整官网”手动打开"
            DYLiveModel.log("DDFORWARD panel=unavailable")
        }
    }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, ["http", "https", "about", "blob", "data"].contains(url.scheme?.lowercased() ?? "") else {
            decisionHandler(.cancel); return
        }
        decisionHandler(WKNavigationActionPolicy(rawValue: WKNavigationActionPolicy.allow.rawValue + 2) ?? .allow)
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url,
           ["http", "https"].contains(url.scheme?.lowercased() ?? "") { webView.load(URLRequest(url: url)) }
        return nil
    }

    /// Discover the same loaded adapter and text builder used by the website.
    /// Module identifiers change between deployments; ambiguous shapes fail closed.
    static let officialRuntimeJS = #"""
    (() => {
      if (window.__ddOfficialIM) return;
      let runtime;
      window.__ddOfficialIM = () => {
        try {
          if (!runtime) {
            const chunks = window.webpackChunkdouyin_web;
            if (!Array.isArray(chunks)) return null;
            chunks.push([['dd-forward-' + Date.now()], {}, loader => { runtime = loader; }]);
          }
          if (!runtime?.m) return null;
          const modules = Object.entries(runtime.m);
          const adapterModules = modules.filter(([, factory]) => {
            const source = String(factory);
            return source.includes('"getConversationByIdWithOnlineAsync"') && source.includes('"sendMessage"') && source.includes('"openConversation"');
          });
          if (adapterModules.length !== 1) return null;
          const adapter = Object.values(runtime(adapterModules[0][0])).find(value =>
            typeof value?.sendMessage === 'function' && typeof value?.openConversation === 'function' &&
            typeof value?.getConversationByIdWithOnlineAsync === 'function');
          if (!adapter) return null;
          const builderModules = modules.filter(([, factory]) => {
            const source = String(factory);
            return source.includes('mention_users') && source.includes('textExtra') && source.includes('AWEME_TEXT') && source.includes('referenceHint');
          });
          const builders = builderModules.flatMap(([id]) => Object.values(runtime(id))).filter(value =>
            typeof value === 'function' && String(value).includes('mention_users') && String(value).includes('textExtra') && String(value).includes('AWEME_TEXT'));
          return {adapter, buildText: builders.length === 1 ? builders[0] : null};
        } catch (_) { return null; }
      };
    })();
    """#

    /// 原生层只读官网联系人；发送复用官网ShareeList.confirmSharee及其业务回执。
    static let nativeBridgeJS = officialRuntimeJS + #"""
    (() => {
      const identifier = value => {
        if (typeof value === 'number' && !Number.isSafeInteger(value)) return null;
        if (typeof value === 'string' || typeof value === 'number' || typeof value === 'bigint') return String(value);
        return null;
      };
      const kind = user => user.type === 2 || user.type === 'group' ? 2 : 1;
      const key = user => { const id = identifier(user.uid); return id ? kind(user) + '|' + id : null; };
      function inspect(expected) {
        if (location.hostname !== 'www.douyin.com' || location.pathname.replace(/\/$/, '') !== '/video/' + expected) return {state: 'wrong-work'};
        const panel = document.querySelector('[data-e2e="video-share-container"]');
        if (!panel) return {state: 'not-ready'};
        if (/登录后分享|扫码登录|登录其他账号/.test(panel.textContent || '')) return {state: 'login'};
        const fiberKey = Object.keys(panel).find(k => k.startsWith('__reactFiber') || k.startsWith('__reactInternalInstance'));
        let root = fiberKey && panel[fiberKey];
        if (root) {
          let top = root, depth = 0;
          while (top.return && depth++ < 100) top = top.return;
          if (top.stateNode?.current && top.stateNode.current !== top && root.alternate) root = root.alternate;
        }
        const stack = root ? [root] : [], seen = new Set();
        let store = null, list = null, confirm = null;
        while (stack.length && seen.size < 5000) {
          const node = stack.pop(); if (!node || seen.has(node)) continue; seen.add(node);
          const p = node.memoizedProps || {};
          if (p.shareStore && p.shareStore.awemeInfo) store = p.shareStore;
          if (Array.isArray(p.value?.mixedList)) list = p.value.mixedList;
          // ShareeList给行组件的同名包装会吞掉第四参；只选拥有业务回执的列表层。
          if (typeof p.confirmSharee === 'function' && typeof p.closeBoard === 'function' &&
              typeof p.handleShareSuccess === 'function' && typeof p.handleShareError === 'function') confirm = p.confirmSharee;
          if (node.child) stack.push(node.child);
          if (node !== root && node.sibling) stack.push(node.sibling);
        }
        if (!store || !list || !confirm) return {state: 'not-ready'};
        if (identifier(store.awemeInfo.awemeId) !== expected) return {state: 'wrong-work'};
        return {state: list.length ? 'ready' : 'empty', store, list, confirm};
      }
      let peopleBaseline = new Map(), peopleHasBaseline = false, peopleSequence = 0, peoplePending = null;
      const peopleNonce = Date.now() + '-' + Math.random();
      window.__ddNativeForward = {
        read(expected, incremental = false) {
          const snapshot = inspect(expected), items = [], seen = new Set();
          for (const user of snapshot.list || []) {
            const id = key(user), name = user.remark_name || user.nickname;
            if (!id || seen.has(id) || typeof name !== 'string' || !name.trim()) continue;
            seen.add(id);
            const avatar = user.avatar_thumb?.url_list?.[0];
            items.push({id, name, avatar: typeof avatar === 'string' ? avatar : null, kind: kind(user), secUid: typeof user.sec_uid === 'string' ? user.sec_uid : null});
          }
          if (!incremental || !['ready','empty'].includes(snapshot.state)) return {state: snapshot.state, items};
          const current = new Map(items.map(row => [row.id, JSON.stringify(row)]));
          const changed = peopleHasBaseline ? items.filter(row => peopleBaseline.get(row.id) !== current.get(row.id)) : items;
          const removed = peopleHasBaseline ? [...peopleBaseline.keys()].filter(id => !current.has(id)) : [];
          const revision = peopleNonce + ':' + (++peopleSequence);
          peoplePending = {revision, rows: current};
          return {state: snapshot.state, items: changed, removed, isDelta: peopleHasBaseline, revision};
        },
        ack(revision) {
          if (!peoplePending || peoplePending.revision !== revision) return false;
          peopleBaseline = peoplePending.rows; peopleHasBaseline = true; peoplePending = null;
          return true;
        },
        async send(expected, recipient, note = '') {
          let snapshot = inspect(expected), user = null;
          for (let attempt = 0; attempt < 40; attempt++) {
            if (snapshot.state === 'ready') user = snapshot.list.find(row => key(row) === recipient) || null;
            if (user || !['ready', 'not-ready', 'empty'].includes(snapshot.state)) break;
            await new Promise(resolve => setTimeout(resolve, 200));
            snapshot = inspect(expected);
          }
          if (snapshot.state !== 'ready') return {state: snapshot.state};
          if (!user) return {state: 'missing-recipient'};
          if (typeof note !== 'string') return {state: 'note-unavailable'};
          const hasNote = !!note.trim(), official = hasNote ? window.__ddOfficialIM?.() : null;
          let textMessage;
          if (hasNote) {
            if (!official?.buildText) return {state: 'note-unavailable'};
            try { textMessage = official.buildText({text: note}); } catch (_) { return {state: 'note-unavailable'}; }
            try {
              if (!textMessage || JSON.parse(textMessage.content).text !== note) return {state: 'note-unavailable'};
            } catch (_) { return {state: 'note-unavailable'}; }
          }
          const videoResult = await new Promise(resolve => {
            let complete = false;
            const started = Date.now();
            const finish = (state, source) => {
              if (complete) return;
              complete = true; clearTimeout(timer);
              resolve({state, source, elapsed_ms: String(Date.now() - started)});
            };
            const timer = setTimeout(() => finish('unconfirmed', 'timeout'), 20000);
            try {
              const pending = snapshot.confirm(user, kind(user) === 2 ? 'group' : 'user', snapshot.list,
                response => finish(response?.success === true ? 'sent' : response?.success === false ? 'rejected' : 'unconfirmed', 'callback'));
              // 精确列表层的第四参由官方afterSend/onSendFinished调用，兼容新旧SDK。
              // Promise完成只代表函数返回，不是发送成功。
              Promise.resolve(pending).catch(() => finish('unconfirmed', 'exception'));
            } catch (e) { finish('unconfirmed', 'exception'); }
          });
          if (videoResult.state !== 'sent' || !hasNote) return videoResult;
          // Optional note follows the confirmed video via the same official IM
          // adapter. Never repeat the video if the note fails or times out.
          return await new Promise(resolve => {
            let complete = false;
            const finish = (state, source) => {
              if (complete) return;
              complete = true; clearTimeout(timer); resolve({state, source});
            };
            const timer = setTimeout(() => finish('note-unconfirmed', 'timeout'), 20000);
            try {
              const target = kind(user) === 2 ? {conversationId: identifier(user.uid)} : {uid: identifier(user.uid)};
              const pending = official.adapter.sendMessage({...target, conversationType: kind(user), messageInfo: textMessage,
                options: {enter_method: 'share_board', beforeSend: () => {}, afterSend: result => {
                  const success = result?.[0]?.[0]?.res?.success;
                  finish(success === true ? 'sent' : success === false ? 'note-rejected' : 'note-unconfirmed', 'callback');
                }}});
              Promise.resolve(pending).catch(() => finish('note-unconfirmed', 'exception'));
            } catch (_) { finish('note-unconfirmed', 'exception'); }
          });
        }
      };
    })()
    """#

    static let pickerJS = #"""
    (() => {
      if (window.__ddPicker) return;
      const post = (k, extra) => { try { window.webkit.messageHandlers.ddPick.postMessage(JSON.stringify(Object.assign({k}, extra || {}))); } catch (_) {} };
      let cfg = null, pending = null, watching = null, timer = null, query = '';
      const css = c => `
        html, body { background: transparent !important; overflow: hidden !important; }
        body * { visibility: hidden !important; }
        [data-dd-panel], [data-dd-panel] * { visibility: visible !important; }
        [data-dd-panel] [data-dd-hide] { display: none !important; }
        [data-dd-panel] { position: fixed !important; inset: auto !important; left: 0 !important; top: 0 !important; width: 100vw !important; height: ${c.h}px !important; min-height: 0 !important; background: transparent !important; overflow: hidden !important; z-index: 2147483001 !important; transform: none !important; margin: 0 !important; padding: 0 !important; }
        [data-dd-panel] [data-dd-anc] { position: static !important; transform: none !important; margin: 0 !important; padding: 0 !important; width: 100% !important; height: auto !important; min-height: 0 !important; max-height: none !important; background: transparent !important; border: 0 !important; box-shadow: none !important; overflow: visible !important; display: block !important; }
        [data-dd-panel] [data-dd-list] { display: flex !important; flex-direction: row !important; align-items: flex-start !important; gap: ${c.gap}px !important; overflow-x: auto !important; overflow-y: hidden !important; width: 100vw !important; height: 20000px !important; max-height: none !important; margin: 0 !important; padding: 0 ${c.inset}px !important; box-sizing: border-box !important; background: transparent !important; scrollbar-width: none !important; }
        [data-dd-list]::-webkit-scrollbar { display: none !important; }
        [data-dd-panel] [data-dd-cell], [data-dd-panel] [data-dd-row], [data-dd-panel] [data-dd-list] { position: relative !important; top: auto !important; left: auto !important; right: auto !important; bottom: auto !important; transform: none !important; }
        [data-dd-panel] [data-dd-cell][data-dd-off] { display: none !important; }
        [data-dd-panel] [data-dd-cell] { flex: 0 0 ${c.w}px !important; width: ${c.w}px !important; height: auto !important; margin: 0 !important; padding: 0 !important; display: block !important; background: transparent !important; }
        [data-dd-panel] [data-dd-row] { position: relative !important; display: flex !important; flex-direction: column !important; align-items: center !important; gap: ${c.gap}px !important; width: ${c.w}px !important; height: auto !important; margin: 0 !important; padding: 0 !important; background: transparent !important; }
        [data-dd-panel] [data-dd-avw] { width: ${c.av}px !important; height: ${c.av}px !important; flex: none !important; margin: 0 !important; padding: 0 !important; border-radius: 50% !important; overflow: hidden !important; background: ${c.fill} !important; }
        [data-dd-panel] [data-dd-av] { width: ${c.av}px !important; height: ${c.av}px !important; margin: 0 !important; border-radius: 50% !important; object-fit: cover !important; display: block !important; }
        [data-dd-panel] [data-dd-namew], [data-dd-panel] [data-dd-namew] * { width: ${c.w}px !important; height: auto !important; margin: 0 !important; padding: 0 !important; display: block !important; text-align: center !important; background: transparent !important; }
        [data-dd-panel] [data-dd-name] { font: ${c.font}px/1.3 -apple-system, system-ui, "PingFang SC", sans-serif !important; color: ${c.color} !important; white-space: normal !important; word-break: break-all !important; overflow: hidden !important; display: -webkit-box !important; -webkit-line-clamp: 2 !important; -webkit-box-orient: vertical !important; }
        [data-dd-panel] [data-dd-hit] { position: absolute !important; left: 0 !important; top: 0 !important; width: 100% !important; height: 100% !important; margin: 0 !important; padding: 0 !important; border: 0 !important; border-radius: 0 !important; opacity: 0.011 !important; z-index: 3 !important; }
      `;
      const tag = () => {
        const panel = document.querySelector('[data-e2e="video-share-container"]');
        if (!panel) return 0;
        const hits = [...panel.querySelectorAll('[data-userid]')];
        if (!hits.length) { post('count', {text: '0'}); return 0; }
        for (const a of ['data-dd-list','data-dd-cell','data-dd-hide','data-dd-anc','data-dd-row','data-dd-avw','data-dd-av','data-dd-namew','data-dd-name','data-dd-hit','data-dd-off'])
          for (const el of panel.querySelectorAll('[' + a + ']')) el.removeAttribute(a);
        const list = hits[0].parentElement && hits[0].parentElement.parentElement && hits[0].parentElement.parentElement.parentElement;
        if (!list || !panel.contains(list)) return 0;
        panel.setAttribute('data-dd-panel', '');
        list.setAttribute('data-dd-list', '');
        let shown = 0;
        for (const c of list.children) {
          if (!c.querySelector('[data-userid]')) { c.setAttribute('data-dd-hide', ''); continue; }
          c.setAttribute('data-dd-cell', '');
          const m = /translateY\((-?[\d.]+)px\)/.exec(c.getAttribute('style') || '');
          const ord = m ? String(Math.round(parseFloat(m[1]))) : '0';
          if (c.style.order !== ord) c.style.order = ord;
          const nm = (c.textContent || '').replace(/分享$/, '');
          if (query && !nm.toLowerCase().includes(query.toLowerCase())) c.setAttribute('data-dd-off', ''); else { c.removeAttribute('data-dd-off'); shown++; }
        }
        for (let n = list; n && n !== panel; n = n.parentElement) {
          if (n !== list) n.setAttribute('data-dd-anc', '');
          const p = n.parentElement; if (!p) break;
          for (const s of p.children) if (s !== n) s.setAttribute('data-dd-hide', '');
        }
        for (const h of hits) {
          h.setAttribute('data-dd-hit', '');
          const row = h.parentElement; row.setAttribute('data-dd-row', '');
          const img = row.querySelector('img');
          if (img) { img.setAttribute('data-dd-av', ''); img.parentElement.setAttribute('data-dd-avw', ''); }
          for (const c of row.children) {
            if (c === h || (img && c.contains(img))) continue;
            c.setAttribute('data-dd-namew', '');
            const sp = c.querySelector('span'); if (sp) sp.setAttribute('data-dd-name', '');
            for (const sub of c.querySelectorAll('div')) if (!sub.querySelector('span')) sub.setAttribute('data-dd-hide', '');
          }
        }
        post('count', {text: String(shown), total: String(hits.length)});
        if (watching !== panel) {
          watching = panel;
          new MutationObserver(ms => {
            if (ms.every(m => m.type === 'attributes' && m.attributeName !== 'style')) return;
            clearTimeout(timer); timer = setTimeout(tag, 80);
          }).observe(panel, {childList: true, subtree: true, attributes: true, attributeFilter: ['style']});
        }
        return Math.max(shown, 1);
      };
      window.__ddPicker = {
        search(q) {
          query = String(q || '').trim();
          const list = document.querySelector('[data-dd-list]');
          if (list) list.scrollLeft = 0;
          tag();
          return true;
        },
        apply(c) {
          cfg = c;
          let style = document.getElementById('dd-forward-row');
          if (!style) { style = document.createElement('style'); style.id = 'dd-forward-row'; }
          style.textContent = css(c);
          document.head.appendChild(style);
          lock();
          if (document.activeElement && document.activeElement !== document.body && document.activeElement.blur) document.activeElement.blur();
          const n = tag();
          return n;
        }
      };
      const lock = () => {
        for (const el of document.querySelectorAll('input, textarea, [contenteditable]')) {
          if (el.__ddLocked) continue;
          el.__ddLocked = true;
          el.setAttribute('tabindex', '-1');
          el.setAttribute('inputmode', 'none');
          el.focus = function() {};
        }
      };
      document.addEventListener('focusin', e => {
        if (!cfg) return;
        const t = e.target;
        post('focus', {text: (t && t.tagName ? t.tagName.toLowerCase() : '?') + (t && t.getAttribute && t.getAttribute('placeholder') ? ':' + t.getAttribute('placeholder') : '')});
        lock();
        if (t && t.blur) setTimeout(() => t.blur(), 0);
      }, true);
      document.addEventListener('click', e => {
        const hit = e.target && e.target.closest ? e.target.closest('[data-dd-hit]') : null;
        if (!hit || !cfg) return;
        const row = hit.closest('[data-dd-row]');
        const name = ((row && row.querySelector('[data-dd-name]')) || {}).textContent || '';
        pending = Date.now();
        post('tap', {uid: hit.getAttribute('data-userid') || '', name: name.trim(), trusted: e.isTrusted});
      }, true);
      const seen = t => { if (!pending || Date.now() - pending > 15000) return; t = (t || '').trim(); if (t && t.length <= 30) post('text', {text: t}); };
      new MutationObserver(ms => {
        if (!pending || Date.now() - pending > 15000) return;
        for (const m of ms) {
          if (m.type === 'characterData') seen(m.target.textContent);
          for (const n of m.addedNodes) seen(n.nodeType === 3 ? n.textContent : (n.innerText || n.textContent));
        }
      }).observe(document.documentElement, {childList: true, subtree: true, characterData: true});
    })();
    """#

    /// 仅触发官网分享入口的 hover，不点击朋友或发送按钮，也不把打开面板当成发送成功。
    static let openPanelJS = #"""
    (() => {
      const result = state => JSON.stringify({state});
      if (location.hostname !== 'www.douyin.com' || !/^\/video\/\d+\/?$/.test(location.pathname)) return result('wrong-page');
      const entry = document.querySelector('[data-e2e="video-share-icon-container"]') || document.querySelector('[data-e2e="video-player-share"]');
      if (!entry) return result('loading');
      let panel = document.querySelector('[data-e2e="video-share-container"]');
      if (!panel || !panel.textContent.trim()) {
        for (let node = entry, depth = 0; node && depth < 5; node = node.parentElement, depth++) {
          const key = Object.keys(node).find(k => k.startsWith('__reactProps'));
          const hover = key && node[key] && node[key].onMouseEnter;
          if (typeof hover !== 'function') continue;
          hover({currentTarget: node, target: entry, preventDefault(){}, stopPropagation(){}});
          return result('loading');
        }
        return result('loading');
      }
      if (!document.getElementById('dd-forward-focus')) {
        const style = document.createElement('style'); style.id = 'dd-forward-focus';
        style.textContent = `
          body { margin: 0 !important; overflow: hidden !important; }
          body * { visibility: hidden !important; }
          [data-dd-forward-ancestor] { transform: none !important; filter: none !important; overflow: visible !important; contain: none !important; }
          [data-e2e="video-share-container"], [data-e2e="video-share-container"] * { visibility: visible !important; }
          [data-e2e="video-share-container"] { position: fixed !important; inset: 0 !important; width: 100vw !important; height: 100vh !important; z-index: 2147483000 !important; overflow: auto !important; }
          [data-e2e="video-share-container"] > div { display: flex !important; width: 100% !important; max-width: 100% !important; min-width: 0 !important; min-height: 100% !important; box-sizing: border-box !important; }
        `;
        document.head.appendChild(style);
        for (let n = panel.parentElement; n && n !== document.body; n = n.parentElement) {
          n.setAttribute('data-dd-forward-ancestor', '');
        }
      }
      const text = panel.textContent || '';
      return result(/登录后分享|扫码登录|登录其他账号/.test(text) ? 'login' : 'ready');
    })()
    """#
}
