import Foundation
import Testing
import NeoxCore

/// 分享链接解析：抖音长链 / 短链 / 分享文案 / modal_id 四种入口。
/// （从 XCTest 换到 Swift Testing，见 DYCancellableTests 顶部的说明。）

@Test func longVideoLink() {
    #expect(DYShareLink.target(in: "https://www.douyin.com/video/7705001843541851839") == .video("7705001843541851839"))
}

@Test func douyinAppShareText() {
    let text = "8.97 复制打开抖音，看看【某某的作品】今天的风景 # 旅行 https://v.douyin.com/iRNBho6u/ CuF:/ 08/03 a@n.QX"
    #expect(DYShareLink.target(in: text) == .short(URL(string: "https://v.douyin.com/iRNBho6u/")!))
}

@Test func iesShareRedirectTarget() {
    let url = URL(string: "https://www.iesdouyin.com/share/video/7298145681699622182/?region=CN&mid=1&from=web_code_link")!
    #expect(DYShareLink.videoID(in: url) == "7298145681699622182")
}

@Test func modalID() {
    #expect(DYShareLink.target(in: "https://www.douyin.com/jingxuan?modal_id=7705001843541851839") == .video("7705001843541851839"))
}

@Test func noteLink() {
    #expect(DYShareLink.target(in: "看这个 https://www.douyin.com/note/7705001843541851839 好看") == .video("7705001843541851839"))
}

@Test func ignoresOtherLinks() {
    #expect(DYShareLink.target(in: "https://www.douyin.com/user/MS4wLjABAAAA") == nil)
    #expect(DYShareLink.target(in: "https://example.com/video/7705001843541851839") == nil)
    #expect(DYShareLink.target(in: "没有链接的文字") == nil)
}

@Test func shareTextRoundTrips() {
    let text = "今天的风景 # 旅行 https://www.douyin.com/video/7705001843541851839 复制此链接，打开抖音搜索，直接观看视频！"
    #expect(DYShareLink.target(in: text) == .video("7705001843541851839"))
}
