#!/usr/bin/env bash
# 一条命令接上：凭据体检 → 6 道门 → CI 现状。不写盘、不改仓库、不打印 token 值。
set -uo pipefail
cd "$(dirname "$0")/.."

ok(){ printf '  \033[32m✓\033[0m %s\n' "$1"; }
no(){ printf '  \033[31m✗\033[0m %s\n' "$1"; }

echo "== 1. 凭据 =="
PAT="${GITHUB_TOKEN:-}"
if [[ -z "$PAT" && -f "$HOME/.gh_pat" ]]; then PAT="$(cat "$HOME/.gh_pat")"; fi
if [[ -n "$PAT" ]]; then
  ok "token 已找到（${#PAT} 字节，值不打印）"
  [[ -f "$HOME/.gh_pat" ]] && { chmod 600 "$HOME/.gh_pat"; ok "~/.gh_pat 权限 0600"; }
  U=$(curl -sS -m 20 -H "Authorization: Bearer $PAT" https://api.github.com/user \
      | python3 -c "import sys,json;print(json.load(sys.stdin).get('login',''))" 2>/dev/null)
  [[ -n "$U" ]] && ok "身份 $U" || no "token 无效或网络不通"
else
  no "没有 token：跑 gh auth login --hostname github.com --git-protocol https --web --insecure-storage"
  no "  或 echo <PAT> > ~/.gh_pat && chmod 600 ~/.gh_pat"
fi

echo "== 2. 门 =="
FAIL=0
for t in store_engine display_plan cancellable layer_boundary neo_brain naming_layers sim_runtime; do
  if python3 "scripts/test_$t.py" >/dev/null 2>&1; then ok "$t"; else no "$t"; FAIL=1; fi
done

echo "== 3. CI =="
if [[ -n "${PAT:-}" ]]; then
  R=$(curl -sS -m 25 -H "Authorization: Bearer $PAT" \
      "https://api.github.com/repos/neo-trixs/neox/actions/runs?per_page=1" 2>/dev/null \
      | python3 -c "import sys,json;d=json.load(sys.stdin)['workflow_runs'][0];print(d['id'],d['head_sha'][:8],d['status'],d['conclusion'])" 2>/dev/null)
  [[ -n "$R" ]] && ok "$R" || no "查不到（链路超时，重跑本脚本）"
else
  no "跳过（无 token）"
fi

echo
[[ $FAIL -eq 0 ]] && echo "门全绿。下一步：读 docs/architecture/NEXT.md 第 1 步（写盘 26→0，读写成对改）" \
                  || echo "有门红了：先修它，别往下改"
