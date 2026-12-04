#!/bin/sh
# 用本机 Xcode 的 iOS 真机 SDK 编出**未签名 IPA**（TrollStore / 自签安装用）。
#
# 前置：
#   - macOS + Xcode（需要含 iOS 26 SDK 的版本才有液态玻璃；低版本会自动走 DDCompat 降级分支）
#   - XcodeGen（脚本会提示 brew 安装）
#
# 用法：
#   ./scripts/build_unsigned_ipa.sh              # Release
#   CONFIGURATION=Debug ./scripts/build_unsigned_ipa.sh
#
# 产物：dist/neox-<版本>-build<构建号>-unsigned.ipa（附 .sha256；IPA_NAME 可改名）
set -eu
cd "$(dirname "$0")/.."

CONFIGURATION="${CONFIGURATION:-Release}"
IPA_NAME="${IPA_NAME:-neox}"
APP_NAME="${APP_NAME:-neox}"
export IPA_NAME

if ! command -v xcodebuild >/dev/null 2>&1 || ! xcodebuild -version >/dev/null 2>&1; then
    echo "❌ 找不到可用的 Xcode（xcode-select -p 指向 Command Line Tools 不够，必须装 Xcode）" >&2
    exit 1
fi
if ! command -v xcodegen >/dev/null 2>&1; then
    echo "→ 安装 XcodeGen…"
    brew install xcodegen
fi

echo "→ Xcode: $(xcodebuild -version | head -1) / SDK: $(xcrun --sdk iphoneos --show-sdk-version)"
echo "→ 准备 VLCKit（约 1GB，已存在会跳过）…"
./scripts/fetch-vlckit.sh

echo "→ 生成工程（project.yml 是唯一真源）…"
xcodegen generate

echo "→ 清理旧的构建产物…"
rm -rf build dist

echo "→ 编译（真机架构，关闭签名）…"
set -o pipefail
xcodebuild \
    -project DouDuo.xcodeproj \
    -scheme DouDuo \
    -configuration "$CONFIGURATION" \
    -sdk iphoneos \
    -destination 'generic/platform=iOS' \
    -derivedDataPath build \
    CODE_SIGNING_ALLOWED=NO \
    CODE_SIGNING_REQUIRED=NO \
    CODE_SIGN_IDENTITY="" \
    CODE_SIGN_ENTITLEMENTS="" \
    build | tee xcodebuild.log

APP="build/Build/Products/${CONFIGURATION}-iphoneos/${APP_NAME}.app"
[ -d "$APP" ] || { echo "❌ 没找到 $APP（看 xcodebuild.log）" >&2; exit 1; }

echo "→ 打包未签名 IPA…"
python3 scripts/package_unsigned.py "$APP" dist

echo "✅ 完成："
ls -1 dist
