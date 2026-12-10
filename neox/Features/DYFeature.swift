import SwiftUI
import UIKit

/// 功能中心：把散在各个菜单里的开关熔成**一张表 + 一个开关面板**。
///
/// 为什么这么做：这批能力原先散在播放页菜单、设置页、我的页里，同一件事有好几处入口，
/// 状态键也各写各的（静音在 3 处、缓存条数在 2 处）。参考的几份抖音插件（DY778 / DYins /
/// HJJHelper）共同的做法恰好相反：**一个主模块 + 一张功能表 + 一堆开关**，
/// 键名带版本前缀（`dai_v104_auto_spark_enabled`），默认值集中声明。
/// 这里照这个骨架重做一遍，但功能是我们自己实现的（不 hook 官方 App、不搬别人代码）。
///
/// 三条纪律：
///   1. 一行一个开关，`default` 是权威默认值 —— 代码里别处再写一份默认就是在制造第二个真源；
///   2. `key` 必须真被某处读过（`scripts/test_feature_catalog.py` 会核对，没接线就红）；
///   3. 做不到的写进 `planned`（灰掉 + 说明），不许假装能点。
struct DYFeature: Identifiable {
    enum Group: String, CaseIterable, Identifiable {
        case playback, interface, sources, storage
        var id: String { rawValue }
        var title: String {
            switch self {
            case .playback: "播放"
            case .interface: "界面"
            case .sources: "内容源"
            case .storage: "存储与清理"
            }
        }
        var symbol: String {
            switch self {
            case .playback: "play.rectangle"
            case .interface: "rectangle.on.rectangle"
            case .sources: "square.stack.3d.up"
            case .storage: "internaldrive"
            }
        }
    }

    let id: String
    let group: Group
    /// 可自由选择：只有 true 的行在面板上出现一个开关；
    /// false = 跟随「默认厂商行为」，不在界面上给入口（值由 applyVendorDefaults 统一压回默认）。
    var adjustable = false
    /// 常用：功能中心顶部单独一区（不用翻组就能碰到的几个）。
    /// ⚠ 声明在 title 之前：合成 memberwise init 按声明顺序收参数，
    /// 调用处写 `id:group:pinned:title:` 才合得上（CI 报过 “argument 'title' must precede 'pinned'”）。
    var pinned = false
    let title: String
    var subtitle: String? = nil
    /// UserDefaults 键；`planned` 的可以留空
    var key: String? = nil
    var `default` = true
    /// 还没接线：面板上灰掉并显示原因
    var planned: String? = nil
    /// 非空 = 这一行是选择器（清晰度 / 密度这类枚举），选中值按字符串存同一个 key
    var choices: [Choice]? = nil
    var defaultChoice: String? = nil
    /// 键里存的是 Int raw（「弹幕密度」那条 AppStorage 就是 Int）：写回时要转 NSNumber，
    /// 写成 String 的话按 Int 读的那边读不到。
    var choiceIsInt = false

    func writeChoice(_ raw: String, into defaults: UserDefaults = .standard) {
        guard let key else { return }
        if choiceIsInt, let number = Int(raw) { defaults.set(number, forKey: key) }
        else { defaults.set(raw, forKey: key) }
    }

    func storedChoice(from defaults: UserDefaults = .standard) -> String {
        guard let key else { return defaultChoice ?? "" }
        if choiceIsInt, let number = defaults.object(forKey: key) as? Int { return String(number) }
        return defaults.string(forKey: key) ?? defaultChoice ?? ""
    }

    struct Choice: Identifiable, Hashable {
        let value: String
        let title: String
        var id: String { value }
    }
    /// 开关一变就要通知的人（例如清缓存）
    var onChange: (() -> Void)? = nil
}

enum DYFeatureCatalog {
    /// 单表：所有开关按组排列。**新增能力只加一行**，别去别处再造一个入口。
    static let all: [DYFeature] = [
        // 播放（静音 / 听书模式 / 自动连播 / 铺满 已统一到设置页「播放」分组，这里不再重复登记）
        DYFeature(id: "precache", group: .playback, adjustable: true, pinned: true, title: "自动缓存下一个视频",
                  subtitle: "滑到下一条秒开；关掉更省流量和存储", key: "douyin_precache_next_v1"),
        DYFeature(id: "autopip", group: .playback, adjustable: true, title: "离开应用自动画中画",
                  key: "douyin_auto_pip_v1", default: false),
        // 下面三条原来在设置页「播放」分组里各有一份（和功能中心重复）。
        // 现在只在这里登记：设置页不再放，避免"同一功能两个入口"。
        DYFeature(id: "bgplay", group: .playback, adjustable: true, title: "后台播放",
                  subtitle: "切后台继续出声", key: "douyin_bg_play_v1", default: false),
        DYFeature(id: "mute", group: .playback, adjustable: true, title: "默认静音",
                  subtitle: "进来先不出声", key: "douyin_muted_v1", default: false),
        DYFeature(id: "autoplay", group: .playback, adjustable: true, title: "自动连播",
                  subtitle: "播完自动滑下一条", key: "douyin_autoplay_v1", default: false),
        DYFeature(id: "ambient", group: .playback, title: "环境光",
                  subtitle: "画面外溢到背景", key: "douyin_ambient_dim_v1"),
        DYFeature(id: "danmaku", group: .playback, title: "显示弹幕", key: "douyin_danmaku_v1"),
        // 引擎参数（原来在设置页「清晰度」组与弹幕密度行）：搬进来做单一真源
        DYFeature(id: "quality.wifi", group: .playback, title: "Wi-Fi 清晰度",
                  key: DYVideoQuality.wifiKey, default: false,
                  choices: DYVideoQuality.allCases.map { DYFeature.Choice(value: $0.rawValue, title: $0.title) },
                  // 默认就是**最高画质**（用户口径）：自动会在网络抖时降码率，看起来糊一下
                  defaultChoice: DYVideoQuality.p1080.rawValue),
        DYFeature(id: "quality.cellular", group: .playback, title: "蜂窝数据清晰度",
                  key: DYVideoQuality.cellularKey, default: false,
                  choices: DYVideoQuality.allCases.map { DYFeature.Choice(value: $0.rawValue, title: $0.title) },
                  defaultChoice: DYVideoQuality.p1080.rawValue),
        DYFeature(id: "danmaku.density", group: .playback, title: "弹幕密度",
                  key: DYDanmakuPolicy.densityKey, default: false,
                  choices: DYDanmakuPolicy.Density.allCases.map {
                      DYFeature.Choice(value: String($0.rawValue), title: $0.title)
                  },
                  defaultChoice: String(DYDanmakuPolicy.Density.standard.rawValue), choiceIsInt: true),
        DYFeature(id: "backgroundsound", group: .playback, title: "后台直播声音",
                  subtitle: "切后台后直播继续响", key: "douyin_live_background_sound_v1", default: false),

        // 界面
        DYFeature(id: "portraitmix", group: .interface, title: "竖屏时 70% 竖屏视频",
                  subtitle: "关掉按推荐原顺序", key: "douyin_portrait_mix_v1", default: false),
        DYFeature(id: "landscapeonly", group: .interface, title: "横屏只放横屏内容",
                  key: "douyin_wide_landscape_v1", default: false),
        DYFeature(id: "union", group: .interface, adjustable: true, pinned: true, title: "统一媒体源",
                  subtitle: "瓜果 + 推荐合成一条流，去重并去掉放不出来的", key: "douyin_union_media_v1"),
        // 参考的插件里有「顶栏净化 / 隐藏红点」（HJJHelper: dai_v101_topbar_cleaner_enabled /
        // dai_v101_topbar_hide_reddot）。顶栏我们已经整排删掉；红点这条现在真接线了：
        // 关掉后底部标签、模块菜单、页面红点全部不画（见 DYBadges.hidden 的读取点）。
        DYFeature(id: "hidebadge", group: .interface, title: "隐藏未读红点",
                  subtitle: "底部标签与菜单都不显红点", key: "douyin_hide_badge_v1", default: false),

        // 内容源
        DYFeature(id: "feedlive", group: .sources, title: "推荐里插入直播间",
                  key: "douyin_feed_live_v1"),
        // 默认关 = 默认去广告（用户口径）。这里只有一个开关，不另开「去广告」造成两个入口。
        DYFeature(id: "feedads", group: .sources, title: "推荐里显示广告",
                  subtitle: "默认关：推广条目不进推荐流",
                  key: "douyin_feed_ads_v1", default: false),
        DYFeature(id: "feedproduct", group: .sources, title: "显示商品（小黄车）",
                  key: "douyin_feed_product_v1"),

        // 存储
        // HJJHelper 的 dai_v31_cleaner_* / auto_clean_cache_enabled 是同族能力：自动清理。
        // 我们的清理有两处（缓存条数上限 + 启动清残留），关掉后两处都不动（手动清理照旧）。
        DYFeature(id: "autoclean", group: .storage, pinned: true, title: "自动清理缓存",
                  subtitle: "超出条数上限或启动时清掉残留；关掉后只留手动清理",
                  key: "douyin_auto_clean_v1"),
        DYFeature(id: "autodownload", group: .storage, title: "自动下载观看过的视频",
                  subtitle: "占存储；Wi-Fi 下才下载", key: "douyin_offline_auto_download", default: false),
    ]

    /// 面板上真正出现的行：只有「可自由选择」的那几个
    static var adjustable: [DYFeature] { all.filter(\.adjustable) }
    static var pinned: [DYFeature] { all.filter { $0.pinned && $0.adjustable } }

    /// 把「不自由选择」的那些压回默认厂商行为。App 启动时跑一次：
    /// 旧版本留在 UserDefaults 里的值不再生效 —— 界面上没入口的东西，暗地里生效才是坑。
    static func applyVendorDefaults(_ defaults: UserDefaults = .standard) {
        var changed = 0
        for feature in all where !feature.adjustable {
            guard feature.key != nil else { continue }
            if feature.choices != nil {
                feature.writeChoice(feature.defaultChoice ?? "", into: defaults)
                changed += 1
                continue
            }
            guard let key = feature.key else { continue }
            if let current = defaults.object(forKey: key) as? Bool, current == feature.default { continue }
            defaults.set(feature.default, forKey: key)
            changed += 1
        }
        if changed > 0 { DYLiveModel.log("DDFEATURE 默认厂商行为已压回：\(changed) 项") }
    }

    /// 组内列表：已提到「常用」的项不再重复出现
    static func features(_ group: DYFeature.Group) -> [DYFeature] {
        all.filter { $0.group == group && !$0.pinned }
    }
}

/// 一行的开关：直接读写 UserDefaults，不走 @AppStorage（键是动态的）。
struct DYFeatureRow: View {
    let feature: DYFeature
    /// 改完通知面板（面板据此弹一行「已保存」＋轻点反馈）
    var onChanged: ((DYFeature, Bool) -> Void)? = nil
    @State private var on: Bool
    @State private var choice: String

    init(feature: DYFeature, onChanged: ((DYFeature, Bool) -> Void)? = nil) {
        self.feature = feature
        self.onChanged = onChanged
        let stored = feature.key.flatMap { UserDefaults.standard.object(forKey: $0) as? Bool }
        _on = State(initialValue: stored ?? feature.default)
        _choice = State(initialValue: feature.storedChoice())
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(feature.title).font(.body)
                if let note = feature.planned {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                } else if let subtitle = feature.subtitle {
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if let choices = feature.choices {
                Picker("", selection: $choice) {
                    ForEach(choices) { Text($0.title).tag($0.value) }
                }
                .labelsHidden()
                .accessibilityIdentifier("feature.\(feature.id)")
                .ddOnChange(of: choice) { _, value in
                    feature.writeChoice(value)
                    DYLiveModel.log("DDFEATURE \(feature.id)=\(value)")
                }
            } else if feature.planned != nil {
                Text("未接线").font(.caption).foregroundStyle(.tertiary)
            } else {
                Toggle("", isOn: $on).labelsHidden().tint(Color(uiColor: .systemGreen))
                    .accessibilityIdentifier("feature.\(feature.id)")
                    .ddOnChange(of: on) { _, value in
                        if let key = feature.key { UserDefaults.standard.set(value, forKey: key) }
                        feature.onChange?()
                        DYLiveModel.log("DDFEATURE \(feature.id)=\(value)")
                        onChanged?(feature, value)
                    }
            }
        }
        .contentShape(Rectangle())
    }
}

struct DYFeatureCenterScreen: View {
    @State private var query = ""
    @State private var flash: String?

    private func matches(_ feature: DYFeature) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return true }
        let hay = [feature.title, feature.subtitle ?? "", feature.id, feature.key ?? ""]
            .joined(separator: " ").lowercased()
        return hay.contains(q)
    }

    private func note(_ feature: DYFeature, _ on: Bool) {
        DYHaptics.play(.impact)
        withAnimation(.easeOut(duration: 0.12)) {
            flash = "\(feature.title)：\(on ? "开" : "关")"
        }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            if flash?.hasPrefix(feature.title) == true { withAnimation { flash = nil } }
        }
    }

    @ViewBuilder
    private var flashLine: some View {
        if let flash {
            Text(flash)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Capsule().fill(.black.opacity(0.75)))
                .padding(.bottom, 28)
                .transition(.opacity)
                .accessibilityIdentifier("feature.flash")
        }
    }

    var body: some View {
        List {
            if !DYFeatureCatalog.pinned.filter(matches).isEmpty {
                Section {
                    ForEach(DYFeatureCatalog.pinned.filter(matches)) { feature in
                        DYFeatureRow(feature: feature, onChanged: note)
                    }
                } header: {
                    Label("常用", systemImage: "pin.fill")
                } footer: {
                    Text("只有这几个可以自由选择；其余特性按默认厂商行为运行，不在这里给开关。")
                }
            }
            ForEach(DYFeature.Group.allCases) { group in
                let items = DYFeatureCatalog.features(group).filter { $0.adjustable && matches($0) }
                if !items.isEmpty {
                    Section {
                        ForEach(items) { feature in
                            DYFeatureRow(feature: feature, onChanged: note)
                        }
                    } header: {
                        Label(group.title, systemImage: group.symbol)
                    }
                }
            }
            if DYFeatureCatalog.adjustable.filter(matches).isEmpty {
                Section {
                    Text("没有匹配「\(query)」的开关").foregroundStyle(.secondary)
                }
            }
        }
        .searchable(text: $query, prompt: "搜开关（标题 / 键名）")
        .overlay(alignment: .bottom) { flashLine }
        .animation(.easeOut(duration: 0.15), value: flash)
        .navigationTitle("功能中心")
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background { DYDesign.GlassBackdrop() }
        .modifier(DYDesign.GlassBar())
        .accessibilityIdentifier("feature.center")
    }
}
