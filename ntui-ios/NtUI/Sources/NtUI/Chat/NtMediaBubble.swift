// nt-ui::chat::media —— 图片消息气泡。
//
// 吸收 Telegram `ChatMessageInteractiveMediaBadge` + `AsyncDisplayKit`
// 图片节点的三条「不跳版」纪律：
// 1. **先占位再加载**：图片消息在解码前就必须有确定的宽高（来自
//    `aspectRatio`），否则图片一到，整段聊天记录会跳动；
// 2. **高度上限 + 宽度比例**：竖图不无限拉高（限制在 1.4 倍容器宽），
//    横图按比例缩，超出裁剪 —— Telegram 同款（有 maxHeight 规则）；
// 3. **时间戳压在图上的深色渐层上**（不是白字直接压在图上）：
//    亮图暗图都能读，这是唯一不依赖图片内容的可读性保证；
// 4. **圆角/尾巴与文本气泡共用 NtBubbleShape**：媒体消息也是消息，
//    分组合并规则必须一致。
//
// 本层不加载网络图：`image` 由调用方给（AsyncImage / 本地 UIImage），
// 框架只负责占位色、几何、裁剪与元信息叠加。

import SwiftUI

/// 图片消息的内容模型。
public struct NtPhotoPayload: Sendable, Equatable {
    /// 宽 / 高（> 0）。用于加载前占位，避免布局跳动。
    public let aspectRatio: CGFloat
    /// 加载前/失败时的占位底色（Telegram 用主色平均色，这里由调用方给）
    public let placeholder: NtRGBA
    /// 无障碍描述（必填：图片不能没有替代文本）
    public let accessibilityDescription: String
    /// 图片下方说明文字（可空）
    public let caption: String?

    public init(
        aspectRatio: CGFloat,
        placeholder: NtRGBA,
        accessibilityDescription: String,
        caption: String? = nil
    ) {
        self.aspectRatio = max(0.1, aspectRatio)
        self.placeholder = placeholder
        self.accessibilityDescription = accessibilityDescription
        self.caption = caption
    }
}

public enum NtMediaMetrics {
    /// 单条消息最大宽度（待定比例，最终由容器宽 × 比例决定）
    public static let maxWidthRatio: CGFloat = 0.76
    /// 最大高度 = 容器宽 × 该系数（竖图不无限拉高；手机截图 9:19.5 会命中）
    public static let maxHeightRatio: CGFloat = 1.2
    /// 长宽比夹紧区间：低于 0.5（超长竖图）与高于 3.2（超长横图）统一裁剪
    public static let minAspectRatio: CGFloat = 0.5
    public static let maxAspectRatio: CGFloat = 3.2

    /// 图片框尺寸：给定容器宽与长宽比，算出 (宽, 高)。
    /// 两道限制同时生效：比例夹紧 + 高度上限（后者兜住 9:19.5 这类手机截图）。
    public static func photoSize(containerWidth: CGFloat, aspectRatio: CGFloat) -> CGSize {
        let ratio = min(max(aspectRatio, minAspectRatio), maxAspectRatio)
        let maxW = containerWidth * maxWidthRatio
        let maxH = containerWidth * maxHeightRatio
        var w = maxW
        var h = w / ratio
        if h > maxH {
            h = maxH
            w = h * ratio
        }
        return CGSize(width: w.rounded(), height: h.rounded())
    }
}

public struct NtMediaBubble: View {
    let message: NtChatMessage
    let photo: NtPhotoPayload
    let neighbors: NtBubbleNeighbors
    let corners: NtBubbleCorners
    let containerWidth: CGFloat
    /// 已加载的图片（nil = 用占位色）
    let image: Image?
    @Environment(\.ntTheme) private var theme
    @Environment(\.layoutDirection) private var layoutDirection

    public init(
        message: NtChatMessage,
        photo: NtPhotoPayload,
        neighbors: NtBubbleNeighbors = .single,
        corners: NtBubbleCorners? = nil,
        containerWidth: CGFloat = 390,
        image: Image? = nil
    ) {
        self.message = message
        self.photo = photo
        self.neighbors = neighbors
        self.corners = corners ?? NtBubbleCorners.canonical(theme: .light)
        self.containerWidth = containerWidth
        self.image = image
    }

    private var size: CGSize {
        NtMediaMetrics.photoSize(containerWidth: containerWidth, aspectRatio: photo.aspectRatio)
    }

    public var body: some View {
        let onTrailing = NtBubbleSide.isTrailing(isOutgoing: message.isOutgoing, layoutDirection: layoutDirection)
        let tailOnLeading = NtBubbleSide.tailOnLeading(isOutgoing: message.isOutgoing, layoutDirection: layoutDirection)
        let radii = corners.radii(incoming: tailOnLeading, neighbors: neighbors)
        let shape = NtBubbleShape(radii: radii, incoming: tailOnLeading)
        let hasCaption = !(photo.caption ?? "").isEmpty

        HStack(alignment: .bottom, spacing: 0) {
            if onTrailing { Spacer(minLength: 0) }

            VStack(alignment: .leading, spacing: 0) {
                photoBox
                    .frame(width: size.width, height: size.height)
                    .clipShape(shape)
                    .overlay(alignment: .bottomTrailing) { timeBadge }
                    .padding(tailOnLeading ? .leading : .trailing, shape.tailOutset)

                if hasCaption {
                    Text(photo.caption ?? "")
                        .ntText(NtToken.Typography.bodyLg, color: message.isOutgoing ? theme.chat.outgoingText : theme.chat.incomingText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: size.width - 20, alignment: .leading)
                        .background(
                            NtBubbleShape(radii: captionRadii(radii), incoming: !message.isOutgoing)
                                .fill((message.isOutgoing ? theme.chat.outgoingBubble : theme.chat.incomingBubble).color)
                        )
                        .padding(tailOnLeading ? .leading : .trailing, shape.tailOutset)
                }
            }
            .frame(maxWidth: containerWidth * NtMediaMetrics.maxWidthRatio, alignment: onTrailing ? .trailing : .leading)

            if !onTrailing { Spacer(minLength: 0) }
        }
        .padding(onTrailing ? .trailing : .leading, theme.geometry.space4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
    }

    // MARK: - 组成

    private var photoBox: some View {
        ZStack {
            photo.placeholder.color
            if let image {
                image.resizable().scaledToFill()
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 26, weight: .light))
                    .foregroundStyle(theme.contrastText(on: photo.placeholder).withAlpha(0.5).color)
            }
        }
        .clipped()
        .contentShape(Rectangle())
    }

    /// 时间戳压在「深色渐层」上（亮图暗图都可读）。
    private var timeBadge: some View {
        HStack(spacing: 3) {
            Text(NtBubble.timeString(message.date))
                .ntText(NtToken.Typography.caption, weight: .medium, color: .token("#FFFFFFF0"))
                .monospacedDigit()
            if message.isOutgoing {
                Image(systemName: message.delivery == .read ? "checkmark" : "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(NtRGBA.token("#FFFFFFE0").color)
            }
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill(NtRGBA.token("#00000059").color))
        .padding(6)
    }

    private var accessibilityText: String {
        var parts: [String] = []
        if !message.isOutgoing { parts.append(message.authorName) }
        parts.append(photo.accessibilityDescription)
        if let caption = photo.caption, !caption.isEmpty { parts.append(caption) }
        parts.append(NtBubble.timeString(message.date))
        return parts.joined(separator: "，")
    }

    /// 有 caption 时，图片部分只有上两角需要大圆角，下两角交给 caption 块。
    private func captionRadii(_ base: NtBubbleRadii) -> NtBubbleRadii {
        NtBubbleRadii(
            topLeading: 0,
            topTrailing: 0,
            bottomLeading: base.bottomLeading,
            bottomTrailing: base.bottomTrailing,
            drawTail: false
        )
    }
}
