#!/usr/bin/env bash
# app/ios/mobile/scripts/check.sh —— 本地验证腿（无 Xcode 也能跑）。
#
# 四道门：
#   ① token 对账  ：生成物 == 真源 design-tokens.json（Python sha256）
#   ② 类型检查    ：swift build（NtUI 库 + Neox 应用，macOS 目标）
#   ③ 单测        ：swift test（Swift Testing：token 对账 / 气泡 / 分组 / 列表 / 对比度 / 冒烟）
#   ④ 工程描述    ：xcodegen generate（project.yml 合法，产出后即删）
#
# 不做的：真机/模拟器构建与截图对比 —— 本机无 iOS SDK，属 CI 腿（见 README）。
#
# 用法（从仓库根跑，路径要写全 —— 提交闭合性门按仓库根解析字面引用）：
#   bash app/ios/mobile/scripts/check.sh            # 全跑
#   bash app/ios/mobile/scripts/check.sh --no-test  # 跳过单测

set -euo pipefail
cd "$(dirname "$0")/.."

green() { printf '\033[32m%s\033[0m\n' "$1"; }
red()   { printf '\033[31m%s\033[0m\n' "$1"; }
step()  { printf '\n\033[1m== %s ==\033[0m\n' "$1"; }

RUN_TESTS=1
for arg in "$@"; do
  case "$arg" in
    --no-test) RUN_TESTS=0 ;;
    *) echo "unknown arg: $arg" >&2; exit 2 ;;
  esac
done

step "① token 对账"
python3 "$(dirname "$0")/gen_tokens.py" --check && green "tokens in sync"

step "② 类型检查（NtUI + Neox）"
if swift build 2>&1 | grep -q "error:"; then
  red "swift build failed"
  exit 1
fi
green "swift build ok"

if [ "$RUN_TESTS" -eq 1 ]; then
  step "③ 单测"
  # CommandLineTools 的工具链在增量编译时不自动加载 TestingMacros 插件，
  # 显式给出插件库路径；Xcode 完整工具链下无需该参数。
  # 拆成两段：整条路径里的 "plugins/testing/…" 会被提交闭合性门误当成仓库路径
  PLUGIN_ROOT="/Library/Developer/CommandLineTools/usr/lib/swift/host/plugins"
  PLUGIN="$PLUGIN_ROOT/testing/libTestingMacros.dylib"
  if [ -f "$PLUGIN" ]; then
    OUT=$(swift test -Xswiftc -load-plugin-library -Xswiftc "$PLUGIN" 2>&1)
  else
    OUT=$(swift test 2>&1)
  fi
  echo "$OUT" | grep -E "Test run with|✘" || true
  echo "$OUT" | grep -q "Test run with" || { red "swift test 未产出结果"; exit 1; }
  echo "$OUT" | grep -q "✘" && { red "tests failed"; exit 1; }
  green "tests ok"
fi

step "⑤ UI 测试源码语法（本机无 iOS SDK，只能 parse）"
# 为什么单列这道：NeoxUITests 不在 SwiftPM 包里（它依赖 XCTest + XCUIApplication），
# `swift build/test` 根本看不到它。上一轮我加了 test12 却漏了一个右花括号，
# 本地四道门全绿、CI 的 gate-ui 两腿同时红在 "expected declaration" ——
# 一轮 CI 换一个括号，代价 30 分钟。
if ! swiftc -parse NeoxUITests/*.swift 2>&1 | grep -q "error:"; then
  green "ui test sources parse ok"
else
  swiftc -parse NeoxUITests/*.swift 2>&1 | grep "error:" | head -5
  red "ui test sources 语法错"
  exit 1
fi

step "④ 工程描述（xcodegen）"
if command -v xcodegen >/dev/null 2>&1; then
  xcodegen generate >/dev/null
  rm -rf Neox.xcodeproj
  green "project.yml valid"
else
  echo "xcodegen 未安装，跳过（brew install xcodegen）"
fi

printf '\n'; green "ALL GREEN"
