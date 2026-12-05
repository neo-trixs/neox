import SwiftUI
import Combine
import AVFoundation
import Photos


#if DEBUG
/// 真机自检：用 App 里真实的接口函数逐个跑一遍（登录态），结果写 ddlog，不用点界面
@MainActor enum DDSelfTest {
    static func run(_ b: DouyinBridge) async {
        try? await Task.sleep(nanoseconds: 5_000_000_000)
        func log(_ s: String) { DYLiveModel.log("DDSELF " + s) }
        await b.debugExportCookies()
        do { let u = try await b.selfProfile(); log("self ok name=\(u.name) likes=\(u.likes) works=\(u.works) sec=\(u.secUid.prefix(10))") }
        catch { log("self FAIL \(error.localizedDescription)") }
        for k in DYListKind.allCases {
            do {
                let r = try await b.myList(k, cursor: "0")
                let playable = r.items.filter { $0.play != nil || !$0.images.isEmpty }.count
                log("\(k.title) ok n=\(r.items.count) playable=\(playable) more=\(r.hasMore) cur=\(r.cursor) first=\(r.items.first?.desc.prefix(16) ?? "-")")
                if r.hasMore {
                    let r2 = try await b.myList(k, cursor: r.cursor)
                    log("\(k.title) page2 n=\(r2.items.count) dup=\(Set(r.items.map(\.id)).intersection(r2.items.map(\.id)).count)")
                }
            } catch { log("\(k.title) FAIL \(error.localizedDescription)") }
        }
        do { let r = try await b.followFeed(cursor: "0"); log("关注 ok n=\(r.items.count) more=\(r.hasMore) first=\(r.items.first?.author.name ?? "-")") }
        catch { log("关注 FAIL \(error.localizedDescription)") }
        do {
            let r = try await b.search("猫", offset: "0")
            log("搜索 ok n=\(r.items.count) more=\(r.hasMore) cur=\(r.cursor) first=\(r.items.first?.desc.prefix(16) ?? "-")")
            if r.hasMore { let r2 = try await b.search("猫", offset: r.cursor); log("搜索 page2 n=\(r2.items.count)") }
        } catch { log("搜索 FAIL \(error.localizedDescription)") }
        let sug = await b.suggest("猫"); log("联想 n=\(sug.count) first=\(sug.first?.word ?? "-")")
        log("done")
    }
}
#endif

extension ToolbarContent {
    @ToolbarContentBuilder func dyVerticalPreferred() -> some ToolbarContent {
        #if NEOX_DUO_APIS
        if #available(iOS 27.1, *) { self.axisBehavior(.verticalPreferred) }
        else { self }
        #else
        self
        #endif
    }
}
