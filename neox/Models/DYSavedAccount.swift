import Foundation

/// 多账号：每个账号存一份抖音网页的登录 cookie，切换 = 换 cookie + 重载签名页。
/// 这里只放展示信息；cookie 是登录凭据，整份存 Keychain（见 DYAccountStore）。
/// - 「退出登录」只清本机登录态（删 cookie），不调抖音的登出接口——调了会让抖音作废这份凭据，存着的账号就切不回来了
/// - 「移除账号」才把存着的凭据一起删掉
struct DYSavedAccount: Codable, Identifiable, Equatable {
    var id: String          // 抖音 uid
    var name: String
    var avatar: String?
    var secUid: String
    var savedAt: Date
}
