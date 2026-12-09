import SwiftUI
import NeoxCore

/// 完整设置页：「更多 → 设置」点进来。行样式与 GuoDuo 一致：苹果设置同款分组定色图标块、绿色开关 + 标题 / 小字说明 + 右侧控件。
/// 分工：**这一条视频的动作**（赞/评论/收藏/分享/不感兴趣/发弹幕）在播放页；
/// **一次设定、长期有效**的偏好（静音 / 听书模式 / 自动连播 / 铺满）都在这里。
/// 以前它们挤在播放页的「⋯」里 —— 看视频时突然弹出一排开关，谁都不想点。
struct DYSettingsScreen: View {
    /// 清缓存后让宿主把当前视频重新挂回播放器
    var onCacheCleared: () -> Void = {}
    var offlineCandidateSource: ((Int) async throws -> [DYAweme])?
    var offlineInteractionBridge: DouyinBridge?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @AppStorage(DDAppearance.key) private var appearance = DDAppearance.dark.rawValue
    @AppStorage(DDChromeMode.key) private var chromeMode = DDChromeMode.classic.rawValue
    @AppStorage(DYAutoPiP.storageKey) private var autoPiP = false
    @AppStorage(DYPrecache.key) private var precacheNext = true
    @AppStorage(DYLaunchMute.key) private var launchMuted = false
    @AppStorage(DYHashtagFilter.storageKey) private var blockedHashtags = ""
    @AppStorage(DYFeedExtras.liveKey) private var feedLive = true
    @AppStorage(DYFeedExtras.adKey) private var feedAds = true
    @AppStorage(DYFeedExtras.productKey) private var feedProduct = true
    @AppStorage("douyin_danmaku_v1") private var danmakuEnabled = true
    @AppStorage(DYDanmakuPolicy.densityKey) private var density = DYDanmakuPolicy.Density.standard.rawValue
    @AppStorage(DYDMNotificationSettings.notifyKey) private var dmNotifications = true
    @AppStorage("douyin_muted_v1") private var muted = false
    @AppStorage("douyin_bg_play_v1") private var bgPlay = false
    @AppStorage("douyin_autoplay_v1") private var autoNext = true
    @AppStorage(DYVideoFit.preferenceKey) private var autoFit = true
    @AppStorage("douyin_wide_landscape_v1") private var landscapeOnly = false
    @AppStorage("douyin_portrait_mix_v1") private var portraitMix = false
    @AppStorage(DYVideoQuality.wifiKey) private var wifiQuality = DYVideoQuality.auto.rawValue
    @AppStorage(DYVideoQuality.cellularKey) private var cellularQuality = DYVideoQuality.auto.rawValue
    @State private var cacheBytes: Int64?
    @StateObject private var feedback = FCFeedbackStore.shared

    private var accent: Color { theme.accent.color(for: scheme) }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    // 功能中心：所有开关熔成一张表（见 neox/Features/DYFeature.swift）
                    NavigationLink {
                        DYFeatureCenterScreen()
                    } label: {
                        DDSettingRow(icon: "switch.2", tint: DDSettingTint.blue, title: "功能中心",
                                     subtitle: "全部开关在一处，含未接线的登记项") {
                            Text("\(DYFeatureCatalog.all.count) 项")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("settings.feature.center")
                    NavigationLink {
                        DYSourceCenterScreen()
                    } label: {
                        DDSettingRow(icon: "antenna.radiowaves.left.and.right", tint: DDSettingTint.green,
                                     title: "数据源", subtitle: "连通性 / 身份 / 启用") {
                            EmptyView()
                        }
                    }
                    .accessibilityIdentifier("settings.sources")
                    NavigationLink {
                        DYProxySettingsScreen()
                    } label: {
                        DDSettingRow(icon: "network", tint: DDSettingTint.gray,
                                     title: "网络与代理", subtitle: "连通性测试 / 直连优先") {
                            EmptyView()
                        }
                    }
                    .accessibilityIdentifier("settings.proxy")
                }
                Section {
                    DDSettingRow(icon: "circle.lefthalf.filled", tint: DDSettingTint.gray, title: "外观") {
                        Picker("外观", selection: $appearance) {
                            ForEach(DDAppearance.allCases) { mode in
                                Text(mode.title).tag(mode.rawValue)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 192)
                        .accessibilityIdentifier("settings.appearance")
                    }
                    DDSettingRow(icon: "rectangle.3.group.fill", tint: DDSettingTint.gray, title: "界面模式") {
                        Picker("界面模式", selection: $chromeMode) {
                            ForEach(DDChromeMode.availableCases) { m in
                                Label(m.title, systemImage: m.symbol).tag(m.rawValue)
                            }
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("settings.chrome")
                    }
                } header: { Text("界面") }

                Section {
                    DDSettingRow(icon: "speaker.slash.fill", tint: DDSettingTint.red, title: "静音",
                                 subtitle: "进来先不出声；和播放页的静音是同一个开关") {
                        Toggle("静音", isOn: $muted).labelsHidden()
                            .accessibilityIdentifier("settings.muted")
                    }
                    DDSettingRow(icon: "headphones", tint: DDSettingTint.blue, title: "听书模式",
                                 subtitle: "锁屏 / 后台继续播声音") {
                        Toggle("听书模式", isOn: $bgPlay).labelsHidden()
                            .accessibilityIdentifier("settings.bgplay")
                    }
                    DDSettingRow(icon: "play.square.stack.fill", tint: DDSettingTint.green, title: "自动连播",
                                 subtitle: "播完自动滑到下一条（默认开）") {
                        Toggle("自动连播", isOn: $autoNext).labelsHidden()
                            .accessibilityIdentifier("settings.autonext")
                    }
                    DDSettingRow(icon: "arrow.up.left.and.arrow.down.right", tint: DDSettingTint.gray, title: "铺满画面",
                                 subtitle: "裁掉黑边铺满屏；关掉就保留完整画面") {
                        Toggle("铺满画面", isOn: $autoFit).labelsHidden()
                            .accessibilityIdentifier("settings.autofit")
                    }
                } header: { Text("播放") } footer: {
                    Text("这些是「一次设定、长期生效」的偏好，所以留在设置里；每条视频上的动作（赞/评论/收藏/分享/不感兴趣/发弹幕）在播放页右侧。")
                }

                Section {
                    // 清晰度与弹幕密度是引擎参数，已搬进功能中心（单一真源，改一处就够）
                    NavigationLink {
                        DYFeatureCenterScreen()
                    } label: {
                        DDSettingRow(icon: "dial.medium", tint: DDSettingTint.blue, title: "清晰度 / 弹幕密度",
                                     subtitle: "已移到功能中心，跟其它开关放在一起") {
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                        }
                    }
                    .accessibilityIdentifier("settings.engine.center")
                } header: { Text("播放引擎") }

                Section {
                    NavigationLink {
                        DYIMChatListScreen()
                    } label: {
                        DDSettingRow(icon: "bubble.left.and.bubble.right.fill", tint: DDSettingTint.green,
                                     title: "会话（新版）",
                                     subtitle: "Telegram 观感的私信列表：本地优先取媒体、未读按服务端角标算") {
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                        }
                    }
                    .accessibilityIdentifier("settings.im.entry")
                } header: { Text("通信") } footer: {
                    Text("新版会话页在逐步接管旧的私信列表；两边读的是同一份抖音私信数据。")
                }

                Section {
                    NavigationLink {
                        DYIMConnectSettingsScreen()
                    } label: {
                        DDSettingRow(icon: "brain.head.profile", tint: DDSettingTint.blue, title: "模型与网络",
                                     subtitle: "直连自己的大模型；局域网直连或自建中继，无中心服务器") {
                            Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                        }
                    }
                    .accessibilityIdentifier("settings.im.connect")
                } header: { Text("对话背后") }

                Section {
                    DDSettingRow(icon: "speaker.slash.fill", tint: DDSettingTint.orange, title: "打开时默认静音", subtitle: "不打断正在放的音乐") {
                        Toggle("打开时默认静音", isOn: $launchMuted).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.launch.muted")
                    }
                    DDSettingRow(icon: "pip.enter", tint: DDSettingTint.orange, title: "离开应用时自动画中画") {
                        Toggle("离开应用时自动画中画", isOn: $autoPiP).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.autoPip")
                    }
                    DDSettingRow(icon: "arrow.down.circle", tint: DDSettingTint.orange,
                                 title: "自动缓存下一个视频",
                                 subtitle: "滑到下一条时秒开；关掉更省流量和存储") {
                        Toggle("自动缓存下一个视频", isOn: $precacheNext).labelsHidden()
                            .tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.precache.next")
                    }
                } header: { Text("播放") } footer: {
                    Text("环境光 / 弹幕等按默认厂商行为运行；可自由选择的开关都在「功能中心」。")
                }

                Section {
                    NavigationLink {
                        DYHashtagFilterScreen(currentTags: [], embedded: true)
                    } label: {
                        DDSettingRow(icon: "eye.slash.fill", tint: DDSettingTint.blue, title: "按关键词屏蔽视频") {
                            let n = DYHashtagFilter(rawValue: blockedHashtags).tags.count
                            Text(n == 0 ? "未设置" : "已屏蔽 \(n) 个").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("douyin.hashtags.manage")
                    DDSettingRow(icon: "rectangle.landscape.rotate", tint: DDSettingTint.blue, title: "横屏时只放横屏内容", subtitle: "横着拿或展开大屏时") {
                        Toggle("横屏时只放横屏内容", isOn: $landscapeOnly).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("douyin.landscape.only")
                    }
                    DDSettingRow(icon: "rectangle.portrait.fill", tint: DDSettingTint.blue, title: "竖屏时固定 70% 竖屏视频", subtitle: "关掉按抖音推荐原顺序") {
                        Toggle("竖屏时固定 70% 竖屏视频", isOn: $portraitMix).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.portrait.mix")
                    }
                    DDSettingRow(icon: "dot.radiowaves.left.and.right", tint: DDSettingTint.blue, title: "推荐里插入直播间") {
                        Toggle("推荐里插入直播间", isOn: $feedLive).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.feed.live")
                    }
                    DDSettingRow(icon: "megaphone.fill", tint: DDSettingTint.blue, title: "推荐里显示广告") {
                        Toggle("推荐里显示广告", isOn: $feedAds).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.feed.ads")
                    }
                    DDSettingRow(icon: "cart.fill", tint: DDSettingTint.blue, title: "显示视频商品", subtitle: "带货视频上的小黄车") {
                        Toggle("显示视频商品（小黄车）", isOn: $feedProduct).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.feed.product")
                    }
                } header: { Text("推荐") }

                Section {
                    DDSettingRow(icon: "bell.badge.fill", tint: DDSettingTint.red, title: "应用内私信通知", subtitle: "App 内收到私信时顶部弹横幅") {
                        Toggle("应用内私信通知", isOn: $dmNotifications).labelsHidden().tint(Color(uiColor: .systemGreen))
                            .accessibilityIdentifier("settings.dm.notify")
                    }
                } header: { Text("私信") }

                Section {
                    NavigationLink {
                        DYOfflineDownloadScreen(candidateSource: offlineCandidateSource, interactionBridge: offlineInteractionBridge)
                    } label: {
                        DDSettingRow(icon: "tray.and.arrow.down.fill", tint: DDSettingTint.green, title: "离线视频") { EmptyView() }
                    }
                    .accessibilityIdentifier("settings.cache.offline")
                    NavigationLink {
                        DYStorageScreen(onCleared: onCacheCleared)
                    } label: {
                        DDSettingRow(icon: "externaldrive.fill", tint: DDSettingTint.green, title: "储存空间", subtitle: "视频缓存、离线视频") {
                            if let cacheBytes {
                                Text(ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))
                                    .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            } else {
                                ProgressView().controlSize(.small)
                            }
                        }
                    }
                    .accessibilityIdentifier("settings.storage")
                } header: { Text("存储") }

                Section {
                    NavigationLink { FCFeedbackScreen() } label: {
                        DDSettingRow(icon: "exclamationmark.bubble.fill", tint: DDSettingTint.blue, title: "问题反馈", subtitle: "遇到 Bug 或有建议，告诉开发者") { EmptyView() }
                    }
                    .accessibilityIdentifier("settings.feedback")
                    NavigationLink { FCMyFeedbackScreen() } label: {
                        DDSettingRow(icon: "tray.full.fill", tint: DDSettingTint.blue, title: "我的反馈",
                                     subtitle: feedback.unreadCount > 0 ? "有 \(feedback.unreadCount) 条新进度" : nil) {
                            if feedback.unreadCount > 0 {
                                Text("\(feedback.unreadCount)").font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(.white)
                                    .frame(minWidth: 20, minHeight: 20).background(accent, in: Capsule())
                            } else if feedback.records.count > 0 {
                                Text("\(feedback.records.count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .accessibilityIdentifier("settings.myFeedback")
                } header: { Text("反馈") }

                Section {
                    NavigationLink {
                        DDAboutScreen()
                    } label: {
                        DDSettingRow(icon: "info.circle.fill", tint: DDSettingTint.gray, title: "关于 neox") {
                            Text("v\(DDUpdateChecker.currentVersion)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityIdentifier("douyin.about.entry")
                } header: { Text("关于") }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color(uiColor: .systemGroupedBackground))
            // 苹果设置同款：菜单当前值灰色，开关绿色
            .tint(.secondary)
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.accessibilityIdentifier("settings.done")
                }
            }
            .task { await loadCacheSize() }
        }
    }

    /// 只算缓存（视频 + 离线 + 图片 + 网页数据），不含 App 本体
    private func loadCacheSize() async {
        guard let u = try? await DYStorageFiles.shared.scan() else { return }
        cacheBytes = [.video, .offline, .images, .web].reduce(Int64(0)) { $0 + (u.categories[$1] ?? 0) }
    }
}

/// 设置图标块只用这 5 个系统色（苹果设置同款），按分组定色，不一行一个色
enum DDSettingTint {
    static let gray = Color(uiColor: .systemGray)
    static let blue = Color(uiColor: .systemBlue)
    static let orange = Color(uiColor: .systemOrange)
    static let green = Color(uiColor: .systemGreen)
    static let red = Color(uiColor: .systemRed)
}

/// 设置行：苹果「设置」同款 29pt 渐变圆角图标块（白图标）+ 标题 / 小字说明 + 右侧控件（与 GuoDuo 同款）。
/// `tint` 只传 DDSettingTint 这 5 个色，同一分组用同一色。
struct DDSettingRow<Trailing: View>: View {
    let icon: String
    let tint: Color
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 29, height: 29)
                .background(tint.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body).foregroundStyle(.primary).layoutPriority(1)
                if let subtitle { Text(subtitle).font(.footnote).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 2)
    }
}

/// 关于：版本、本版更新内容、开源仓库
struct DDAboutScreen: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL
    @State private var showNotes = false

    var body: some View {
        List {
            Section {
                VStack(spacing: 8) {
                    Image(systemName: "play.rectangle.on.rectangle.fill")
                        .font(.system(size: 34, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .background(theme.accent.color(for: scheme).gradient, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    Text("neox").font(.title2.weight(.bold))
                    Text("版本 \(DDAppVersion.display)")
                        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityIdentifier("douyin.about.version")
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .listRowBackground(Color.clear)
            }
            Section {
                Button { showNotes = true } label: {
                    DDSettingRow(icon: "sparkles", tint: DDSettingTint.blue, title: "本版更新内容") { link }
                }
                .accessibilityIdentifier("douyin.about.notes")
                Button { openURL(DDUpdateChecker.repoURL) } label: {
                    DDSettingRow(icon: "chevron.left.forwardslash.chevron.right", tint: DDSettingTint.gray, title: "neox 开源仓库",
                                 subtitle: DDUpdateChecker.repo) { link }
                }
                .accessibilityIdentifier("douyin.about")
            } header: { Text("版本") }
        }
        .scrollContentBackground(.hidden)
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showNotes) {
            DDReleaseNotesSheet(mode: .whatsNew(DDUpdateChecker.currentVersion))
        }
    }

    private var link: some View {
        Image(systemName: "arrow.up.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
    }
}

/// 「更多」菜单里的设置入口：点一下打开完整设置页（不再是层层子菜单）。
struct DYSettingsButton: View {
    @Environment(\.dyOpenSettings) private var open
    var body: some View {
        if let open {
            Button("设置", systemImage: "gearshape") { open() }
                .accessibilityIdentifier("douyin.settings")
        }
    }
}

extension EnvironmentValues {
    @Entry var dyOpenSettings: (() -> Void)? = nil
}

