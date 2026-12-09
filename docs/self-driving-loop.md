# 自我驱动的修复环

这份文档描述的是**我的工作方式**，不是产品的功能。写它的原因很直接：
最近几轮 CI 红了五次，**没有一次是业务逻辑错**，全是机械原因 ——
工作流缩进、同名文件、探针残留、少一行 import、符号重名、文件被删但调用点还在。
每一次的代价都不是"修"，而是**先花十分钟判断这是哪种红**。

所以把判断和修复做成固定的三步环，把人工干预压到只剩"决定做什么"。

## 环

```
本地预检  →  推送（带重试）  →  远端分诊  →  （修）→ 回到预检
preflight     push_retry.sh      ci_triage
```

### 1. 本地预检 `scripts/local_preflight.py`

按"最便宜且最常犯"排序，秒级答"这次推上去会不会机械性红"：

| 步骤 | 抓什么 | 本地耗时 |
| --- | --- | --- |
| 工作流 YAML | 缩进写坏 → 整条 CI 死，jobs 为空、日志 `log not found` | ~0s |
| 符号/文件名重名 | `invalid redeclaration` / `filename used twice` | ~0.1s |
| 模块 import | 用了 NeoxCore 符号没 import（`swiftc -parse` 查不出） | ~0.7s |
| 判据路径 | 判据指着不存在的文件 = 假判据 | ~0s |
| 受影响判据 | `run_gates.py --changed-only`：只跑"读的文件被改过"的 | ~40–90s |

全量 103 个判据跑一遍要 4–8 分钟；`--changed-only` 实测 103 → 36 个、240s → 48s。
依赖关系从**判据自己的源码**里读（它写的路径字面量就是它读的东西），
不维护第二份映射表 —— 手写的映射一定会跟判据本身脱节。

### 2. 推送 `scripts/push_retry.sh`

本机到 github.com 的链路时通时断（LibreSSL / HTTP2 framing / Empty reply / 75s 超时）。
手动重试这件事我重复敲了八次。脚本做：直连 + HTTP/1.1 + 指数退避，最后一次失败时给下一步。

### 3. 远端分诊 `scripts/ci_triage.py`

拉失败 run 的日志并按已知类型归类，直接给"改哪里"和"本地哪个判据能提前抓到"：

```
▸ 同名文件让整条构建失败（xcodebuild 的 used twice）
  filename "DYProxySettingsScreen.swift" used twice
  本地能提前抓到：scripts/test_symbol_collisions.py
```

三条判据在这里特别重要，因为它们把"只有 CI 才知道"变成"提交前就知道"：

- `test_workflow_yaml.py` — 工作流解析不了时 GitHub 的表现极具误导性（jobs 为空、日志 log not found）
- `test_symbol_collisions.py` — 类型重名 + 文件名重名 + 探针残留（三样都会让整条构建死）
- `test_module_imports.py` — 少一行 import，只有真编译才报

## 环之外的边界（诚实）

- **本机编不了 App**（只有 Command Line Tools，没有 iOS SDK）。所以"能不能真编过"仍然只有 CI 能答；
  预检能覆盖的是**机械原因**，覆盖不了类型系统的深层错误。
- **真机行为**（黑屏、布局、播放）本地无法验证，只能由你装上去看。
- **反向验证必须清理**：有一次探针代码被提交进仓库（`struct ProbeView`），CI 因此红了十分钟。
  现在有判据守着，但"验证完清理"仍然是我的纪律，不是自动保证。

## 现在我该做但还没做的

1. 分诊结果写进 CI 的 job summary（失败时人不用去看原始日志）
2. 判据按受影响文件分片并行（现在是一个 job 串着跑全部）
3. 把"改了 A 就要看 B"的影响面也纳入分诊（现在只有判据维度）
