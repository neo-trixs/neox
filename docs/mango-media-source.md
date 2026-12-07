# 瓜果标签 / Neo 媒体源

## 一句话

首页只留 **推荐 + 瓜果**：关注、直播页签下线；瓜果标签把 guoapp 站源模块（`guoapp-modules/*`）**在构建期**提取成一份纯数据 `media_feed.json`，App 侧只读不跑 JS，条目按 **图 / 文 / 视频 / 音频** 四分类展示。

## 首页改了什么

| 项 | 之前 | 现在 |
| --- | --- | --- |
| 页签 | 关注 / 推荐 / 直播 | **推荐 / 瓜果**（`DYTab.visibleChannels`） |
| 右侧功能栏 | 含「直播频道」入口 | 只在推荐页出现，直播频道入口删除 |
| 调试跳直播 | `DOUDUO_LIVEDELAY` / `WUWEI_DEBUG_DOUYIN_LIVE` | 两条路径删除（首页固定推荐起步） |
| 初始页签 | 可被 `DOUDUO_STARTLIVE/STARTFOLLOW` 改写 | 固定 `.recommend` |

`follow` / `live` 两个 **case 保留**：关注流、直播间的取数与播放逻辑还被其它入口复用，删 case 会连带改一大片；这次只收敛「首页可见入口」。

## 瓜果的数据从哪来

```
guoapp-modules/index@main/index.json      # 模块清单（含 adult 标记 / sha256）
   └─ guoapp-modules/<id>@main/
        ├─ manifest.json                  # id / name / baseUrl / capabilities / adult
        └─ main.js                        # catalogPage / search / detail / resolveMedia
                    │
                    ▼  node scripts/extract_guoapp_sources.mjs
        dist/media_feed.json  +  neox/Resources/media_feed.json
                    │
                    ▼  DYMediaStore.load()（Documents 覆盖包内）
               瓜果页四分类（DYMediaKind）
```

**字段映射**（一个剧集 → 最多 3 条媒体）：

| 分类 | 来源字段 |
| --- | --- |
| 视频 | 剧集本体：title / cover / intro / totalEpisode / score / pageUrl / videoUrl |
| 图 | `cover` 单独成一类（每部剧一张可点开的大图） |
| 文 | `intro` / `desc` 非空时成一条正文 |
| 音频 | **暂无**：guoapp 现有模块都只出剧集/视频，没有纯音频源；瓜果页给空状态说明 |

`media_feed.json` 契约见 `neox/DYMediaSource.swift`（`DYMediaFeed` / `DYMediaItem` / `DYMediaKind`）。

## 刷新媒体信息（不用重装）

瓜果页标题旁的 **⟳** 与下拉刷新走同一条 `reloadMedia()`：重新读一遍 `media_feed.json`
（Documents 覆盖优先，其次包内），并把已经失效的「当前选中源」清掉 —— 不然后者会让
列表刷新后一直是空的。换源调试时：把新 JSON 推进 App 的 Documents，下拉一下即可。

## 跑提取脚本

```sh
npm i --no-save node-html-parser          # parseHtml 需要（一次性）
node scripts/extract_guoapp_sources.mjs   # 直连不通就给代理
HTTPS_PROXY=http://127.0.0.1:7897 node scripts/extract_guoapp_sources.mjs
PAGES=2 node scripts/extract_guoapp_sources.mjs        # 每个源多抓一页
INCLUDE_ADULT=1 node scripts/extract_guoapp_sources.mjs  # 默认排除 adult 源
```

2026-12 本机实跑结果：**4 源 / 155 条**（视频 108、图 24、文 23、音频 0），产物 103 KB。

## 诚实边界（没做到的部分）

1. **不在设备上跑模块 JS**：guoapp 用 goja，宿主面有 `host.fetch` / `parseHtml` / `prepareWebMedia` / 登录态整包。搬进 JavaScriptCore 等于重写半个宿主，且站点风控一改全废。所以走「构建期提取 → 纯数据」。
2. **`prepareWebMedia` / `fetchPlaylist` 没实现**：这两个要真实播放器上下文，提取阶段只能抛错。用到它们的模块会被跳过并写进 `skipped`（当前 4 个非 adult 源都不需要）。
3. **登录类能力只试匿名目录**（如青空 `account`），需要登录才有内容的源会拿到空列表。
4. **没编译验证**：本机无 Xcode，只做了 `swiftc -parse`（156/156 通过）与 `xcodegen generate`；真机行为要在 Xcode / CI 里跑一次。
5. **站点可达性决定产出**：源站被墙、403 或改版时该源产出为空，脚本会打印 `fetch 4xx` 日志但不失败。

## 想让更多源进得来

- 需要播放（`resolveMedia`）：把返回值写进 `mediaURL`，瓜果页点开就直接播；现在视频条目多数只有 `pageUrl`（跳原站）。
- 音频源：新增只出音频的模块并在 `manifest.capabilities` 声明，提取器按 `kind: audio` 归档，UI 不用改。
- 定时刷新：把提取脚本挂到 GitHub Actions（和 `build-unsigned-ipa` 同 runner），产物提交回 `neox/Resources/` 即可。

## 与 Neo 登记表合并（2026-12-07）

`scripts/neo_media_sources.py` 把 Neo 仓的 `config/manifests/media-sources.json`（公开文档/合规目录
登记表，快照在 `config/neo-media-sources.json`）并进 `neox/Resources/media_feed.json`：

| 做什么 | 命令 |
| --- | --- |
| 只登记源（不动条目） | `python3 scripts/neo_media_sources.py` |
| 再抓一批可播条目（Internet Archive，公共领域） | `HTTPS_PROXY=… python3 scripts/neo_media_sources.py --fetch archive --limit 12` |
| 只校验产物的 App 契约 | `python3 scripts/neo_media_sources.py --check` |
| 转换判据（5 组，CI 真跑） | `python3 scripts/test_neo_media_sources.py` |

**顺手挖出来的真问题**：仓里原来那份产物有 **108 条 `video` 条目没有 `mediaURL`**
（guoapp 的 `prepareWebMedia` 没实现，提取阶段只拿到了目录与封面）。App 之前把它们当视频展示，
点开当然放不出来 —— 「瓜果的视频加载不出来」的根因就在这里。现在转换脚本会
`prune_unplayable` 把它们剪掉（与 App 侧 `DYUnifiedMedia` 同一口径），并只能靠真抓到的、
带 http(s) 播放地址的条目进场。
