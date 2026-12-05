//
//  DYStore.swift
//  DouDuo
//
//  取自 Telegram iOS 的 Postbox 结构（submodules/Postbox + TelegramCore 的 Transaction）：
//  把「谁都能自己开锁、自己写盘」收敛成**一个串行队列 + 事务**。
//
//  为什么 neox 需要它：现在 DYVideoCache / DYSeenHistory / DYRecommendEngine / DYAccountSnapshot
//  各自持锁、各自 DispatchQueue、各自挑 Key 前缀，结果是同一份状态有两种写入路径、落盘时机不一、
//  崩溃时可能写一半。Postbox 的做法是：**所有写都是一个 Transaction，按 key 合并，串行落盘**。
//
//  取的是结构，不是体量：不搬家 Postbox 的 SQLite/键值引擎，只保留三条纪律 ——
//  1) 单写者：所有写走同一条串行队列，调用方不再持锁；
//  2) 合并写：同一 key 在一个事务窗口里多次写只落最后一次（避免高频状态把 IO 拖死）；
//  3) 可观测：写完广播一次 key 变更，读方按 key 订阅，而不是各自轮询。
//

import Foundation

/// 一个可以进事务的编码值（Postbox 的 `PostboxCoding` 在 neox 里的最小等价物）。
public struct DYStoreValue {
public let data: Data
public init<T: Encodable>(_ value: T) {
        data = (try? JSONEncoder().encode(value)) ?? Data()
    }
}

/// 事务句柄：收集写入，出作用域时一次性提交。
public final class DYStoreTransaction {
    private var pending: [String: Data] = [:]

    public func write<T: Encodable>(_ value: T, key: String) {
        pending[key] = (try? JSONEncoder().encode(value)) ?? Data()
    }

    public func remove(key: String) {
        pending[key] = nil
        removals.insert(key)
    }

    private var removals: Set<String> = []
public var writes: [String: Data] { pending }
public var deletes: Set<String> { removals }
}

/// 单写者的本地状态仓库。
public final class DYStore: @unchecked Sendable {
    public static let shared = DYStore()

    /// 所有写都排在这一条队列上（Postbox 的单一 writer 队列）。
    private let queue = DispatchQueue(label: "neox.store", qos: .utility)
    private let defaults = UserDefaults.standard
    /// key 变更广播（读方订阅，不再轮询）。
    private let center = NotificationCenter.default

    private init() {}

    public static func changedNotification(_ key: String) -> Notification.Name {
        Notification.Name("neox.store.changed." + key)
    }

    // MARK: - 读（同步、无锁：UserDefaults 自身线程安全）

    public func load<T: Decodable>(_ key: String, as type: T.Type) -> T? {
        guard let data = defaults.data(forKey: key), !data.isEmpty else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    // MARK: - 写

    /// 单键写：等价于「只有一个 key 的事务」。
    public func save<T: Encodable>(_ value: T, key: String) {
        transaction { $0.write(value, key: key) }
    }

    /// 事务：窗口内对同一 key 的多次写只落最后一次，提交后排一次 IO，逐个广播变更。
    public func transaction(_ body: (DYStoreTransaction) -> Void) {
        let tx = DYStoreTransaction()
        body(tx)
        commit(tx)
    }

    private func commit(_ tx: DYStoreTransaction) {
        let writes = tx.writes
        let deletes = tx.deletes
        guard !writes.isEmpty || !deletes.isEmpty else { return }
        queue.async { [defaults, center] in
            for (key, data) in writes {
                defaults.set(data, forKey: key)
                center.post(name: DYStore.changedNotification(key), object: nil)
            }
            for key in deletes {
                defaults.removeObject(forKey: key)
                center.post(name: DYStore.changedNotification(key), object: nil)
            }
        }
    }

    // MARK: - 文件型条目（5000 条浏览记录、视频缓存索引这类不适合塞 UserDefaults 的）

    public enum DYStoreArea { case support, caches }

    public func fileURL(_ name: String, area: DYStoreArea = .support) -> URL {
        let base: FileManager.SearchPathDirectory = area == .support ? .applicationSupportDirectory : .cachesDirectory
        let dir = FileManager.default.urls(for: base, in: .userDomainMask)[0].appendingPathComponent("neox-store", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    public func loadFile<T: Decodable>(_ name: String, area: DYStoreArea = .support, as type: T.Type) -> T? {
        guard let data = try? Data(contentsOf: fileURL(name, area: area)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    public func saveFile<T: Encodable>(_ value: T, name: String, area: DYStoreArea = .support) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        writeFile(data, name: name, area: area)
    }

    public func loadText(_ name: String, area: DYStoreArea = .support) -> String? {
        try? String(contentsOf: fileURL(name, area: area), encoding: .utf8)
    }

    public func saveText(_ text: String, name: String, area: DYStoreArea = .support) {
        guard let data = text.data(using: .utf8) else { return }
        writeFile(data, name: name, area: area)
    }

    /// 文件落盘也排在同一条队列上 —— 缓存/浏览记录不再各开一条写路径。
    private func writeFile(_ data: Data, name: String, area: DYStoreArea) {
        queue.async { [weak self] in
            guard let url = self?.fileURL(name, area: area) else { return }
            try? data.write(to: url, options: .atomic)
            NotificationCenter.default.post(name: DYStore.changedNotification(name), object: nil)
        }
    }

    /// 测试/登出用：等队列排空（事务是异步的，验证前要先 flush）。
    public func flush() {
        queue.sync {}
    }
}
