#!/bin/bash
# 推送重试：本机到 github.com 的链路时通时断（LibreSSL / HTTP2 framing / Empty reply / 75s 超时）。
# 手动重试这件事我这轮重复敲了八次 —— 该由脚本做，人只该看结论。
#
# 用法：scripts/push_retry.sh [远程] [分支] [次数]
# 退出码：0 已推送（含"已经是最新"）；1 用尽次数仍失败
set -uo pipefail

REMOTE=${1:-origin}
BRANCH=${2:-main}
TRIES=${3:-6}
TOKEN_FILE=${GH_TOKEN_FILE:-/tmp/.ghtok_x}

cd "$(git rev-parse --show-toplevel)" || exit 1

for attempt in $(seq 1 "$TRIES"); do
  out=$(git -c http.version=HTTP/1.1 \
            -c 'http.https://github.com/.proxy=' \
            -c credential.helper="!f() { echo username=$(git config user.name || echo x); echo \"password=\$(cat $TOKEN_FILE)\"; }; f" \
            push "$REMOTE" "$BRANCH" 2>&1 | tail -1)
  case "$out" in
    *"->"*|*"Everything up-to-date"*)
      echo "推送成功（第 $attempt 次）：$out"
      exit 0
      ;;
  esac
  echo "[$attempt/$TRIES] 失败：${out:0:90}"
  sleep $((attempt * 15))
done

echo "推送失败：$TRIES 次都没成功。最后一条：$out"
echo "下一步：先跑 scripts/ci_triage.py 看远端状态，或换网络（代理常是原因）。"
exit 1
