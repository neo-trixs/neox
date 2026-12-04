#!/usr/bin/env node
/**
 * 把 guoapp 站源模块（guoapp-modules）提取成 Neo 媒体源数据 media_feed.json。
 *
 * 为什么在 Node 里跑而不是在 App 里跑 JS：
 *   guoapp 的模块用 goja（Go）执行，宿主面有 host.fetch / parseHtml / prepareWebMedia /
 *   登录态等一整套。App 里搬一套等于重写半个宿主；这里在构建期跑一遍、把结果落成
 *   纯数据，App 只读 JSON（见 DouDuo/DYMediaSource.swift）。
 *
 * 关键实现约束：goja 侧的 host.fetch 是**同步阻塞**的，模块代码按同步取值写
 *   （`const r = host.fetch(...); JSON.parse(r.body)`）。所以这里也必须同步 ——
 *   用 `curl` 子进程（macOS / GitHub runner 都自带），而不是 node 的异步 fetch。
 *
 * 宿主面对齐 native/core/module_script.go：
 *   ✅ fetch / fetchText（curl，带 cookie 罐、referer、UA）
 *   ✅ parseHtml（node-html-parser → {tag, attrs, text, children} 同构树）
 *   ✅ cacheGet/cacheSet、loadState/saveState、exclusive、parseUrl、resolveUrl
 *   ⚠️ prepareWebMedia / fetchPlaylist 需要真实播放器上下文 → 跳过该模块并记原因
 *
 * 用法：
 *   npm i --no-save node-html-parser
 *   node scripts/extract_guoapp_sources.mjs
 *   HTTPS_PROXY=http://127.0.0.1:7897 node scripts/extract_guoapp_sources.mjs
 *
 * 环境变量：MODULE_CACHE / PAGES / INCLUDE_ADULT
 */
import fs from 'node:fs/promises'
import path from 'node:path'
import vm from 'node:vm'
import { execFileSync } from 'node:child_process'
import { createRequire } from 'node:module'

const require = createRequire(import.meta.url)
const ROOT = path.resolve(path.dirname(new URL(import.meta.url).pathname), '..')
const CACHE = process.env.MODULE_CACHE || path.join(ROOT, '.cache/guoapp-modules')
const COOKIE_FILE = path.join(CACHE, 'cookies.txt')
const PAGES = Number(process.env.PAGES || 1)
const INCLUDE_ADULT = process.env.INCLUDE_ADULT === '1'
const OFFLINE = process.argv.includes('--offline')
const UA =
  'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/139.0.0.0 Safari/537.36'
const INDEX_URLS = [
  'https://cdn.jsdelivr.net/gh/guoapp-modules/index@main/index.json',
  'https://hk.gh-proxy.com/https://raw.githubusercontent.com/guoapp-modules/index/main/index.json',
]
const FILE_MIRRORS = [
  (id, file) => `https://cdn.jsdelivr.net/gh/guoapp-modules/${id}@main/${file}`,
  (id, file) => `https://hk.gh-proxy.com/https://raw.githubusercontent.com/guoapp-modules/${id}/main/${file}`,
]

function text(value) {
  return typeof value === 'string' ? value.trim() : ''
}

// ---------------- 同步 HTTP（curl） ----------------

function curlSync(options) {
  if (OFFLINE) throw new Error('offline：不联网拿不到内容')
  const args = [
    '-sS',
    '-L',
    '--compressed',
    '-m',
    String(Math.max(3, Math.ceil(Number(options.timeoutMs || 20000) / 1000))),
    '-A',
    options.userAgent || UA,
    '-b',
    COOKIE_FILE,
    '-c',
    COOKIE_FILE,
    '-w',
    '\n__META__%{http_code}__%{url_effective}',
  ]
  if (options.referer) args.push('-e', options.referer)
  for (const [key, value] of Object.entries(options.headers || {})) {
    if (value === undefined || value === null) continue
    args.push('-H', `${key}: ${value}`)
  }
  if (options.method && options.method !== 'GET') args.push('-X', options.method)
  if (options.body !== undefined && options.body !== null && options.body !== '') {
    args.push('--data-binary', String(options.body))
  }
  args.push(options.url)
  let out = ''
  try {
    out = execFileSync('curl', args, { maxBuffer: 48 << 20, encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'] })
  } catch (error) {
    const partial = error.stdout ? String(error.stdout) : ''
    out = partial
    if (!partial) throw new Error(`curl 失败：${error.message.split('\n')[0]}`)
  }
  const metaIndex = out.lastIndexOf('\n__META__')
  if (metaIndex < 0) return { status: 0, headers: {}, body: out, url: options.url, blocked: false, oversized: false }
  const meta = out.slice(metaIndex + 9).trim()
  const body = out.slice(0, metaIndex)
  const sep = meta.indexOf('__')
  const status = Number(meta.slice(0, sep)) || 0
  const finalURL = meta.slice(sep + 2).trim() || options.url
  return { status, headers: {}, body, url: finalURL, blocked: false, oversized: body.length > 8 << 20 }
}

async function cached(id, file) {
  const dir = path.join(CACHE, id)
  const target = path.join(dir, file)
  try {
    return await fs.readFile(target, 'utf8')
  } catch {}
  let lastErr
  for (const mirror of FILE_MIRRORS) {
    try {
      const body = curlSync({ url: mirror(id, file) }).body
      if (!text(body)) throw new Error('空响应')
      await fs.mkdir(dir, { recursive: true })
      await fs.writeFile(target, body)
      return body
    } catch (error) {
      lastErr = error
    }
  }
  throw new Error(`拉取 ${id}/${file} 失败：${lastErr ? lastErr.message : 'unknown'}`)
}

// ---------------- 宿主面 ----------------

/** HTML → jsHTMLNode 同构树（tag / attrs / text / children）。 */
function htmlToTree(html) {
  let parse
  try {
    parse = require('node-html-parser').parse
  } catch {
    throw new Error('缺少 node-html-parser：npm i --no-save node-html-parser')
  }
  const convert = (node) => {
    const kids = (node.childNodes || []).map(convert).filter(Boolean)
    const attrs = node.attributes && Object.keys(node.attributes).length ? { ...node.attributes } : undefined
    const ownText = node.nodeType === 3 ? node.rawText || '' : ''
    return {
      tag: node.rawTagName ? node.rawTagName.toLowerCase() : undefined,
      attrs,
      text: ownText || undefined,
      children: kids.length ? kids : undefined,
    }
  }
  return convert(parse(html, { comment: false }))
}

function makeHost(manifest, log) {
  const store = new Map()
  const state = new Map()
  const pick = (request, key) => (typeof request === 'object' && request ? request[key] : undefined)
  const urlOf = (request) => (typeof request === 'string' ? request : pick(request, 'url'))

  return {
    source: manifest.id,
    dramaId: (sid) => `${manifest.id}:${sid}`,
    chapterId: (sid, key) => `${manifest.id}::${sid}:${key || ''}`,
    log,
    preserveIntegers: (value) => value,
    // goja 侧 loadState/saveState 是同步的，这里也同步返回（模块不 await）。
    loadState: (key) => (state.has(key) ? state.get(key) : null),
    saveState: (key, value) => {
      state.set(key, value)
      return true
    },
    cacheGet: (key) => (store.has(key) ? store.get(key) : null),
    cacheSet: (key, value, ttlMs) => {
      if (value === null || value === undefined || ttlMs === 0) store.delete(key)
      else store.set(key, value)
      return true
    },
    exclusive: (fn) => fn(),
    resolveUrl: (raw, base) => {
      try {
        return new URL(String(raw), base || manifest.baseUrl || undefined).toString()
      } catch {
        return text(raw)
      }
    },
    parseUrl: (raw) => {
      try {
        const u = new URL(raw)
        const query = {}
        u.searchParams.forEach((v, k) => (query[k] = v))
        return { scheme: u.protocol.replace(':', ''), host: u.host, path: u.pathname, query }
      } catch {
        return {}
      }
    },
    fetch: (request) => {
      const url = urlOf(request)
      if (!url) throw new Error('fetch 缺少 url')
      const res = curlSync({
        url,
        method: String(pick(request, 'method') || 'GET').toUpperCase(),
        headers: pick(request, 'headers') || {},
        body: pick(request, 'body'),
        referer: pick(request, 'referer'),
        userAgent: pick(request, 'userAgent'),
        timeoutMs: pick(request, 'timeoutMs'),
      })
      if (res.status >= 400) log(`fetch ${res.status} ${url}`)
      return res
    },
    fetchText: (request) => {
      const url = urlOf(request)
      if (!url) throw new Error('fetchText 缺少 url')
      const res = curlSync({
        url,
        method: 'GET',
        referer: pick(request, 'referer') || (manifest.baseUrl ? manifest.baseUrl + '/' : undefined),
        userAgent: pick(request, 'userAgent') || UA,
        headers: pick(request, 'cookie') ? { cookie: pick(request, 'cookie') } : {},
      })
      if (res.status >= 400) log(`fetchText ${res.status} ${url}`)
      return { body: res.body, url: res.url }
    },
    parseHtml: (html) => htmlToTree(typeof html === 'string' ? html : String(html || '')),
    prepareWebMedia: () => {
      throw new Error('prepareWebMedia 需要真实播放器上下文（提取阶段不可用）')
    },
    fetchPlaylist: () => {
      throw new Error('fetchPlaylist 需要播放器上下文（提取阶段不可用）')
    },
  }
}

// ---------------- 模块执行 ----------------

function normalizeCover(raw) {
  const v = text(raw)
  if (!v) return ''
  if (v.startsWith('//')) return 'https:' + v
  return /^https?:\/\//i.test(v) ? v : ''
}

/** 一个剧集 → 最多三条媒体（视频 / 图 / 文）。 */
function mapDrama(id, manifest, drama) {
  const sourceName = manifest.name || id
  const dramaID = text(drama.sourceId || drama.id || drama.dramaId)
  const title = text(drama.title || drama.name)
  if (!title) return []
  const cover = normalizeCover(drama.cover || drama.coverUrl || drama.poster || drama.image)
  const summary = text(drama.intro || drama.desc || drama.description || drama.remarks)
  const tags = Array.isArray(drama.tags) ? drama.tags.map(text).filter(Boolean) : []
  const pageURL = text(drama.pageUrl || drama.url || drama.link)
  const key = `${id}:${dramaID || title}`
  const totalEpisode = Number(drama.totalEpisode || drama.episodeCount || 0)
  const out = [
    {
      id: `${key}:video`,
      kind: 'video',
      title,
      summary: summary || undefined,
      cover: cover || undefined,
      mediaURL: text(drama.videoUrl || drama.playUrl) || undefined,
      pageURL: pageURL || undefined,
      sourceID: id,
      sourceName,
      tags,
      publishDate: text(drama.onlineDate || drama.year || drama.publishDate) || undefined,
      durationText: totalEpisode > 0 ? `共 ${totalEpisode} 集` : undefined,
      scoreText: text(drama.score || drama.rating) || undefined,
    },
  ]
  if (cover) {
    out.push({
      id: `${key}:image`,
      kind: 'image',
      title: `${title} · 封面`,
      summary: summary || undefined,
      cover,
      pageURL: pageURL || undefined,
      sourceID: id,
      sourceName,
      tags,
    })
  }
  if (summary) {
    out.push({
      id: `${key}:text`,
      kind: 'text',
      title: `${title} · 简介`,
      summary,
      cover: cover || undefined,
      pageURL: pageURL || undefined,
      sourceID: id,
      sourceName,
      tags,
      publishDate: text(drama.onlineDate || drama.year) || undefined,
    })
  }
  return out
}

function runModule(id) {
  const manifestText = readCachedSync(id, 'manifest.json')
  const manifest = JSON.parse(manifestText)
  manifest.id = manifest.id || id
  const mainJS = readCachedSync(id, 'main.js')

  const logs = []
  const host = makeHost(manifest, (message) => logs.push(String(message)))
  const module = { exports: {} }
  const sandbox = {
    console: { log: (...a) => logs.push(a.join(' ')), warn: () => {}, error: (...a) => logs.push(a.join(' ')) },
    host,
    module,
    exports: module.exports,
    setTimeout: (fn, ms) => {
      void ms
      return fn()
    },
    clearTimeout: () => {},
    URL,
    URLSearchParams,
    TextDecoder,
    Buffer,
  }
  sandbox.globalThis = sandbox
  vm.createContext(sandbox)
  vm.runInContext(mainJS, sandbox, { filename: `${id}/main.js`, timeout: 20000 })

  const exported = sandbox.module.exports || {}
  const callable = (name) => (typeof exported[name] === 'function' ? exported[name] : undefined)
  const categories = Array.isArray(exported.categories) ? exported.categories : []
  const firstCategory = categories.length ? text(categories[0].id || categories[0].key || categories[0].name) : ''

  const dramas = []
  const catalogPage = callable('catalogPage')
  if (catalogPage) {
    for (let page = 1; page <= PAGES; page++) {
      let payload
      try {
        payload = catalogPage(page, firstCategory)
      } catch (error) {
        logs.push(`catalogPage p${page}: ${error.message}`)
        break
      }
      const list = (payload && (payload.items || payload.dramas || payload.list || payload.data)) || []
      if (!Array.isArray(list) || list.length === 0) break
      dramas.push(...list)
    }
  }
  if (dramas.length === 0) {
    const search = callable('search')
    if (search) {
      for (const keyword of ['电影', '剧']) {
        try {
          const payload = search(1, keyword)
          const list = (payload && (payload.items || payload.dramas || payload.list || payload.data)) || []
          if (Array.isArray(list) && list.length) {
            dramas.push(...list)
            break
          }
        } catch (error) {
          logs.push(`search ${keyword}: ${error.message}`)
        }
      }
    }
  }
  return { manifest, dramas, logs, capabilities: exported.capabilities || manifest.capabilities || [] }
}

function readCachedSync(id, file) {
  // runModule 是同步的（模块里 host 调用同步），所以这里也同步读
  return require('node:fs').readFileSync(path.join(CACHE, id, file), 'utf8')
}

async function main() {
  await fs.mkdir(CACHE, { recursive: true })
  let index
  for (const url of INDEX_URLS) {
    try {
      index = JSON.parse(curlSync({ url }).body)
      break
    } catch {}
  }
  if (!index) {
    try {
      index = JSON.parse(await fs.readFile(path.join(CACHE, 'index.json'), 'utf8'))
    } catch {
      console.error('拿不到 guoapp-modules/index（代理没通？）。先联网跑一次，或手动缓存 index.json。')
      process.exit(1)
    }
  }
  await fs.writeFile(path.join(CACHE, 'index.json'), JSON.stringify(index, null, 2))

  const modules = (index.modules || []).filter((m) => INCLUDE_ADULT || m.adult !== true)
  console.log(`→ 候选模块 ${modules.length} 个（adult ${INCLUDE_ADULT ? '含' : '排除'}）`)

  // 先确保模块文件都在本地（异步下载一次，之后 runModule 才能同步读）
  const prepared = []
  for (const entry of modules) {
    const id = entry.id || (entry.repo ? String(entry.repo).split('/').pop() : '')
    if (!id) continue
    try {
      await cached(id, 'manifest.json')
      await cached(id, 'main.js')
      prepared.push({ id, entry })
    } catch (error) {
      console.log(`  ⏭️ ${id}: 拉取失败（${error.message}）`)
    }
  }

  const feed = { version: 1, generatedAt: '', sources: [], items: [], skipped: [] }
  for (const { id, entry } of prepared) {
    try {
      const { manifest, dramas, logs, capabilities } = runModule(id)
      const items = dramas.flatMap((drama) => mapDrama(id, manifest, drama))
      feed.sources.push({
        id: manifest.id,
        name: manifest.name || id,
        baseUrl: manifest.baseUrl,
        adult: manifest.adult === true,
        capabilities: Array.isArray(capabilities) ? capabilities : [],
        ...(entry.sha256 ? { sha256: entry.sha256 } : {}),
      })
      feed.items.push(...items)
      console.log(`  ✅ ${id}: ${dramas.length} 剧集 → ${items.length} 媒体（日志 ${logs.length}）`)
      if (items.length === 0 && logs.length) console.log('     日志：' + logs.slice(0, 4).join(' | '))
    } catch (error) {
      feed.skipped.push({ id, reason: error.message })
      console.log(`  ⏭️ ${id}: 跳过（${error.message}）`)
    }
  }

  feed.generatedAt = new Date().toISOString().slice(0, 16).replace('T', ' ')
  const body = JSON.stringify(feed, null, 2)
  for (const dir of [path.join(ROOT, 'dist'), path.join(ROOT, 'DouDuo', 'Resources')]) {
    await fs.mkdir(dir, { recursive: true })
    await fs.writeFile(path.join(dir, 'media_feed.json'), body)
  }

  const counts = { image: 0, text: 0, video: 0, audio: 0 }
  for (const item of feed.items) counts[item.kind] = (counts[item.kind] || 0) + 1
  console.log(`\n== 结果 == 源 ${feed.sources.length} / 条目 ${feed.items.length}`)
  console.log(`  图=${counts.image}  文=${counts.text}  视频=${counts.video}  音频=${counts.audio}`)
  if (feed.skipped.length) console.log(`  跳过 ${feed.skipped.length}：${feed.skipped.map((s) => s.id).join(', ')}`)
  console.log('→ 已写 dist/media_feed.json 与 DouDuo/Resources/media_feed.json')
}

main().catch((error) => {
  console.error(error)
  process.exit(1)
})
