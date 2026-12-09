import SwiftUI

/// 根部三个标签（INS 风格：图标 + 小字，选中填色加粗）。
/// 三个标签：发现 / 信息 / 我。
/// 发现是第一入口（AI + 信息检索是这个 App 的主张），信息（对话）在第二格，
/// 我 只放身份与数据源配置 —— 三个页面共用一套骨架：大标题 + 右上角动作 + 列表/画布。
/// 顺序就是声明顺序（allCases），改动顺序会改变用户的肌肉记忆，判据会查这个顺序。
enum DYRootTab: String, CaseIterable, Identifiable {
    case discover, messages, mine
    var id: String { rawValue }
    var title: String {
        switch self {
        case .discover: "发现"
        case .messages: "信息"
        case .mine: "我"
        }
    }
    var symbol: String {
        switch self {
        case .discover: "sparkles"
        case .messages: "bubble.left.and.bubble.right"
        case .mine: "person.crop.circle"
        }
    }
    var filledSymbol: String {
        switch self {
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
                Button { onSelect(tab) } label: {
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
