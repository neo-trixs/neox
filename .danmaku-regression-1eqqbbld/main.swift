import Foundation
struct DYDanmaku: Identifiable, Decodable, Equatable {
    let id: String
    let text: String
    let offset: Double      // 秒
}

enum DYDanmakuPolicy {
    static let laneHeight: CGFloat = 28
    static let gap: CGFloat = 28
    static let densityKey = "douyin_video_danmaku_density_v1"
    /// 10 秒内重复弹幕去重：固定开
    static let deduplicate = true

    enum Density: Int, CaseIterable, Identifiable {
        case sparse = 0, standard = 1, dense = 2
        var id: Int { rawValue }
        var title: String {
            switch self { case .sparse: "稀疏"; case .standard: "标准"; case .dense: "密集" }
        }
        var maxLanes: Int {
            switch self { case .sparse: 2; case .standard: 4; case .dense: 6 }
        }
        var maxPerSecond: Int {
            switch self { case .sparse: 1; case .standard: 2; case .dense: 4 }
        }
    }
    struct Region { let top: CGFloat; let bottom: CGFloat; let lanes: Int }
    struct Placed { let d: DYDanmaku; let lane: Int; let width: CGFloat; let dur: Double; let start: Double }

    static func region(height: CGFloat, topInset: CGFloat, density: Density) -> Region {
        guard height.isFinite, height >= 0, topInset.isFinite else { return Region(top: 0, bottom: 0, lanes: 0) }
        let bottom = height / 3
        let top = max(0, topInset) + 100
        let available = max(0, ((bottom - top) / laneHeight).rounded(.down))
        return Region(top: top, bottom: bottom, lanes: Int(min(CGFloat(density.maxLanes), available)))
    }

    static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "zh_CN"))
            .split(whereSeparator: { $0.isWhitespace }).joined()
    }

    static func layout(_ items: [DYDanmaku], w: CGFloat, lanes: Int, speed: CGFloat,
                       density: Density, deduplicate: Bool) -> [Placed] {
        guard w.isFinite, w > 0, speed.isFinite, speed > 0, lanes > 0 else { return [] }
        let laneCount = min(lanes, density.maxLanes)
        var free = Array(repeating: -Double.infinity, count: laneCount)
        var out: [Placed] = []
        var seenIDs = Set<String>(), lastShown: [String: Double] = [:]
        // 源数据一扎堆就只放前几条、后面直接丢，视觉上会「一片一片」。
        // 改成：能放就放在原时刻；轨道都占着就顺延（最多 2.5 秒），把成团的弹幕摊成连续流。
        let maxDelay = 2.5
        let sorted = items.enumerated().filter { $0.element.offset.isFinite && $0.element.offset >= 0 }
            .sorted { $0.element.offset == $1.element.offset ? $0.offset < $1.offset : $0.element.offset < $1.element.offset }
        for entry in sorted {
            let d = entry.element
            let text = normalized(d.text)
            guard !d.id.isEmpty, !text.isEmpty, !seenIDs.contains(d.id) else { continue }
            if deduplicate, let last = lastShown[text], d.offset - last < 10 { continue }
            let width = d.text.unicodeScalars.reduce(CGFloat(6)) { $0 + ($1.value < 0x2E80 ? 9 : 16) }
            // 选最早空出来的轨道
            var lane = -1
            var start = Double.infinity
            for (i, f) in free.enumerated() {
                let candidate = max(d.offset, f)
                if candidate < start { start = candidate; lane = i }
            }
            guard lane >= 0, start - d.offset <= maxDelay else { continue }
            free[lane] = start + Double((width + gap) / speed)
            out.append(Placed(d: d, lane: lane, width: width, dur: Double((w + width) / speed), start: start))
            seenIDs.insert(d.id); lastShown[text] = d.offset
        }
        return out
    }
}



func synthetic(_ id: String, _ text: String, _ time: Double) -> DYDanmaku {
    DYDanmaku(id: "synthetic-" + id, text: text, offset: time)
}
let mode = CommandLine.arguments[1]
func emit(_ value: Any) {
    let data = try! JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])
    print(String(data: data, encoding: .utf8)!)
}
fileprivate func placed(_ items: [DYDanmaku], lanes: Int = 6, speed: CGFloat = 10000,
            density: DYDanmakuPolicy.Density = .dense, dedup: Bool = false, w: CGFloat = 390) {
    let result = DYDanmakuPolicy.layout(items, w: w, lanes: lanes,
                                      speed: speed, density: density, deduplicate: dedup)
    emit(result.map { p in
        ["id": p.d.id, "text": p.d.text, "offset": p.d.offset, "start": p.start,
         "lane": p.lane, "width": Double(p.width), "dur": p.dur] as [String: Any]
    })
}
switch mode {
case "region":
    var rows: [[String: Any]] = []
    for height: CGFloat in [0, 80, 192, 240, 276, 300, 600, 844, 1200, 2400] {
        for inset: CGFloat in [-20, 0, 20, 59, 200] {
            for raw in 0...2 {
                let d = DYDanmakuPolicy.Density(rawValue: raw)!
                let r = DYDanmakuPolicy.region(height: height, topInset: inset, density: d)
                rows.append(["height": Double(height), "inset": Double(inset), "density": raw,
                             "top": Double(r.top), "bottom": Double(r.bottom), "lanes": r.lanes,
                             "maxLanes": d.maxLanes, "maxPerSecond": d.maxPerSecond,
                             "laneHeight": Double(DYDanmakuPolicy.laneHeight),
                             "gap": Double(DYDanmakuPolicy.gap)])
            }
        }
    }
    emit(rows)
case "density0", "density1", "density2":
    let raw = Int(String(mode.last!))!
    // 真实速度（约 85pt/s）才会体现轨道占用与顺延，极快速度下轨道永远空闲、密度无差别
    placed((0..<240).map { synthetic("burst-\($0)", "合成密度 \($0)", Double($0) * 0.025) },
           speed: 85, density: DYDanmakuPolicy.Density(rawValue: raw)!)
case "normalize":
    placed([synthetic("a", " ＨｅＬＬＯ　World ", 0),
            synthetic("b", "hello world", 1), synthetic("c", "HELLO\nWORLD", 2),
            synthetic("d", "h e l l o w o r l d", 3),
            synthetic("e", "另一条", 4), synthetic("f", "😀", 5),
            synthetic("g", "😃", 6)], dedup: true)
case "cooldown":
    placed([synthetic("a", "冷却合成", 0), synthetic("b", "冷却合成", 9.999),
            synthetic("c", "冷却合成", 10), synthetic("d", "冷却合成", 20.001)], dedup: true)
case "dedupOff":
    placed([synthetic("a", "相同文本", 0), synthetic("b", "相同文本", 1),
            synthetic("a", "不同文本但相同ID", 2)], dedup: false)
case "dedupOnIDs":
    placed([synthetic("a", "文本一", 0), synthetic("a", "文本二", 1),
            synthetic("b", "文本三", 2)], dedup: true)
case "invalid":
    placed([synthetic("negative", "负数", -1), synthetic("nan", "非数", .nan),
            synthetic("inf", "无穷", .infinity), synthetic("ninf", "负无穷", -.infinity),
            synthetic("empty", "", 0), synthetic("blank", " \t\n　", 1),
            synthetic("valid", "有效合成", 2)])
case "zero":
    placed([synthetic("a", "零轨道合成", 0)], lanes: 0)
case "collision":
    placed((0..<200).map { synthetic("collision-\($0)", "很长的合成弹幕用于检查尾部间距 \($0)", Double($0) * 0.1) },
           lanes: 2, speed: 100)
case "deterministic":
    placed((0..<120).map { synthetic("tie-\($0)", "相同时间戳合成 \($0)", Double($0 / 8)) })
case "widths":
    var rows: [[String: Any]] = []
    for w: CGFloat in [240, 390, 768, 1024] {
        let r = DYDanmakuPolicy.layout([synthetic("width", "合成宽度", 0)], w: w,
                    lanes: 1, speed: 100, density: .dense, deduplicate: false)
        rows.append(["w": Double(w), "count": r.count,
                     "width": r.first.map { Double($0.width) } ?? -1,
                     "dur": r.first?.dur ?? -1])
    }
    emit(rows)
case "empty": placed([])
default: fatalError("Unknown synthetic test case")
}
