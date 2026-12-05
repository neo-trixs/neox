import SwiftUI
import WebKit
import CryptoKit
import NeoxCore


/// 根页（fullScreenCover）没有导航栈可退，用左缘右滑关闭
struct DYEdgeSwipeBack: ViewModifier {
    let action: () -> Void
    func body(content: Content) -> some View {
        content.simultaneousGesture(
            DragGesture(minimumDistance: 16)
                .onEnded { v in
                    if v.startLocation.x < 30, v.translation.width > 70,
                       abs(v.translation.height) < abs(v.translation.width) {
                        action()
                    }
                }
        )
    }
}

// MARK: - 当前作品转发给抖音朋友

/// 原生转发浮层；官网仅作后台数据与发送桥，登录时才显式进入官网。
struct DYForwardScreen: View {
    @AppStorage(DDChromeMode.key) private var mode = DDChromeMode.classic.rawValue
    private var usesClassicLayout: Bool {
        if #available(iOS 27.1, *) { return mode == DDChromeMode.duoClassic.rawValue }
        return false
    }
    let item: DYAweme
    var fromOfflineLibrary = false
    var onlineActionsAllowed = true
    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @StateObject private var model = DYForwardWebModel.cachedNative
    @State private var accountPrepared = false
    @State private var selected: DYForwardContact?
    @State private var shareNote = ""
    @State private var pickQuery = ""
    @State private var pickSearched = false
    @State private var panelVisible = false
    @Environment(\.dyForwardCompletion) private var shareCompleted
    @State private var showContacts = false
    @State private var groupsOnly = false
    @State private var query = ""
    @State private var showLogin = false
    @State private var showOtherApps = false
    @State private var copiedLink = false
    @State private var shortLinking = false
    @State private var saving = false
    @State private var saveMessage: String?

    private var actions: [DYForwardPanelAction] {
        var result: [DYForwardPanelAction] = []
        if !onlineActionsAllowed {
            result.append(.init(id: "copy", title: "复制链接", symbol: "link"))
            if usesClassicLayout {
                result.append(.init(id: "download", title: saving ? "保存中…" : "下载", symbol: "arrow.down.to.line"))
            }
            result.append(.init(id: "other", title: "其他分享", symbol: "square.and.arrow.up"))
            return result
        }
        result.append(.init(id: "copy", title: "复制链接", symbol: "link"))
        if DouyinBridge.primary != nil { result.append(.init(id: "shortlink", title: shortLinking ? "生成中…" : "复制短链", symbol: "link.badge.plus")) }
        if usesClassicLayout { result.append(.init(id: "download", title: saving ? "保存中…" : "下载", symbol: "arrow.down.to.line")) }
        result.append(.init(id: "other", title: "其他分享", symbol: "square.and.arrow.up"))
        if model.loginRequired { result.append(.init(id: "login", title: "登录抖音", symbol: "person.crop.circle")) }
        else if !model.loading && model.contacts.isEmpty { result.append(.init(id: "retry", title: "重新加载", symbol: "arrow.clockwise")) }
        return result
    }
    private var visibleContacts: [DYForwardContact] {
        model.contacts.filter { (!groupsOnly || $0.kind == 2) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }
    }
    private var classicPanel: some View {
        DYNativeForwardPanel(contacts: accountPrepared && onlineActionsAllowed ? model.contacts : [],
                             loading: onlineActionsAllowed && (!accountPrepared || model.loading || model.sending),
                             status: onlineActionsAllowed
                                 ? (accountPrepared ? (model.sendIssue ?? (selected != nil && !model.sending ? "" : saveMessage ?? (copiedLink ? "链接已复制" : model.message))) : "正在加载朋友…")
                                 : (saveMessage ?? (copiedLink ? "链接已复制" : "联网后可私信分享")),
                             actions: actions,
                             onContact: selectRecipient,
                             onAction: perform, onClose: { dismiss() },
                             selectedID: nil, composer: nil, onMore: nil,
                             contactOverride: webPicker ? pickerRow(avatar: 54) : nil)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
    private var upstreamPanel: some View {
        GeometryReader { geo in
            ZStack {
                theme.media.strongScrim.color(for: scheme).opacity(0.24).ignoresSafeArea()
                    .onTapGesture { dismiss() }
                DYNativeForwardPanel(contacts: accountPrepared ? model.contacts : [], loading: !accountPrepared || model.loading || model.sending,
                                     status: accountPrepared ? (model.sendIssue ?? (selected != nil && !model.sending ? "" : model.message)) : "正在恢复朋友缓存…", actions: accountPrepared ? actions : [],
                                     onContact: selectRecipient,
                                     onAction: perform, onClose: { dismiss() },
                                     selectedID: nil, composer: nil, onMore: nil,
                                     contactOverride: webPicker ? pickerRow(avatar: 60) : nil)
                    .frame(width: max(0, min(560, geo.size.width - 32)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    var body: some View {
        Group {
            if usesClassicLayout { classicPanel } else { upstreamPanel }
        }
        .task(id: copiedLink) {
            guard copiedLink else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            copiedLink = false
        }
        .sheet(isPresented: $showContacts) {
            NavigationStack {
                VStack(spacing: 0) {
                // 自己画的搜索框（不用 .searchable）：转发面板是全屏层里再弹的表单，后面还挂着隐藏网页，
                // 系统搜索栏在这里点了不出键盘。整条可点，点了直接给输入框焦点。
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.themeTextSecondary)
                    // UIKit 输入框：打开就自己要焦点弹键盘（SwiftUI TextField 在这层叠的弹窗里点了没反应，
                    DYForwardSearchField(text: $query, autoFocus: true)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("douyin.forward.search.field")
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.themeTextSecondary) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12).frame(height: 40)
                .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
                .onAppear { DYLiveModel.log("DDFWDSEARCH sheet-appear contacts=\(model.contacts.count)") }
                .padding(.horizontal, 16).padding(.vertical, 8)
                List {
                    // 官方同款：搜索框下先给「我的群聊」入口（全部朋友视图、没在搜索时）
                    if !groupsOnly, query.isEmpty, model.contacts.contains(where: { $0.kind == 2 }) {
                        Button { groupsOnly = true } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "person.2.fill").font(.body)
                                    .frame(width: 44, height: 44)
                                    .background(Color(uiColor: .tertiarySystemFill), in: Circle())
                                Text("我的群聊").foregroundStyle(.themeTextPrimary)
                                Spacer()
                                Text("\(model.contacts.filter { $0.kind == 2 }.count)").foregroundStyle(.themeTextSecondary)
                                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.themeTextSecondary)
                            }
                        }
                        .accessibilityIdentifier("douyin.forward.groups")
                    }
                    ForEach(visibleContacts) { contact in
                        HStack(spacing: 12) {
                            CachedAsyncImage(url: contact.avatar.flatMap(URL.init(string:))) { $0.resizable().scaledToFill() }
                                placeholder: { Image(systemName: contact.kind == 2 ? "person.2.circle" : "person.circle") }
                                .frame(width: 44, height: 44).clipShape(Circle())
                            Text(contact.name).foregroundStyle(.themeTextPrimary).lineLimit(1)
                            Spacer(minLength: 8)
                            // 点「发送」= 选中这个人回到分享面板（面板里可捎句话再发，走原来那套确认/防重复）
                            Button("发送") {
                                showContacts = false
                                selectRecipient(contact)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(theme.status.danger.color(for: scheme))
                            .accessibilityIdentifier("douyin.forward.search.send.\(contact.id)")
                        }
                    }
                    if visibleContacts.isEmpty, !query.isEmpty {
                        Text("已加载的朋友里没有「\(query)」").font(.footnote).foregroundStyle(.themeTextSecondary)
                    }
                }
                .listStyle(.plain)
                }
                .navigationTitle(groupsOnly ? "选择群聊" : "选择朋友")
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showContacts = false } } }
            }
        }
        .sheet(isPresented: $showLogin, onDismiss: { Task { await restorePeople() } }) { DYForwardOfficialScreen(item: item) }
        .sheet(isPresented: $showOtherApps) { DYForwardSystemShare(url: item.webURL) }
        .task(id: onlineActionsAllowed) { if onlineActionsAllowed { await restorePeople() } }
        .onAppear {
            panelVisible = true
            model.pickStatus = ""
            let work = item.webURL.lastPathComponent
            model.onPickSent = { [model] contact in
                guard let receipt = DYForwardReceipt(state: "sent", source: "callback", contact: contact,
                                                     workID: work, accountScope: model.accountScope) else { return }
                shareCompleted?(receipt)
                if panelVisible { dismiss() }
            }
            if !usesClassicLayout && !fromOfflineLibrary { DDPlayback.shared.pauseAll(reason: .cover) }
        }
        .onDisappear {
            panelVisible = false
            if onlineActionsAllowed { model.cancelPreparation() }
            if !usesClassicLayout && !fromOfflineLibrary { DDPlayback.shared.releaseCover() }
        }
    }
    private var webPicker: Bool { onlineActionsAllowed && (!model.layoutFixture || DYForwardWebModel.pickerFixture) }
    private func pickerRow(avatar: CGFloat) -> AnyView {
        let height = avatar + 8 + 42
        return AnyView(VStack(alignment: .leading, spacing: WuWeiDesign.Spacing.sm) {
            if model.pickerReady {
                HStack(spacing: WuWeiDesign.Spacing.sm) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.themeTextSecondary)
                    DYForwardSearchField(text: $pickQuery, placeholder: "搜索朋友")
                        .frame(height: 36)
                    if !pickQuery.isEmpty {
                        Button { pickQuery = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.themeTextSecondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清除搜索")
                    }
                }
                .font(.subheadline)
                .padding(.horizontal, WuWeiDesign.Spacing.md)
                .frame(minHeight: 36)
                .background(Color(uiColor: .tertiarySystemFill), in: Capsule())
                .padding(.horizontal, WuWeiDesign.Spacing.lg)
                .padding(.bottom, WuWeiDesign.Spacing.xs)
                .task(id: pickQuery) {
                    guard pickSearched || !pickQuery.isEmpty else { return }
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                    pickSearched = true
                    model.searchPicker(pickQuery)
                }
            }
            ZStack(alignment: .topLeading) {
                if accountPrepared {
                    DYForwardWebContainer(model: model, url: item.webURL)
                        .id(model.accountScope)
                        .frame(height: 640)
                        .frame(height: height, alignment: .top)
                        .clipped()
                        .opacity(model.pickerReady ? 1 : 0.001)
                        .accessibilityLabel("抖音朋友列表")
                }
                if model.pickerReady && model.pickerCount == 0 && !pickQuery.isEmpty {
                    Text("没有找到「\(pickQuery)」")
                        .font(.subheadline)
                        .foregroundStyle(.themeTextSecondary)
                        .frame(maxWidth: .infinity, minHeight: height)
                        .allowsHitTesting(false)
                }
                if !model.pickerReady {
                    HStack(spacing: WuWeiDesign.Spacing.sm) {
                        if !model.loginRequired { ProgressView() }
                        Text(model.loginRequired ? "登录抖音后显示可转发的朋友" : "正在加载朋友…")
                            .font(.subheadline)
                            .foregroundStyle(.themeTextSecondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: height)
                    .allowsHitTesting(false)
                }
            }
            .frame(height: height)
            if !model.pickStatus.isEmpty {
                Text(model.pickStatus)
                    .font(.subheadline)
                    .foregroundStyle(.themeTextSecondary)
                    .padding(.horizontal, WuWeiDesign.Spacing.lg)
            }
        }
        .onAppear { model.pickerStyle = pickerStyle(avatar: avatar, height: height); model.applyPicker() }
        .ddOnChange(of: scheme) { _, _ in model.pickerStyle = pickerStyle(avatar: avatar, height: height); model.applyPicker() })
    }
    private func pickerStyle(avatar: CGFloat, height: CGFloat) -> [String: Any] {
        let traits = UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light)
        func css(_ c: UIColor) -> String {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            c.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
            return "rgba(\(Int(r * 255)),\(Int(g * 255)),\(Int(b * 255)),\(String(format: "%.3f", a)))"
        }
        return ["w": 84, "av": Double(avatar), "h": Double(height), "gap": 8, "inset": 16,
                "font": Double(UIFont.preferredFont(forTextStyle: .subheadline).pointSize),
                "color": css(.label), "fill": css(.tertiarySystemFill)]
    }
    private var shareComposer: AnyView? {
        guard let selected else { return nil }
        return AnyView(DYForwardCompose(contact: selected, item: item, note: $shareNote, sending: model.sending,
            requiresVerification: model.requiresVerification(selected, itemURL: item.webURL)) {
            Task {
                if let receipt = await model.send(to: selected, itemURL: item.webURL, note: shareNote) {
                    shareCompleted?(receipt)
                    shareNote = ""
                    if panelVisible { dismiss() }
                }
            }
        })
    }
    private func selectRecipient(_ contact: DYForwardContact) {
        guard !model.sending else { return }
        selected = selected?.id == contact.id ? nil : contact
        model.sendIssue = nil
    }
    private func restorePeople() async {
        if model.layoutFixture || DYForwardWebModel.pickerFixture { accountPrepared = true; return }
        accountPrepared = false
        await DYMessageCache.shared.prepare()
        model.restorePeople(scope: DYMessageCache.shared.accountScope)
        accountPrepared = true
    }
    private func perform(_ action: String) {
        guard !onlineActionsAllowed || !model.sending else { return }
        switch action {
        case "private", "groups": groupsOnly = action == "groups"; query = ""; showContacts = true
        case "copy": DYCopyVideoLink.copy(item); saveMessage = nil; copiedLink = true; if !usesClassicLayout { model.message = "链接已复制" }
        case "shortlink":
            // 抖音短链（v.douyin.com/xxx/）：接口要页面签名，走主签名页；生成失败就退回长链接
            guard !shortLinking, let bridge = DouyinBridge.primary else { return }
            shortLinking = true
            Task {
                defer { shortLinking = false }
                if let s = try? await bridge.shortLink(for: item.webURL) {
                    UIPasteboard.general.string = DYShareLink.shareText(for: item).replacingOccurrences(of: item.webURL.absoluteString, with: s)
                    saveMessage = nil; copiedLink = true
                    if !usesClassicLayout { model.message = "短链已复制" }
                } else {
                    saveMessage = "短链生成失败，已改为复制长链接"
                    DYCopyVideoLink.copy(item)
                }
            }
        case "download":
            guard !saving else { return }
            saving = true
            saveMessage = "正在保存…"
            Task {
                defer { saving = false }
                do {
                    try await DYSaver.save(item, fromOfflineLibrary: fromOfflineLibrary)
                    saveMessage = item.images.isEmpty ? "视频已保存到相册" : "图集已保存到相册"
                } catch { saveMessage = "保存失败：\(error.localizedDescription)" }
            }
        case "other": showOtherApps = true
        case "login": showLogin = true
        case "retry": model.web?.reload()
        default: break
        }
    }
}

private struct DYForwardSystemShare: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: [url], applicationActivities: nil) }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct DYForwardOfficialScreen: View {
    let item: DYAweme
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model = DYForwardWebModel()
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    if model.loading { ProgressView() }
                    Text(model.message).font(.footnote).foregroundStyle(.themeTextSecondary)
                    Spacer(minLength: 0)
                }
                .padding()
                .accessibilityIdentifier("douyin.forward.status")
                DYForwardWebContainer(model: model, url: item.webURL)
                    .accessibilityIdentifier("douyin.forward.web")
            }
            .background(GlassBackground())
            .navigationTitle("转发给抖音朋友")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.accessibilityIdentifier("douyin.forward.close")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button(model.fullPage ? "返回分享" : "完整官网") { model.toggleFullPage() }
                }
            }
        }
        .onAppear { DDPlayback.shared.pauseAll(reason: .cover) }
        .onDisappear {
            model.stop()
            DDPlayback.shared.releaseCover()
        }
    }
}

private final class DYForwardPickProxy: NSObject, WKScriptMessageHandler {
    weak var model: DYForwardWebModel?
    init(model: DYForwardWebModel) { self.model = model }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? String, body.count < 2000 else { return }
        Task { @MainActor [weak self] in self?.model?.pickEvent(body) }
    }
}

private struct DYForwardWebContainer: UIViewRepresentable {
    @ObservedObject var model: DYForwardWebModel
    let url: URL
    func makeUIView(context: Context) -> WKWebView {
        // 复用上次打开时的只读官网上下文：朋友数据与安全SDK都不必重新加载。
        if let existing = model.retainedWeb {
            model.web = existing
            existing.navigationDelegate = model; existing.uiDelegate = model
            if model.sending { return existing }
            if existing.url?.lastPathComponent != url.lastPathComponent {
                model.expectedID = url.lastPathComponent
                existing.load(URLRequest(url: url))
            } else {
                model.warmPanel()
            }
            return existing
        }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = .all
        config.userContentController.addUserScript(WKUserScript(source: DYForwardWebModel.nativeBridgeJS,
                                                               injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        config.userContentController.addUserScript(WKUserScript(source: #"""
        (() => {
          const media = HTMLMediaElement.prototype;
          media.play = function(){ this.muted = true; try { this.pause() } catch(e){} return Promise.resolve() };
          const fix = () => {
            let meta = document.querySelector('meta[name=viewport]');
            if (!meta && document.head) { meta = document.createElement('meta'); meta.name = 'viewport'; document.head.appendChild(meta) }
            if (meta) meta.content = 'width=device-width,initial-scale=1,maximum-scale=1,viewport-fit=cover';
          };
          document.addEventListener('DOMContentLoaded', fix); fix();
        })()
        """#, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        DYLogoutBlock.install(in: config)
        DYKeyStateProbe.install(in: config, tag: "forward")
        config.userContentController.addUserScript(WKUserScript(source: DYForwardWebModel.pickerJS,
                                                               injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        config.userContentController.add(DYForwardPickProxy(model: model), name: "ddPick")
        let web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.customUserAgent = DouyinWeb.userAgent
        web.navigationDelegate = model; web.uiDelegate = model; model.web = web
        model.expectedID = url.lastPathComponent
        #if DEBUG
        DYWebCompat.enableInspectable(web)
        #endif
        #if DEBUG && targetEnvironment(simulator)
        if DYForwardWebModel.pickerFixture, let path = Bundle.main.path(forResource: "dd-picker-fixture", ofType: "html") ?? ProcessInfo.processInfo.environment["DOUDUO_PICKER_FIXTURE_FILE"],
           let html = try? String(contentsOfFile: path, encoding: .utf8) {
            web.loadHTMLString(html, baseURL: url)
            model.retainedWeb = web
            return web
        }
        #endif
        web.load(URLRequest(url: url))
        model.retainedWeb = web
        return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {
        if !model.sending, uiView.url?.lastPathComponent != url.lastPathComponent, model.expectedID != url.lastPathComponent {
            model.expectedID = url.lastPathComponent
            uiView.load(URLRequest(url: url))
        }
    }
}

/// 分享「更多」里的搜索框：UIKit UITextField，出现后主动 becomeFirstResponder（弹键盘），点它也一定能编辑。
/// 每一步都记日志（DDFWDSEARCH），万一还不出键盘能看出卡在哪。
struct DYForwardSearchField: UIViewRepresentable {
    @Binding var text: String
    var autoFocus = false
    var placeholder = "搜索"

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> UITextField {
        let f = UITextField()
        f.placeholder = placeholder
        f.borderStyle = .none
        f.clearButtonMode = .never
        f.returnKeyType = .search
        f.autocapitalizationType = .none
        f.autocorrectionType = .no
        f.font = .preferredFont(forTextStyle: .body)
        f.delegate = context.coordinator
        f.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        f.setContentHuggingPriority(.defaultLow, for: .horizontal)
        f.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if autoFocus {
            // 弹窗动画结束后再要焦点，过早要会被系统拒绝
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak f] in
                guard let f else { return }
                let ok = f.becomeFirstResponder()
                DYLiveModel.log("DDFWDSEARCH auto-focus ok=\(ok) window=\(f.window != nil)")
            }
        }
        return f
    }

    func updateUIView(_ f: UITextField, context: Context) {
        if f.text != text { f.text = text }
    }

    /// 页面关掉/点了「发送」：允许收键盘
    static func dismantleUIView(_ f: UITextField, coordinator: Coordinator) {
        coordinator.allowEnd = true
        f.resignFirstResponder()
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        @objc func changed(_ f: UITextField) {
            guard f.markedTextRange == nil else { return }
            text.wrappedValue = f.text ?? ""
        }
        /// 只有用户自己收键盘（点键盘上的搜索/回车、点「发送」、关页）才放焦点。
        /// 真机日志：焦点给上后 1 秒内就被别处抢走、反复如此（后台还挂着官方分享网页、推荐流在刷），键盘根本出不来。
        var allowEnd = false
        func textFieldDidBeginEditing(_ f: UITextField) { allowEnd = false; DYLiveModel.log("DDFWDSEARCH begin-editing") }
        func textFieldShouldEndEditing(_ f: UITextField) -> Bool {
            if allowEnd || f.window == nil { return true }
            // 被别处抢焦点：拒绝，并记下是谁想抢
            DispatchQueue.main.async {
                let thief = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
                    .flatMap(\.windows).compactMap { $0.dyFirstResponderName }.first ?? "-"
                DYLiveModel.log("DDFWDSEARCH refused-steal by=\(thief)")
            }
            return false
        }
        func textFieldDidEndEditing(_ f: UITextField) { DYLiveModel.log("DDFWDSEARCH end-editing") }
        func textFieldShouldReturn(_ f: UITextField) -> Bool { allowEnd = true; f.resignFirstResponder(); return true }
    }
}
