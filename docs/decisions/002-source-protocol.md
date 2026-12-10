# 裁决 002：源协议（清单 + 域名白名单 + 内容哈希 + 统一凭据）

日期：2026-12-10 · 状态：生效（清单模型已落地，凭据/播放会话逐步接入）

## 三份参考实现的交集

| 参考 | 它做对了什么 | 我们的对应物 |
|---|---|---|
| [小果影视 guoapp](https://github.com/Xanerix/guoapp) | 站源以**模块**装卸（我的 › 模块）；发现页按站源切换；分类 Tab（推荐/全部/榜单/题材）；详情页**预缓冲续播集** | 数据源页（已有）＋ 推荐流按源混排（已有）＋ 播放预取（已有 `precache`） |
| [i短剧 iDuanJu](https://github.com/my-name-is-alan/iDuanJu) | 单文件 JS 插件 + manifest：**只能访问 manifest 声明的域名**、脚本固定 SHA-256、可选 Ed25519 签名；App 是空壳，"导入什么才出现什么板块"；播放器 AVPlayer/MPV **双内核自动回退** | `DYSourceManifest`（本轮落地）＋ 播放器已有双形态（AVPlayer / VLC）＋ "没源就不显示分区" |
| [one-api](https://github.com/lsqy/one-api-1) | 把很多渠道收敛成**一套统一接口**，密钥/额度/故障转移集中管 | `DYSourceCredential`（每源一套 cookie，Keychain）＋ `DYIdentityConfig.host` 单一出口（已有） |

**交集 = 源是可插拔的，但插进来之前必须自己声明边界、由宿主校验，并且身份与播放都走统一出口。**

## 我们落的四件事

1. **声明式清单**：`id / name / kind / domains / feedURL / playURL / sha256 / signature`。
   没有 domains 的源直接拒绝——"能联网"必须是声明过的能力，不是默认权利。
2. **内容哈希固定**：换内容就换哈希，宿主可以拒绝"悄悄换掉"的源。
3. **域名白名单**：`allows(_:)` 按 host 精确 + 子域后缀匹配；取数入口必须 https。
4. **无源无板块**：没有装任何源时，界面上不该出现对应分区（iDuanJu 的空壳模型）。

## 与现状的关系（不推倒重来）

- 现有 `DYRemoteSource`（用户填 JSON 地址）**升级**为"填地址 → 生成清单 → 过 validate → 保存"。
  也就是说：能装进来，靠的是清单通过，而不是"URL 能打开"。
- 登录（抖音网页桥 / B 站账号密码）统一产出 `[String: String]` cookie，经 `DYIdentityStore`（Keychain）
  落盘，由 `DYSourceCredential` 按源取用 —— 这就是 one-api 那套"凭据集中管"的本地版。
- 播放：抖音走 `DYStreamStore`（边下边播），B 站走直链 mp4；两者共用 `DYMediaPlayerStore` 的两态播放器。

## 判据

`scripts/test_source_protocol.py`：清单八个字段、validate 五条拒绝规则（缺 id / 缺名 / 无域名 /
哈希长度 / 非 https）、域名白名单（含子域），以及决定文档必须在。
