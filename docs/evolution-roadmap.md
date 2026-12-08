# 进化路线图（唯一在途清单，近远期融合）

这份文件是**近任务与远任务的融合体**：每条都写清「为什么现在做」「做完怎么证明」。
只存未完成项，完成即退场（证据在 commit 与判据读数里）。台账口径见
`config/gates-quarantine.json`，机制见 `docs/evolution.md`。

## 现状读数（每次收工更新）

| 指标 | 现在 | 备注 |
| --- | --- | --- |
| 静态判据 | 86 个，绿 64 / 红 22（全部台账内） | 起点 87 个 / 绿 40 / 红 47 |
| 判据空洞 | 0（预算 0） | `gate_vacuity_probe.py` |
| 判据盲区 | 0（预算 0） | `gate_scope_probe.py` |
| 真机证据（L3） | **0** | `device_drive.py --run` 一次没跑 |
| 真网络验证 | 时有 degraded | `nt_verify_network.py` 如实报，不粉饰 |

## 近任务（1~2 轮内能收口，机械优先）

| # | 事项 | 为什么现在 | 完成判据 |
| --- | --- | --- | --- |
| N1 | 台账剩 23 条：17 锚点漂移 + 6 断言冲突 | 工作表 `docs/gate-burndown.md` 已把每条缺什么列出来 | 台账 ≤ 10，且每条烧掉时 `python3 scripts/test_x.py` 真绿 |
| N2 | ~~screen_awake~~ 已绿；剩 `cache_order` / `live_playback_gate` 两条 | 两条都撞上「编译夹具依赖 iOS SDK / 依赖链无底洞」，与 N3 同源 | 随 N3 一起修：夹具改用 SwiftPM 产物 + iOS SDK |
| N3 | `test_stream_plan` 换成 SwiftPM 产物编译 | 单文件夹具依赖链拖进整个包，再补源文件是无底洞 | 夹具 `swift build` 后链接 NeoxCore |
| N4 | 慢判据治理：`test_hashtags` 77s、`live_pane_bounds` 40s | CI 静态步骤预算 8 分钟，两个就吃掉 1/4 | 单判据 ≤ 20s，或标 `gate-heavy` 另起一步 |
| N5 | 真实 L3：装 `iphone-control` 跑通 `device_drive.py --run` | 白屏那类 bug 只有真机能兜底，至今零证据 | 一次完整 7 步冒烟 + 截图证据落 `reports/` |

## 远任务（需要设计，不是加班能做完）

| # | 事项 | 为什么远期 | 起手动作 |
| --- | --- | --- | --- |
| F1 | 判据从「静态 + 编译夹具」升级为「纹波式验证」：断言改代码后行为真的变 | 空洞/盲区探针只能抓形态，抓不到「断言写错但一直绿」 | 选 3 条核心判据做变异测试（人为破坏实现，判据必须红） |
| F2 | Neo ↔ neox 融合：Neo 侧 `capability_registry.json` 收录 neox 的 run_gates / device_drive / 自检阶梯 | 现在两仓靠约定协作，没有机器可读的能力登记 | 在 Neo 加 3 条 capability 条目并让 `check_tool_entrypoints.py` 认它 |
| F3 | 「neobot app」对象确认 | 本机与两仓都没有这个对象，融合无从谈起 | 定向检索确认真实仓库/项目名 |
| F4 | 单一真源从「文档约定」升级为「机器校验」：标识符、特性表、媒体源、默认值四处 | 已经在漂（清单漏子目录、判据读错文件都是同因） | 写一个 `ssot_check.py`，四处各给一条断言 |
| F5 | 真机驱动纳入回归：CI 不可能的，改成「发版前 checklist + 脚本一键跑」 | 真机在开发者手上，不在 runner 上 | 把冒烟路径产品化成 `make device-smoke` |

## 规矩（不变）

1. 说「做完了」必须报跑到哪一层（L0 静态 / L1 语法 / L2 离屏渲染 / L3 真机）。
2. 台账只准减不准增；条目的 `reason`/`fix` 不许空着。
3. 判据跟着代码搬家，不跟就是盲区；断言不存在的字符串就是空洞 —— 两个探针都接了 CI。
4. 每次收工：CI 绿 → 合 main → `nt_reflect.py` 记反思（proven 只取 PASS 层）。
