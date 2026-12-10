// nt-ui::components::avatar —— 头像与在线点。
//
// 吸收 Telegram `AvatarNode` + `AvatarPlaceholderColors` 的两条做法：
// 1. **无图时用确定性配色**：按 id 哈希在色板里取色，同一个人永远同色，
//    不会每次刷新换色（Telegram 的 placeholder color 就是这样）；
// 2. **在线点带描边**：点压在头像上时外圈填 surface，否则头像色透上来会糊；
//    描边宽度随尺寸缩放（大图 2.5pt，小图 2pt）。
//
// 不引入远程图依赖：本层的 image 由调用方给（AsyncImage / 本地图），
// 框架只负责几何、配色与无障碍标签。

import SwiftUI

public struct NtAvatar: View {
    public enum Presence: Sendable {
        case none
        case online
        case offline
        /// 「最近在线」：半透明在线点
        case recently
    }

    let initials: String
    /// 稳定哈希键（用户/群 id）。空则用 initials 哈希。
    let seed: String
    let size: CGFloat
    let presence: Presence
    @Environment(\.ntTheme) private var theme

    public init(initials: String, seed: String = "", size: CGFloat = 44, presence: Presence = .none) {
        self.initials = initials
        self.seed = seed
        self.size = size
        self.presence = presence
    }

    public var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Circle()
                .fill(fillColor.color)
                .frame(width: size, height: size)
                .overlay(
                    Text(displayInitials)
                        .ntText(step, weight: .semibold, color: textColor)
                        .minimumScaleFactor(0.5)
                        .lineLimit(1)
                        .padding(size * 0.12)
                )

            if presence != .none {
                Circle()
                    .fill(presenceColor.color)
                    .frame(width: dotSize, height: dotSize)
                    .overlay(
                        Circle().strokeBorder(theme.colors.surface.color, lineWidth: dotRing)
                    )
                    .offset(x: dotSize * 0.12, y: dotSize * 0.12)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(initials)
    }

    // MARK: - 派生

    /// 头像综合色（Telegram placeholder 色板的本地版本：8 个稳定色）。
    private var fillColor: NtRGBA {
        let palette: [NtRGBA] = [
            theme.colors.clayAccent,
            theme.colors.stateInfo,
            theme.colors.stateSuccess,
            theme.colors.stateAttention,
            theme.colors.stateWarning,
            theme.colors.inkMuted,
            theme.colors.accent,
            theme.colors.stateDanger,
        ]
        let key = seed.isEmpty ? initials : seed
        // FNV-1a：跨平台稳定（Swift 的 hashValue 每进程随机，不能用）
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in key.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x1000_0000_01b3
        }
        return palette[Int(hash % UInt64(palette.count))]
    }

    private var textColor: NtRGBA {
        theme.contrastText(on: fillColor).withAlpha(0.96)
    }

    private var displayInitials: String {
        let trimmed = initials.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "?" }
        return String(trimmed.prefix(2)).uppercased()
    }

    private var step: NtToken.TypeStep {
        size >= 56 ? NtToken.Typography.heading2 : (size >= 36 ? NtToken.Typography.bodyLg : NtToken.Typography.bodySm)
    }

    private var dotSize: CGFloat { max(10, size * 0.26) }
    private var dotRing: CGFloat { max(1.5, dotSize * 0.16) }

    private var presenceColor: NtRGBA {
        switch presence {
        case .none: return .token("#00000000")
        case .online: return theme.chat.presenceOnline
        case .offline: return theme.colors.inkMuted.withAlpha(0.8)
        case .recently: return theme.chat.presenceOnline.withAlpha(0.55)
        }
    }
}
