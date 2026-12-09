//
//  DYDiscoverDedupe.swift
//  多个来源合并成一条流之前，先把同一件事去重。
//
//  为什么必须做：多个来源抓同一类站点，同一部片子会在 3-4 个源里各出现一次。
//  「融合」如果只是拼在一起，用户第一屏就会看到四张一样的封面。
//
//  去重口径（从严到宽，命中一条就算同一件事）：
//   1. 可播放地址完全相同 —— 是同一个文件
//   2. 规范化标题 + 类型相同 —— 同一个东西的两次收录
//
//  保留谁：可播 > 有封面 > 有摘要 > 标题更长（标题更长通常信息更足）
//

import Foundation

public struct DYDiscoverDuplicate: Equatable {
    public let kept: String
    public let dropped: [String]

    public init(kept: String, dropped: [String]) {
        self.kept = kept
        self.dropped = dropped
    }
}

public enum DYDiscoverDedupe {
    /// 标题规范化：全角转半角、去空白与标点，只留字母数字与汉字
    public static func normalize(_ title: String) -> String {
        let folded = title.folding(options: [.widthInsensitive, .caseInsensitive], locale: nil)
        let kept = folded.unicodeScalars.filter { scalar in
            CharacterSet.alphanumerics.contains(scalar) || scalar.value > 0x2E80
        }
        return String(String.UnicodeScalarView(kept))
    }

    /// 去重：返回保留的条目 + 每组被丢弃的 id（调用方可用来说明「融合掉了多少重复」）
    public static func collapse<T>(_ items: [T],
                                   id: (T) -> String,
                                   title: (T) -> String,
                                   kind: (T) -> String,
                                   url: (T) -> String?,
                                   playable: (T) -> Bool,
                                   cover: (T) -> Bool,
                                   summary: (T) -> Bool)
        -> (items: [T], duplicates: [DYDiscoverDuplicate]) {

        func strength(_ item: T) -> Int {
            (playable(item) ? 8 : 0) + (cover(item) ? 4 : 0) + (summary(item) ? 2 : 0)
                + min(3, title(item).count / 20)
        }

        var winners: [T] = []
        var dropped: [[String]] = []
        var byKey: [String: Int] = [:]
        var byURL: [String: Int] = [:]

        for item in items {
            let key = normalize(title(item)) + "|" + kind(item)
            let strongURL = (url(item) ?? "").trimmingCharacters(in: .whitespaces)
            let existing = byKey[key] ?? (strongURL.isEmpty ? nil : byURL[strongURL])

            guard let index = existing else {
                let next = winners.count
                winners.append(item)
                dropped.append([])
                byKey[key] = next
                if !strongURL.isEmpty { byURL[strongURL] = next }
                continue
            }

            let incumbent = winners[index]
            if strength(item) > strength(incumbent) {
                // 换掉赢家：旧赢家降级为「被丢掉的重复」，它的 URL 映射要跟着换
                dropped[index].append(id(incumbent))
                if let oldURL = url(incumbent)?.trimmingCharacters(in: .whitespaces), !oldURL.isEmpty {
                    byURL[oldURL] = nil
                }
                winners[index] = item
                byKey[key] = index
                if !strongURL.isEmpty { byURL[strongURL] = index }
            } else {
                dropped[index].append(id(item))
            }
        }

        let duplicates = zip(winners, dropped).compactMap { winner, removed -> DYDiscoverDuplicate? in
            removed.isEmpty ? nil : DYDiscoverDuplicate(kept: id(winner), dropped: removed)
        }
        return (winners, duplicates)
    }
}
