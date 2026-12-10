# ntui-ios —— CI 构建镜像（**不是真源**）

本目录由 Neo 仓 `app/ios/mobile/`（nt-ui 的 iOS 实现 + neox 应用层）
单向镜像而来，只为在带真 Xcode 的 macOS runner 上产出未签名 IPA。

- 真源：`neo-trixs/Neo` → `app/ios/mobile/`
- 镜像脚本：`app/ios/mobile/scripts/mirror_to_neox.sh`
- **不要在本目录手改**：下次镜像会覆盖。要改去真源改。

与同仓 `neox/`（另一个 App）的关系：完全隔离 ——
不同目录、不同 Xcode 工程、不同 bundle id（`com.neotrixs.neox.ntui`）、
不同 workflow（`ntui-ios.yml`）。
