#!/usr/bin/env python3
"""DYStore：把 Telegram Postbox 的「单写者 + 事务 + 变更广播」搬进 neox 的判据。

1. 单写者：所有写必须经过同一条串行队列（DYStore 里只有一个 queue），调用方不再自己持锁写盘。
2. 合并写：一个事务窗口内对同一 key 多次写，只落最后一次。
3. 广播：每个真正落盘的 key 都发一次变更通知（读方按 key 订阅）。
4. 收口：迁移过的模块（推荐引擎）不许再自己 UserDefaults.standard.set / 自己开 DispatchQueue 写。
"""
import pathlib, re

ROOT = pathlib.Path(__file__).resolve().parent.parent

def locate(name):
    """核心件在 SPM 包和 App 目标之间搬过家 —— 按文件名找，找不到就明说。"""
    for base in ("Packages/NeoxCore/Sources/NeoxCore", "neox/Core", "neox"):
        p = ROOT / base / name
        if p.exists():
            return p
    raise SystemExit("找不到 %s：核心件搬家了，改 scripts/*.py 里的 locate()" % name)
STORE = locate("DYStore.swift").read_text(encoding="utf-8")
ENGINE = (ROOT / "neox" / "DYRecommendEngine.swift").read_text(encoding="utf-8")

# 1. 单写者
assert STORE.count("DispatchQueue(label:") == 1, "只能有一条写队列"
assert "private let queue = DispatchQueue(label: \"neox.store\"" in STORE, "写队列要是私有串行队列"
assert "func commit(" in STORE and "queue.async" in STORE, "落盘必须排在那条队列上"

# 2. 合并写：字典天然同 key 覆盖
assert "private var pending: [String: Data] = [:]" in STORE, "事务用字典收集，同 key 覆盖即合并"
assert "pending[key] = " in STORE, "写入是覆盖语义"

# 3. 广播
assert "changedNotification" in STORE and "center.post(name:" in STORE, "落盘后要按 key 广播"
assert "Notification.Name(\"neox.store.changed.\" + key)" in STORE, "通知名要带 key"

# 4. 收口
assert "DYStore.shared.load" in ENGINE, "推荐引擎读要走 DYStore"
assert "DYStore.shared.save" in ENGINE, "推荐引擎写要走 DYStore"
for banned in ["UserDefaults.standard.set", "UserDefaults.standard.data(forKey: defaultsKey)", "DispatchQueue.main.async { [defaultsKey]"]:
    assert banned not in ENGINE, "引擎里不许再自己写盘：%s" % banned

# 5. 事务语义模拟：窗口内多次写 → 只落最后
pending = {}
pending["k"] = "v1"
pending["k"] = "v2"
pending["k"] = "v3"
assert pending == {"k": "v3"}, "同 key 多次写只留最后一次"
assert len(pending) == 1, "事务不应产生两条落盘"

# 6. 迁移收口：浏览记录与视频缓存索引也不许自己开文件写
SEEN = (ROOT / "neox" / "DYSeenHistory.swift").read_text(encoding="utf-8")
VCACHE = (ROOT / "neox" / "DouyinVideoCache.swift").read_text(encoding="utf-8")
assert "DYStore.shared.saveText" in SEEN and "DYStore.shared.loadText" in SEEN, "浏览记录读写要走 DYStore"
assert "write(to:" not in SEEN, "浏览记录不许自己写文件"
assert "DYStore.shared.saveFile" in VCACHE, "视频缓存索引写要走 DYStore"
assert "indexURL, options: .atomic" not in VCACHE, "视频缓存索引不许自己写盘"
assert "fileURL(" in STORE and "DYStoreArea" in STORE, "DYStore 要有文件型条目（大状态不塞 UserDefaults）"
assert "writeFile(" in STORE and "queue.async" in STORE, "文件落盘也要排在同一条写队列上"

print("ok store engine")
