# RESUME：下次开工先读这个

## 一、凭据/配置在哪（**值不进仓库**）

| 项 | 位置 | 说明 |
| --- | --- | --- |
| GitHub PAT | `~/.gh_pat`（0600，41 字节） | scope `repo` + `workflow`。**不要在仓库里写它的值** |
| 账号 | `neo-trixs` | 仓库 `neo-trixs/neox`，分支 `main` |
| 本地工作副本 | `/tmp/douduo`，分支 `neo-main` | shallow-clone 已 graft 成 root（能正常 push） |
| 交付镜像 | `~/Downloads/neox` | 与仓库同步，不含 `.git`/`dist` |
| `gh` CLI | `~/.local/bin/gh` | brew 在沙箱里坏了，直接从 Releases 下的 |
| CI | `.github/workflows/build-unsigned-ipa.yml` | `runs-on: macos-26`，artifact `neox-unsigned-ipa` |
| Xcode 路径 | `/Applications/Xcode_16.4.app`（本机仅 CLT） | 本机无 iOS SDK → 只能 `swiftc -parse` |

**推代码（token 只在临时 URL，不写 git config）**

```sh
cd /tmp/douduo
git -c credential.helper= push \
  "https://x-access-token:$(cat ~/.gh_pat)@github.com/neo-trixs/neox.git" neo-main:main
```

`fatal: failed to store: -50` 是 keychain 噪音，**无害**，push 仍然成功。

## 二、开工顺序

见 `docs/architecture/NEXT.md`。第 0 步查 CI，`in_progress` 就停手。

## 三、安全

- 这枚 PAT 曾在对话里出现过 → **用完整合后立刻吊销**（Settings → Developer settings → Tokens）
- 新品要凭据时走设备码：`gh auth login --hostname github.com --git-protocol https --web --insecure-storage`
- 仓库里**永远不写** token / cookie / session 值
