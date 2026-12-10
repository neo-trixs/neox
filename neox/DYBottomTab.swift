import SwiftUI

/// 根部三个标签（iOS 原生观感：图标 + 小字，选中填色加粗）。
/// 顺序：首页 / 消息 / 我（与参考图一致）。
///
/// 为什么「推荐」在最左且是默认落点：它承载的是**内容本身**（抖音以及 bilibili 等
/// 视频·图文·音乐的融合流）。打开 App 第一眼应该是内容，不是导航。
/// 原来第二个入口「发现」已经移除（它的作用——按源浏览——被两件事吸收了：
/// 融合流里本来就混着各源的内容，而「从哪些源取数」属于设置里的数据源管理）。
/// 「信息」这个标签已移除（用户口径）：私信入口收进「我 → 信息」，底栏只留内容与账号。
/// 「我」仍然是第一级的**账号列表**（多平台），点进去才是某个平台的主页。
///
/// 顺序就是声明顺序（allCases），改动顺序会改变用户的肌肉记忆，判据会查这个顺序。
enum DYRootTab: String, CaseIterable, Identifiable {
    case recommend, messages, mine
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recommend: "首页"
        case .messages: "消息"
        case .mine: "我"
        }
    }
    var symbol: String {
        switch self {
        case .recommend: "play.rectangle.on.rectangle"
        case .messages: "bubble.left.and.bubble.right"
        case .mine: "person.crop.circle"
        }
    }
    var filledSymbol: String {
        switch self {
        case .recommend: "play.rectangle.on.rectangle.fill"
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
            // 液态玻璃：材质本身负责"压住画面"，渐变只保证白字在亮画面也读得清。
            // 不再是纯渐变——纯渐变在纯白画面上会把图标吃掉。
            ZStack(alignment: .bottom) {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .mask(LinearGradient(colors: [.clear, .black.opacity(0.35), .black],
                                         startPoint: .top, endPoint: .bottom))
                LinearGradient(colors: [.black.opacity(0), .black.opacity(0.35)],
                               startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea(edges: .bottom)
            .allowsHitTesting(false)
            .overlay(alignment: .top) {
                // 玻璃上沿一道极细高光（Mac 那套液玻璃的边缘感）
                Rectangle().fill(Color.white.opacity(0.12)).frame(height: 0.5)
            }
        }
    }
}
