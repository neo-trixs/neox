import QuartzCore
import SwiftUI
import Combine
import WebKit
import AVFoundation
import PhotosUI


/// 评论区位置记忆（内存里，按视频 id，最多记 20 条视频）。
/// 关掉评论区再打开：不重新加载，评论、展开的楼中楼、点赞状态原样恢复，并滚回上次看到的那条。
@MainActor
final class DYCommentMemory {
    static let shared = DYCommentMemory()
    struct Entry {
        var items: [DYComment]; var cursor: Int; var hasMore: Bool; var total: Int
        var replies: [String: [DYComment]]; var replyCursor: [String: Int]; var replyMore: [String: Bool]
        var digged: Set<String>; var diggShown: [String: Int]
        var topID: String?
    }
    private var store: [String: Entry] = [:]
    private var order: [String] = []
    private let limit = 20

    func put(_ id: String, _ e: Entry) {
        store[id] = e
        order.removeAll { $0 == id }; order.append(id)
        while order.count > limit { store[order.removeFirst()] = nil }
    }
    /// 取出不删：同一条视频反复开关都能恢复
    func take(_ id: String) -> Entry? { store[id] }
}
