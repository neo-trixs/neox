import SwiftUI

/// 根部四个标签（iOS 原生观感：图标 + 小字，选中填色加粗）。
/// 顺序：推荐 / 发现 / 信息 / 我。
///
/// 为什么「推荐」在最左且是默认落点：它承载的是**内容本身**（抖音以及后续 bilibili 等
/// 视频·图文·音乐的融合流）。打开 App 第一眼应该是内容，不是导航；「发现」退成第二个
/// 入口，管的是「从哪些源找」；「信息」是对话；「我」是第一级的**账号列表**（多平台），
/// 点进去才是某个平台的个人主页。
///
/// 顺序就是声明顺序（allCases），改动顺序会改变用户的肌肉记忆，判据会查这个顺序。
enum DYRootTab: String, CaseIterable, Identifiable {
    case recommend, discover, messages, mine
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recommend: "推荐"
        case .discover: "发现"
        case .messages: "信息"
        case .mine: "我"
        }
    }
    var symbol: String {
        switch self {
        case .recommend: "play.rectangle.on.rectangle"
        case .discover: "sparkles"
        case .messages: "bubble.left.and.bubble.right"
        case .mine: "person.crop.circle"
        }
    }
    var filledSymbol: String {
        switch self {
        case .recommend: "play.rectangle.on.rectangle.fill"
        case .discover: "sparkles"
        case .messages: "bubble.left.and.bubble.right.fill"
        case .mine: "person.crop.circle.fill"
        }
    }
}

/// 底部标签栏：压在视频上（INS / 抖音同款位置），不占内容高度。
/// 只用图标 + 小字，不加胶囊/毛玻璃 —— 视频本身的对比度已经够，再加一层反而脏。
struct DYBottomTabBar: View {
    var selected: DYRootTab
    var unread: Int = 0
    let onSelect: (DYRootTab) -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            ForEach(DYRootTab.allCases) { tab in
                Button {
                    // 换 tab 只给「划过」那一档轻震：这是最频繁的动作，重了会烦
                    if tab != selected { DYHaptics.play(.selection) }
                    onSelect(tab)
                } label: {
                    VStack(spacing: 4) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: tab == selected ? tab.filledSymbol : tab.symbol)
                                .font(.system(size: 21, weight: tab == selected ? .semibold : .regular))
                            if tab == .messages, unread > 0 {
                                Text(unread > 99 ? "99+" : "\(unread)")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color(hex: 0x0088CC)))
                                    .offset(x: 12, y: -6)
                            }
                        }
                        .frame(height: 24)
                        Text(tab.title)
                            .font(.system(size: 10, weight: tab == selected ? .semibold : .regular))
                    }
                    .foregroundStyle(.white.opacity(tab == selected ? 1 : 0.72))
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                    .padding(.bottom, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("douyin.tab.\(tab.rawValue)")
                .accessibilityLabel(tab.title)
                .accessibilityValue(tab == selected ? "已选择" : "")
            }
        }
        .padding(.horizontal, 6)
        .background(alignment: .bottom) {
            // 只给底部一条渐变，保证白字在亮画面也看得清；不整块加底，避免盖住视频
            LinearGradient(colors: [.black.opacity(0), .black.opacity(0.5)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
    }
}
