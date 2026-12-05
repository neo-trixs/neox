// 消息中心（对齐抖音消息页）：顶部朋友头像 → 互动/粉丝/系统/私信入口 → 点进分类二级页。
// 全部内容在同一个 ScrollView 里滚动，分类入口不固定在顶部。
// Duo：根页通过 Dock 切换栏目；详情返回走系统 toolbar 或左缘手势。

import SwiftUI
import WebKit
import CryptoKit


struct DYCachedNoticePage: Codable, Equatable {
    var items: [DYNotice] = []
    var maxTime = 0
    var hasMore = true
}

enum DYNoticeGroup: Int, CaseIterable, Identifiable {
    case all = 700
    case comment = 2
    case digg = 3
    /// @我的
    case at = 6
    case fans = 401
    case system = 961
    /// 推荐：分组号不固定，由 notice/count 的 interactive_group（type "26"）下发；这里只是占位键
    case recommend = -26

    var id: Int { rawValue }
    var title: String {
        switch self {
        case .all: "全部"
        case .comment: "评论"
        case .digg: "赞"
        case .at: "@我的"
        case .fans: "粉丝"
        case .system: "系统"
        case .recommend: "推荐"
        }
    }

    /// 实际请求 / 缓存用的分组号。推荐没拿到服务端分组号时退回 700，再在本地只留推荐类条目
    var requestGroup: Int {
        guard self == .recommend else { return rawValue }
        return DYNoticeGroupMap.group(forType: "26") ?? DYNoticeGroup.all.rawValue
    }
    /// 推荐退回 700 时要本地过滤
    var filtersLocally: Bool { self == .recommend && DYNoticeGroupMap.group(forType: "26") == nil }

    /// 在这个筛选里看过，退出时也要标已读的分组（互动页本身的 2/3 由路由给）
    var extraReadGroups: [Int] {
        switch self {
        case .at: [DYNoticeGroup.at.rawValue]
        case .fans: [DYNoticeGroup.fans.rawValue]
        case .recommend: DYNoticeGroupMap.group(forType: "26").map { [$0] } ?? []
        default: []
        }
    }
}

/// 网页版 notice/count 下发的 interactive_group（[{type:"26", group:N}]）：推荐等动态分组号。存 UserDefaults，下次启动直接可用
enum DYNoticeGroupMap {
    private static let key = "douduo_notice_group_map_v1"
    static func group(forType t: String) -> Int? {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: Int])?[t]
    }
    static func update(_ pairs: [DYNoticeInteractiveGroup]) {
        guard !pairs.isEmpty else { return }
        var m = (UserDefaults.standard.dictionary(forKey: key) as? [String: Int]) ?? [:]
        for p in pairs where p.group != 0 { m[p.type] = p.group }
        UserDefaults.standard.set(m, forKey: key)
    }
}

/// 消息二级页
enum DYMsgRoute: Hashable {
    case interactive, fans, system, stranger

    var title: String {
        switch self {
        case .interactive: "互动消息"
        case .fans: "粉丝消息"
        case .system: "系统通知"
        case .stranger: "陌生人消息"
        }
    }
    var isNotice: Bool { self != .stranger }

    /// 退出分类要标已读的服务端分组号
    var readGroups: [Int] {
        switch self {
        case .interactive: [2, 3]
        case .fans: [401]
        case .system: [961]
        case .stranger: []
        }
    }

    /// 标题下拉可切的接口分组（互动页 = 全部/评论/赞）
    var filters: [DYNoticeGroup] {
        switch self {
        // 对齐网页版「互动消息」下拉：全部 / 粉丝 / @我的 / 评论 / 赞 / 推荐（网页版本身也不显示「弹幕」）
        case .interactive: [.all, .fans, .at, .comment, .digg, .recommend]
        case .fans: [.fans]
        case .system: [.system]
        case .stranger: []
        }
    }

    func filterTitle(_ g: DYNoticeGroup) -> String {
        guard self == .interactive else { return title }
        switch g {
        case .all, .system: return "全部互动"
        default: return g.title
        }
    }
}

/// notice 列表里的 type（不是 group）：31 评论 / 41 赞 / 45 @ / 9009 推荐 / 33 关注
enum DYNoticeKind {
    static let follow = 33
    static let mention = 45
    /// 网页版 I6：RECOMMEND 9009 / FOLLOW_RECOMMEND 9002 / FOLLOW_DIGG_RECOMMEND 514 / FOLLOWER_DIGG_RECOMMEND 9067
    static let recommend: Set<Int> = [9009, 9002, 514, 9067]
    static func isInteractive(_ n: DYNotice) -> Bool {
        n.type != follow && (n.author != nil || (n.awemeID ?? "").isEmpty == false)
    }
}

// MARK: - 根页

struct DYMessagePlay: Identifiable {
    let id = UUID()
    let item: DYAweme
    var focus: DYCommentFocus? = nil
    var items: [DYAweme] = []
    var start: Int = 0
}

private struct DYForwardActionKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

private extension EnvironmentValues {
    var dyForwardAction: (() -> Void)? {
        get { self[DYForwardActionKey.self] }
        set { self[DYForwardActionKey.self] = newValue }
    }
}

/// 状态挂在稳定的菜单外层，而不是会随原生菜单关闭而销毁的条目里。
struct DYForwardPresentation: ViewModifier {
    let item: DYAweme
    var fromOfflineLibrary = false
    var onVisibilityChanged: ((Bool) -> Void)? = nil
    @State private var showing = false
    func body(content: Content) -> some View {
        content.environment(\.dyForwardAction, { showing = true })
            .ddOnChange(of: showing) { _, visible in onVisibilityChanged?(visible) }
            .fullScreenCover(isPresented: $showing) {
                DYForwardScreen(item: item, fromOfflineLibrary: fromOfflineLibrary).ddPresentationBackgroundClear()
            }
    }
}

struct DYForwardMenu: View {
    let item: DYAweme
    let bridge: DouyinBridge?
    let foreground: Color
    @Environment(\.dyForwardAction) private var showFriends
    var body: some View {
        Button { showFriends?() } label: {
            Label("转发", systemImage: "arrowshape.turn.up.right")
        }
        .disabled(showFriends == nil)
        .accessibilityIdentifier("douyin.forward.menu")
    }
}

/// 诊断：从首页点「消息」到信息页出现在屏幕上用了多久（DDMSGOPEN tap→appear）
@MainActor enum DYMessageOpenProbe {
    private static var tapAt: CFTimeInterval = 0
    private static var builtAt: CFTimeInterval = 0
    static func tapped() { tapAt = CACurrentMediaTime(); builtAt = 0 }
    /// body 第一次被算的时刻（在动画开始前）：tap→built 就是我们自己的准备成本
    static func built() { if tapAt > 0, builtAt == 0 { builtAt = CACurrentMediaTime() } }
    static func appeared() {
        guard tapAt > 0 else { return }
        let b = builtAt > 0 ? Int((builtAt - tapAt) * 1000) : -1
        DYLiveModel.log("DDMSGOPEN tap→built=\(b)ms tap→appear=\(Int((CACurrentMediaTime() - tapAt) * 1000))ms")
        tapAt = 0
    }
}

/// 常驻聊天网页里的视频、语音：离开会话或关掉信息页时一律停掉（网页自己放的视频不归原生播放器管）。
@MainActor enum DYChatMedia {
    static let pauseJS = "document.querySelectorAll('video,audio').forEach(m=>{try{m.pause()}catch(e){}});true"
    static func silence(_ web: WKWebView?, reason: String) {
        guard let web else { return }
        web.pauseAllMediaPlayback { }
        web.evaluateJavaScript(pauseJS) { _, _ in }
        DYLiveModel.log("DDCHATMEDIA pause reason=\(reason)")
    }
}

/// 当前窗口是否处于分屏（窗口比整块屏幕窄）。只用来决定信息/我的页侧栏放哪边。
enum DYWindowSplit {
    @MainActor static var isSplit: Bool {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let window = scene.windows.first(where: \.isKeyWindow) ?? scene.windows.first else { return false }
        return window.bounds.width < scene.screen.bounds.width - 1
    }
}
