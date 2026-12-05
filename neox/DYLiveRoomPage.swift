import SwiftUI
import UIKit
import Combine
import AVFoundation
import NeoxCore


struct DYLiveRoomPage: View {
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var scheme
    @Environment(\.horizontalSizeClass) private var hSize
    @AppStorage(DYLiveBackgroundSound.storageKey) private var backgroundSound = false
    @Environment(\.dyHingeClosed) private var hingeClosed
    let room: DYLiveRoom
    @ObservedObject var model: DYLiveModel
    let isCurrent: Bool
    let messages: [DYLiveIMEvent]
    var ticker: DYLiveIMEvent? = nil
    /// 头部：本场点赞、在线人数、前三名观众（来自弹幕数据）
    var stats = DYLiveRoomStats()
    let keyboardOverlap: CGFloat
    let input: AnyView
    let onWeb: (URL) -> Void
    var videoPane: CGRect
    var interactionPane: CGRect
    var ambientAxis: DYLiveAmbientAxis?
    /// 「更多」里的分屏/整屏入口。只有折叠屏处在可分屏姿态时才可点。
    var splitRole: DYLiveLayoutToggleRole = .hidden
    var splitAction: () -> Void = {}
    var isolationID: String
    /// 关注主播 / 读关注状态用
    @ObservedObject var bridge: DouyinBridge
    /// 点主播头像/昵称：打开原生主播主页
    var onAuthor: (DYAweme.Author) -> Void = { _ in }
    var showsPreviewFill = true
    @State private var followBusy = false
    @State private var followMsg: String?
    private var foreground: Color { theme.media.onMedia.color(for: scheme) }
    private var ownerFollowed: Bool {
        guard let author = room.ownerAuthor else { return false }
        return author.secUid.flatMap { bridge.authorFollowStates[$0] }
            ?? author.uid.flatMap { bridge.authorFollowStates[$0] }
            ?? ((author.follow ?? 0) > 0)
    }

    var body: some View {
        GeometryReader { geo in
            let video = livePane(videoPane, fallback: geo.size)
            let interaction = livePane(interactionPane, fallback: geo.size)
            let topInset = DYLiveLayoutToggle.returnTopInset(paneMinY: interaction.minY, compact: hSize == .compact,
                                                             statusHidden: model.entered)
            ZStack(alignment: .topLeading) {
                ZStack {
                if DYLivePlaybackGate.mask(isCurrent: isCurrent, ready: model.ready, failed: model.playbackError != nil) == .coverPrevious {
                    ZStack {
                        // 视频画面区出画前保持纯黑，不随亮色外观变白
                        Color.black
                        // 省电预加载截到的真实画面优先（划的过程中、现连出画前都垫着它），没有才用封面
                        let frame = model.previewFrame(for: room.id)
                        let fills = model.fillScreen && room.portrait == (geo.size.height >= geo.size.width)
                        let aspect = frame.map { $0.size.width / max($0.size.height, 1) } ?? (room.portrait ? 9.0 / 16 : 16.0 / 9)
                        let box = fills ? geo.size
                            : DYVideoFit.contentSize(container: geo.size, videoAspect: aspect, fillWidth: false)
                        Group {
                            if let frame {
                                Image(uiImage: frame).resizable().aspectRatio(contentMode: .fill)
                            } else if let cover = room.cover, let url = URL(string: cover) {
                                CachedAsyncImage(url: url) { $0.resizable().aspectRatio(contentMode: .fill) }
                                    placeholder: { Color.black }
                            }
                        }
                        .frame(width: box.width, height: box.height).clipped()
                        .position(x: geo.size.width / 2 + DYDuoMetrics.closedPortraitVideoOffset(
                                      viewport: geo.size, videoAspect: aspect, fills: fills,
                                      isDuo: DYDuoMetrics.isDuoHardware, isClosed: hingeClosed),
                                  y: geo.size.height / 2)
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .allowsHitTesting(false)
                }
                if isCurrent, room.isAudioOnly {
                    DYLiveAudioOnlyCover(room: room).placed(in: video)
                }
                if isCurrent && !model.entered {
                    Color.clear.contentShape(Rectangle()).onTapGesture { model.enterRoom() }
                }
                if isCurrent, !model.ready || model.playbackError != nil {
                    VStack(spacing: 10) {
                        if let error = model.playbackError {
                            Text(error).font(.footnote).multilineTextAlignment(.center)
                            Button("重试", action: model.retry).buttonStyle(.bordered)
                        } else {
                            ProgressView().tint(foreground)
                            // 已经垫着这一间的真实画面时不再写「连接直播…」，看起来就是马上要动的画面
                            if model.previewFrame(for: room.id) == nil { Text("连接直播…").font(.caption) }
                        }
                    }.foregroundStyle(foreground).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                }
                .placed(in: video)
                if isCurrent, let axis = ambientAxis {
                    let surface = DYLiveAdaptiveLayoutEngine.interactionSurface(
                        video: video, interaction: interaction, book: axis == .horizontal)
                    DouyinLiveAmbientBackground(
                        coverURL: room.cover.flatMap(URL.init(string:)), axis: axis, isolationID: isolationID)
                        .frame(width: surface.width, height: surface.height)
                        .padding(.leading, surface.minX)
                        .padding(.top, surface.minY)
                }
                Group {
                if !isCurrent {
                    Color.clear.allowsHitTesting(false)
                } else if model.clean {
                    // 清屏：界面上什么都不留（官方同款），点任意处或左滑恢复，再右滑退出
                    Button { withAnimation(.easeInOut(duration: 0.2)) { model.clean = false } } label: {
                        Color.clear.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("恢复直播间界面")
                    .accessibilityIdentifier("live.room.restore")
                } else if model.entered {
                    let closeOnBottom = DYLiveChromePlacement.closeOnBottomTrailing(
                        regularWidth: hSize == .regular,
                        foldActive: DYDuoMetrics.foldIsActive(geo))
                    VStack {
                        header(showsClose: !closeOnBottom)
                        Spacer(minLength: 12)
                        HStack(alignment: .bottom, spacing: 12) {
                            VStack(alignment: .leading, spacing: 12) {
                                if !messages.isEmpty || ticker != nil {
                                    // 官方：横屏只露 5 行、竖屏多几行，上沿虚化淡出
                                    DYLiveChatOverlay(messages: messages, ticker: ticker,
                                                      rows: geo.size.width > geo.size.height ? 5 : 8)
                                }
                                // 底部一排（官方同款）：输入框（表情在框里）· 礼物 · 转发 · 更多。底对齐：表情面板展开时别的按钮不跟着飘上去
                                HStack(alignment: .bottom, spacing: 10) {
                                    input
                                    // 送礼物要花抖币：打开这一间的官网页面，用抖音自己的送礼和支付确认流程，App 不代发
                                    Button { onWeb(room.webURL) } label: {
                                        Image(systemName: "gift.fill").font(.system(size: 19, weight: .semibold))
                                            .foregroundStyle(Color(red: 1.0, green: 0.36, blue: 0.55))
                                            .frame(width: 44, height: 44).ddMediaGlassCircle()
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("送礼物（打开官网直播间）")
                                    .accessibilityIdentifier("live.room.gift")
                                    ShareLink(item: room.webURL, subject: Text(room.owner),
                                              message: Text(room.title.isEmpty ? "\(room.owner) 正在直播" : "\(room.owner) 正在直播：\(room.title)")) {
                                        Image(systemName: "arrowshape.turn.up.right.fill").font(.system(size: 18, weight: .semibold))
                                            .frame(width: 44, height: 44).ddMediaGlassCircle()
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("转发直播间")
                                    .accessibilityIdentifier("live.room.share")
                                    Menu {
                                    Button("清屏", systemImage: "rectangle") { model.clean = true }
                                    Toggle("静音", systemImage: "speaker.slash", isOn: $model.muted)
                                    Toggle("后台播放", systemImage: "speaker.wave.2", isOn: $backgroundSound)
                                        .accessibilityIdentifier("live.room.backgroundSound")
                                    Menu("清晰度", systemImage: "sparkles.tv") {
                                        Picker("清晰度", selection: Binding(get: { model.quality ?? "" },
                                                                         set: { model.setQuality($0.isEmpty ? nil : $0) })) {
                                            Text("自动").tag("")
                                            ForEach(model.qualityOptions, id: \.self) { Text(DYLiveModel.qualityName($0)).tag($0) }
                                        }
                                    }
                                    .accessibilityIdentifier("live.room.quality")
                                    Button(splitRole == .restoreSplit ? "分屏" : "整屏",
                                           systemImage: splitRole == .restoreSplit ? "rectangle.split.1x2" : "rectangle.expand.vertical",
                                           action: splitAction)
                                        .disabled(splitRole == .hidden)
                                        .accessibilityIdentifier("live.room.split")
                                    Button("重新连接", systemImage: "arrow.clockwise", action: model.retry)
                                    Button("官网互动（礼物）", systemImage: "safari") { onWeb(room.webURL) }
                                    } label: { Image(systemName: "ellipsis").font(.title2).frame(width: 44, height: 44).ddMediaGlassCircle() }
                                    .accessibilityIdentifier("live.room.more")
                                }
                            }
                            .frame(maxWidth: 420, alignment: .leading)
                            if closeOnBottom {
                                Spacer(minLength: 12)
                                HStack(spacing: 4) {
                                    fillButton
                                    closeX(action: model.leaveRoom, id: "live.room.close")
                                }
                                .modifier(DYRailReservedNudge())
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, 18)
                    .padding(.trailing, hSize == .compact ? 82 : 18)
                    .padding(.top, topInset)
                    .padding(.bottom, DYLiveKeyboardLayout.bottomPadding(
                        safeBottom: geo.safeAreaInsets.bottom,
                        keyboardOverlap: isCurrent ? keyboardOverlap : 0))
                } else {
                    // 与推荐流里的直播卡同一套：下方居中「点击进入直播间」
                    // 左下「直播中」小标签 + @主播 + 标题；不挡画面中间。
                    VStack(spacing: 14) {
                        Spacer()
                        Button(action: model.enterRoom) {
                            HStack(spacing: 6) {
                                Image(systemName: "chart.bar.fill")
                                Text(room.viewers.isEmpty ? "点击进入直播间" : "点击进入直播间 · \(room.viewers)人在看")
                            }
                            .font(.subheadline)
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .background(Capsule().fill(.black.opacity(0.28)))
                            .overlay(Capsule().stroke(foreground.opacity(0.25), lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("live.room.enter")
                        VStack(alignment: .leading, spacing: 6) {
                            Text("直播中")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(RoundedRectangle(cornerRadius: 3).fill(theme.status.danger.color(for: scheme)))
                            Text("@" + room.owner).font(.headline.weight(.bold)).lineLimit(1)
                            Text(room.title.isEmpty ? "\(room.owner) 正在直播" : room.title)
                                .font(.subheadline).opacity(0.9)
                                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }
                        .themeShadow(.mediaLabel)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, hSize == .compact ? 62 : 0)
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, max(geo.safeAreaInsets.bottom, 12) + 28)
                    .overlay(alignment: .topTrailing) {
                        // 预览也一直有铺满按钮；右边距让开外屏右侧的时间 / 信号和摄像头
                        if isCurrent, showsPreviewFill {
                            fillButton
                                .padding(.top, topInset)
                                .padding(.trailing, hSize == .compact ? 82 : 18)
                        }
                    }
                }
                }
                .frame(width: interaction.width, height: interaction.height)
                .padding(.leading, interaction.minX)
                .padding(.top, interaction.minY)
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .foregroundStyle(foreground)
        }
        #if DEBUG
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("live.page.\(room.id)")
        #endif
    }

    private var avatar: some View {
        CachedAsyncImage(url: room.avatar.flatMap(URL.init(string:))) { $0.resizable().scaledToFill() }
            placeholder: { theme.media.chromeFill.color(for: scheme) }
            .frame(width: 36, height: 36).clipShape(Circle())
    }
    private func header(showsClose: Bool) -> some View {
        // 直播间唯一的返回键：与「我的 / 信息 / 网页版」页同款标题 + chevron.backward 符号。
        // 外屏和半折叠仍放左上，右上留给系统状态栏/前摄挖孔。
        // 完全展开的内屏改放右下，避免被内屏系统层盖住，并离开左下聊天和更多按钮。
        // 主视图不再挂 NavigationStack / toolbar，Duo 系统侧栏不会再多渲染一颗返回。
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Button {
                        if let author = room.ownerAuthor { onAuthor(author) }
                    } label: {
                        HStack(spacing: 8) {
                            avatar
                            VStack(alignment: .leading, spacing: 2) {
                                Text(room.owner).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                                // 官方：进房后名字下面写「本场点赞」；还没收到时先用列表里的在看人数
                                Text(stats.likeTotal.map { "\(DYLiveRoomStats.short($0))本场点赞" } ?? "\(room.viewers) 在看")
                                    .font(.caption2).monospacedDigit().lineLimit(1).fixedSize()
                                    .ddNumericTextTransition()
                                    .accessibilityIdentifier("live.room.likes")
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(room.ownerAuthor == nil)
                    .accessibilityLabel("主播 \(room.owner)，打开主页")
                    .accessibilityIdentifier("live.room.owner")
                    if room.ownerAuthor != nil, !ownerFollowed {
                        Button { Task { await followOwner() } } label: {
                            ZStack {
                                Text("关注").opacity(followBusy ? 0 : 1)
                                if followBusy { ProgressView().controlSize(.mini).tint(.white) }
                            }
                            .font(.caption.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 12).frame(height: 28)
                            .background(Capsule().fill(theme.status.danger.color(for: scheme)))
                        }
                        .buttonStyle(.plain)
                        .disabled(followBusy)
                        .accessibilityLabel("关注 \(room.owner)")
                        .accessibilityIdentifier("live.room.follow")
                    }
                }
                .padding(.trailing, room.ownerAuthor != nil && !ownerFollowed ? 4 : 12).padding(.leading, 4).padding(.vertical, 4)
                .foregroundStyle(.primary).ddMediaGlassCapsule()
                if let followMsg {
                    Text(followMsg).font(.caption2).foregroundStyle(theme.status.warning.color(for: scheme))
                        .themeShadow(.mediaLabel)
                }
            }
            .layoutPriority(1)   // 主播名 / 本场点赞先占位，右边的观众头像放不下就先去掉
            Spacer(minLength: 8)
            // 前三名观众头像 + 在线人数（官方同款）。窄屏放不下时先去掉头像，只留人数
            if stats.online != nil || stats.topViewers?.isEmpty == false {
                ViewThatFits(in: .horizontal) {
                    viewerStrip(avatars: true)
                    viewerStrip(avatars: false)
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            if showsClose {
                HStack(spacing: 0) {
                    fillButton
                    closeX(action: model.leaveRoom, id: "live.room.close")
                }
            }
        }
    }

    private func followOwner() async {
        guard let author = room.ownerAuthor, !followBusy, !ownerFollowed else { return }
        followBusy = true
        defer { followBusy = false }
        let failure: String?
        do { failure = try await bridge.followVideoAuthor(author) } catch { failure = "关注失败：" + error.localizedDescription }
        DYLiveModel.log("DDLIVE_FOLLOW room=\(room.id) ok=\(failure == nil)")
        followMsg = failure
        guard failure != nil else { return }
        try? await Task.sleep(for: .seconds(3))
        if followMsg == failure { followMsg = nil }
    }
    private func viewerStrip(avatars: Bool) -> some View {
        HStack(spacing: 6) {
            if avatars, let tops = stats.topViewers, !tops.isEmpty {
                HStack(spacing: -8) {
                    ForEach(Array(tops.prefix(3).enumerated()), id: \.offset) { _, url in
                        CachedAsyncImage(url: URL(string: url)) { $0.resizable().scaledToFill() }
                            placeholder: { Color.white.opacity(0.18) }
                            .frame(width: 30, height: 30).clipShape(Circle())
                            .overlay(Circle().stroke(.white.opacity(0.55), lineWidth: 1))
                    }
                }
                .accessibilityHidden(true)
            }
            if let n = stats.online {
                Text(DYLiveRoomStats.short(n))
                    .font(.footnote.weight(.semibold)).monospacedDigit()
                    .ddNumericTextTransition()
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(Capsule().fill(.black.opacity(0.28)))
                    .accessibilityLabel("\(n) 人在线")
                    .accessibilityIdentifier("live.room.online")
            }
        }
        .fixedSize()
    }

    /// 铺满 / 还原（预览和进房都一直显示）：画面和屏幕同方向时裁剪铺满（横对横、竖对竖）；方向不同点了画面不变
    private var fillButton: some View {
        Button { withAnimation(.easeInOut(duration: 0.2)) { model.fillScreen.toggle() } } label: {
            Image(systemName: model.fillScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(theme.media.onMedia.color(for: scheme))
                .frame(width: 34, height: 34)
                .background(Circle().fill(.black.opacity(0.28)))
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.fillScreen ? "还原画面" : "铺满全屏")
        .accessibilityIdentifier("live.room.fill")
    }

    /// 退出直播间：官方直播间同款的小 × 圆钮（不再是「返回」胶囊）
    private func closeX(action: @escaping () -> Void, id: String) -> some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(theme.media.onMedia.color(for: scheme))
                .frame(width: 34, height: 34)
                .background(Circle().fill(.black.opacity(0.28)))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("退出直播间")
        .accessibilityIdentifier(id)
    }
}
