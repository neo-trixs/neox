#!/usr/bin/env bash
# 把 app/ios/mobile 镜像到 neox 仓（CI 腿专用构建位）的暂存目录。
#
# 为什么需要镜像：本机只有 CommandLineTools，跑不了 xcodebuild；能出 IPA 的
# 只有 GitHub 的 `neo-trixs/neox`（那个仓里有真 Xcode 的 macOS runner）。
#
# 关键纪律：**镜像不是第二真源**。
#   · 真源永远在 Neo 仓 `app/ios/mobile/`；
#   · 本脚本单向复制，不做手工改动；
#   · 目标是 neox 仓的 `ntui-ios/` 子目录（与既有 `neox/` 应用完全隔离，
#     避免「同名项目」互相污染）；
#   · token 真源一并复制到 `ntui-ios/tokens/design-tokens.json`，
#     使 CI 里的 token 对账不依赖 Neo 仓。
#
# 用法：
#   bash app/ios/mobile/scripts/mirror_to_neox.sh /tmp/ntui-stage
#
# 产出：
#   <stage>/ntui-ios/**                    （NtUI + Neox + project.yml + scripts）
#   <stage>/ntui-ios/tokens/design-tokens.json
#   <stage>/ntui-ios/MIRROR.md
#   <stage>/.github/workflows/ntui-ios.yml

set -euo pipefail
cd "$(dirname "$0")/.."

STAGE="${1:?用法: mirror_to_neox.sh <stage-dir>}"
SRC_TOKENS="../../macos/desktop/neox/design-tokens.json"
DEST="$STAGE/ntui-ios"

rm -rf "$DEST"
mkdir -p "$DEST" "$STAGE/.github/workflows"

# ① 源码（排掉构建产物与生成物）
rsync -a \
  --exclude '.build/' \
  --exclude 'build/' \
  --exclude 'build-sim/' \
  --exclude 'build-device/' \
  --exclude '*.xcodeproj/' \
  --exclude 'Info.plist' \
  --exclude 'Payload/' \
  --exclude '*.ipa' \
  ./ "$DEST/"

# ② token 真源副本（CI 对账锚点）
mkdir -p "$DEST/tokens"
cp "$SRC_TOKENS" "$DEST/tokens/design-tokens.json"

# ③ 区分标识：bundle id 加 .ntui 后缀（与既有 neox 应用不同 App 身份，
#    可同时安装在同一台设备上，也避免 TestFlight/描述文件冲突）
python3 - "$DEST/project.yml" <<'PY'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
s = p.read_text()
s = s.replace("PRODUCT_BUNDLE_IDENTIFIER: com.neotrixs.neox\n",
              "PRODUCT_BUNDLE_IDENTIFIER: com.neotrixs.neox.ntui\n")
s = s.replace("name: Neox\n", "name: NeoxNtUI\n", 1)
# 注意：**不改 PRODUCT_NAME**。XCUITest 的 TEST_TARGET_NAME 按「产物名」找 app，
# 改了产物名（neox-ntui.app）会让 UI 测试报
# "The bundle identifier for Neox couldn't be read. No such file..."。
# 区分靠 display name + bundle id + workflow 名 + IPA 文件名，够用了。
s = s.replace("        CFBundleDisplayName: neox\n", "        CFBundleDisplayName: neox (nt-ui)\n")
p.write_text(s)
PY

# ④ 镜像说明（进仓，禁止把镜像当真源改）
cat > "$DEST/MIRROR.md" <<'MD'
# ntui-ios —— CI 构建镜像（**不是真源**）

本目录由 Neo 仓 `app/ios/mobile/`（nt-ui 的 iOS 实现 + neox 应用层）
单向镜像而来，只为在带真 Xcode 的 macOS runner 上产出未签名 IPA。

- 真源：`neo-trixs/Neo` → `app/ios/mobile/`
- 镜像脚本：`app/ios/mobile/scripts/mirror_to_neox.sh`
- **不要在本目录手改**：下次镜像会覆盖。要改去真源改。

与同仓 `neox/`（另一个 App）的关系：完全隔离 ——
不同目录、不同 Xcode 工程、不同 bundle id（`com.neotrixs.neox.ntui`）、
不同 workflow（`ntui-ios.yml`）。
MD

# ⑤ workflow
cp "$(dirname "$0")/../ci/ntui-ios.yml" "$STAGE/.github/workflows/ntui-ios.yml"

echo "mirrored -> $DEST"
du -sh "$DEST"
