# 写盘收敛清单（26 处，逐批迁到 DYStore）

> 纪律：**读和写必须成对改**。DYStore 存的是 JSON Data，只改写侧会让 `UserDefaults.standard.bool(forKey:)` 这类读回落到默认值 —— 那是静默数据丢失，比不改更糟。

| # | 文件 | key | 写 |
| --- | --- | --- | --- |
| 1 | DDReleaseNotes.swift | seenKey | `set(version, forKey: seenKey) }` |
| 2 | DYAccounts.swift | Self | `set(d, forKey: Self.listKey) }` |
| 3 | DYAccounts.swift | Self | `set(currentID, forKey: Self.currentKey)` |
| 4 | DYPassport.swift | Self | `removeObject(forKey: Self.key) }` |
| 5 | DYPassport.swift | Self | `set(cookies, forKey: Self.key); UserDefaults.sta` |
| 6 | DYPassport.swift | douduo_native_ec_key_v1 | `set(priv, forKey: "douduo_native_ec_key_v1") }` |
| 7 | DYPassport.swift | douduo_native_ticket_v1 | `set(data, forKey: "douduo_native_ticket_v1")` |
| 8 | DYPassport.swift | keyTag | `set(k.derRepresentation.base64EncodedString(), f` |
| 9 | DYPassport.swift | ticketTag | `set(d, forKey: ticketTag); UserDefaults.standard` |
| 10 | DYPassport.swift | ticketTag | `removeObject(forKey: ticketTag)` |
| 11 | DYPassport.swift | keyTag | `removeObject(forKey: keyTag)` |
| 12 | DYPassport.swift | keyTag | `set(key, forKey: keyTag)` |
| 13 | DYPassport.swift | ticketTag | `set(ticket, forKey: ticketTag)` |
| 14 | DYSeenHistory.swift | mutedKey | `set(true, forKey: mutedKey) }` |
| 15 | DouyinFeedView.swift | Self | `set(d, forKey: Self.signSecsKey)` |
| 16 | DouyinFeedView.swift | Self | `set(old > 0 ? (old + took) / 2 : took, forKey: S` |
| 17 | DouyinFeedView.swift | k | `set(now, forKey: k)` |
| 18 | DouyinLiveRoom.swift | douyin_live_quality_v1 | `set(q, forKey: "douyin_live_quality_v1")` |
| 19 | DouyinMessages.swift | key | `set(m, forKey: key)` |
| 20 | FCFeedback.swift | Self | `set(d, forKey: Self.key) }` |
| 21 | NeoxApp.swift | DYHashtagFilter | `removeObject(forKey: DYHashtagFilter.storageKey)` |
| 22 | NeoxApp.swift | DDAppearance | `removeObject(forKey: DDAppearance.key) }` |
| 23 | NeoxApp.swift | DDAppearance | `set(appearance, forKey: DDAppearance.key) }` |
| 24 | NeoxApp.swift | douyin_chrome_mode_v1 | `set(m, forKey: "douyin_chrome_mode_v1") }` |
| 25 | NeoxApp.swift | douyin_message_sidebar_fraction_v1 | `set(0.36, forKey: "douyin_message_sidebar_fracti` |
| 26 | UpdateChecker.swift | dismissedKey | `set(newValue, forKey: dismissedKey) }` |
