# 虚拟 iPhone 交互验证：评估记录（**未采用，已卸载**）

> 2026-12-09：评估 Lakr233/vphone-cli（MIT，Apple Silicon 上跑真 iOS 虚拟机），
> 判断「值不值得作为本地交互测试腿」。结论：**不采用**，按用户要求已卸载。
> 本文件保留评估证据与替代方案，避免以后有人再走一遍。

## 1. 它是什么（评估时读到的事实）

- 用 `Virtualization.framework` + PCC 研究虚拟机在 Apple Silicon Mac 上跑**真 iOS**。
- 三个部件：`vphone-launchpad.app`（特权与签名动作、建/跑机器）、
  `vphone-launchpad-cli`（无状态客户端）、每台机器一个 `vphone.sock`
  （一行 JSON 一个请求：`tap`/`swipe`/`type`/`screenshot`/`rpc`）。
- 能力上确实覆盖我们缺的那一段：`ui.tree`、`ui.element.activate`、
  `ui.element.attributes`、`input.tap`、`apps.install`、`apps.launch` ——
  可以按无障碍文本定位元素做交互断言，不必写死坐标。
- 它的工程纪律值得记：`vm start --wait` 返回 ≠ daemon 就绪（先 `ping`）；
  建机器是数十 GB 的一次性动作，不能自动重试；宿主机安全设置属于机器主人。

## 2. 为什么没采用（三条硬约束）

1. **需要一个常驻的特权 helper**：安装时写入
   `/Library/PrivilegedHelperTools/com.vphone.launchpad.helper` 与
   `/Library/LaunchDaemons/com.vphone.launchpad.helper.plist`（root），
   机器上多一个开机自启的 root 守护进程，只为了跑测试。
2. **建机器要下载 IPSW + 还原树（数十 GB）**，且一次只能建一台；
   本机剩余 146 GB，空间够但代价与「一次 UI 验证」不成比例。
3. **宿主配置要求触碰系统级开关**（Developer Tools 授权、AMFI 允许列表 /
   恢复模式配置）。我们的原则是**不为测试改变宿主机安全姿态**。

另一条现实约束：GitHub 的 macOS runner 本身是虚拟机，PV=3 guest 不能嵌套，
所以这条腿也无法搬进 CI，只能本机跑 —— 收益/成本进一步变差。

## 3. 卸载记录

已删除（用户级）：

```
/Applications/vphone-launchpad.app
~/.local/bin/vphone-launchpad-cli          （符号链接）
~/.vphone/                                 （机器库，本次未建机器）
~/Library/Application Support/vphone-launchpad/
~/Library/Caches/com.vphone.launchpad
~/Library/Preferences/com.vphone.launchpad.plist
```

**仍残留（需要管理员权限，未执行）**：

```
/Library/LaunchDaemons/com.vphone.launchpad.helper.plist
/Library/PrivilegedHelperTools/com.vphone.launchpad.helper   （进程 93614 仍在跑）
```

彻底清掉需要（会要求输入管理员密码）：

```sh
sudo launchctl bootout system /Library/LaunchDaemons/com.vphone.launchpad.helper.plist
sudo rm -f /Library/LaunchDaemons/com.vphone.launchpad.helper.plist
sudo rm -f /Library/PrivilegedHelperTools/com.vphone.launchpad.helper
```

## 4. 那交互测试怎么办（替代路线，按成本排序）

1. **CI 已有：静态截图 + 像素基线**（`gate-shots` + `scripts/shots_compare.py`）——
   覆盖「渲染对不对」，不覆盖「交互后变没变」。
2. **加 XCUITest 靶**（推荐下一步）：xcodegen 生成 `bundle.ui-testing` 靶，
   `xcodebuild test -destination 'platform=iOS Simulator'` 就能在 CI 里点、
   打字、断言无障碍标签 —— 不需要虚拟机，也不需要宿主机特权。
   我们现在的无障碍标签已经为此铺好（行 = 标题+副标题+未读数，
   气泡 = 作者+内容+时间+投递态，按钮都有 label）。
3. **纯逻辑兜底**：交互里最容易出错的四条（幂等/竞态/状态机/容差）已抽成
   纯类型并有害断言测试（`NtSendPipeline`、`NtPressTracker`），
   这部分本来就不该靠 UI 测试覆盖。
