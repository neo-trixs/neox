#!/bin/sh
# 一次性发布：建 GitHub 仓库 neox → 推 ios16-port → 触发 build-unsigned-ipa。
#
# 用法（token 不写进 git config，用完即弃）：
#   OWNER=neo-trixs GITHUB_TOKEN=ghp_xxx ./scripts/publish_neox.sh
#   OWNER=neo-trixs GITHUB_TOKEN=ghp_xxx FORCE=1 ./scripts/publish_neox.sh   # 覆盖远端已存在的 main
#   DRY_RUN=1 ./scripts/publish_neox.sh                             # 只打印将要做的事
#
# token 需要：classic PAT 勾 `repo`（或 fine-grained 勾 "Administration: read/write" + "Contents: read/write" + "Actions: read/write"）。
# 代理：curl/git 都会读 HTTPS_PROXY，需要时先 export。
set -eu
cd "$(dirname "$0")/.."

REPO="${REPO_NAME:-neox}"
FORCE="${FORCE:-0}"
BRANCH="${BRANCH:-ios16-port}"
WORKFLOW="${WORKFLOW:-build-unsigned-ipa.yml}"
API="https://api.github.com"

if [ "${DRY_RUN:-0}" = "1" ]; then
    echo "DRY_RUN：将要执行"
    echo "  1) GET  $API/user                       # 取登录名"
    echo "  2) GET  $API/repos/<owner>/$REPO        # 已存在就不再建"
    echo "     POST $API/user/repos                 # 否则建仓 $REPO"
    echo "  3) git push <token-url> $BRANCH:main    # 推代码，不写 remote"
    echo "  4) POST $API/repos/<owner>/$REPO/actions/workflows/$WORKFLOW/dispatches"
    exit 0
fi

if [ -z "${GITHUB_TOKEN:-}" ]; then
    echo "❌ 需要 GITHUB_TOKEN。示例：" >&2
    echo "   GITHUB_TOKEN=ghp_xxx ./scripts/publish_neox.sh" >&2
    echo "   （想让 token 不进 shell 历史：先 echo 到 ~/.gh_pat 再 GITHUB_TOKEN=\$(cat ~/.gh_pat) ./scripts/publish_neox.sh）" >&2
    exit 1
fi

api() {
    method="$1"; path="$2"; body="${3:-}"
    if [ -n "$body" ]; then
        curl -sS -X "$method" -H "Authorization: Bearer $GITHUB_TOKEN" \
            -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28" \
            -d "$body" "$API$path"
    else
        curl -sS -X "$method" -H "Authorization: Bearer $GITHUB_TOKEN" \
            -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28" \
            "$API$path"
    fi
}

OWNER="${OWNER:-$(api GET /user | python3 -c 'import json,sys; print(json.load(sys.stdin).get("login",""))')}"
[ -n "$OWNER" ] || { echo "❌ 取不到登录名：token 无效或网络不通（代理？）" >&2; exit 1; }
echo "→ 账号：$OWNER"

PRIVATE="false"
[ "${REPO_PRIVATE:-0}" = "1" ] && PRIVATE="true"

EXISTING="$(api GET "/repos/$OWNER/$REPO" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("full_name") or "")')"
if [ -n "$EXISTING" ]; then
    echo "→ 仓库已存在：${EXISTING}（跳过建仓）"
else
    echo "→ 建仓 $OWNER/${REPO}（private=${PRIVATE}）"
    api POST /user/repos "$(printf '{"name":"%s","private":%s,"description":"neox · 融合媒体源（瓜果）+ 未签名 IPA 流水线","auto_init":false}' "$REPO" "$PRIVATE")" \
        | python3 -c 'import json,sys; d=json.load(sys.stdin); print("   ", d.get("html_url") or d.get("message"))'
fi

echo "→ 推送 $BRANCH → main（token 只在此次 URL 里，不落 git config）"
PUSH_URL="https://x-access-token:$GITHUB_TOKEN@github.com/$OWNER/$REPO.git"
if [ "$FORCE" = "1" ]; then
    git push --force "$PUSH_URL" "$BRANCH:main"
elif ! git push "$PUSH_URL" "$BRANCH:main"; then
    echo "❌ 远端 main 已有内容、非快进被拒。确认要覆盖就加 FORCE=1 重跑。" >&2
    exit 2
fi

git remote set-url origin "https://github.com/$OWNER/$REPO.git" 2>/dev/null || git remote add origin "https://github.com/$OWNER/$REPO.git"
git fetch -q origin 2>/dev/null || true
git branch -q -u origin/main 2>/dev/null || true

echo "→ 触发 ${WORKFLOW}（push 通常已经自动跑了，这里再兜一次）"
api POST "/repos/$OWNER/$REPO/actions/workflows/$WORKFLOW/dispatches" '{"ref":"main"}' >/dev/null \
    && echo "   已触发" || echo "   触发失败（可能已在跑，正常）"

cat <<EOF

✅ 完成
   仓库：  https://github.com/$OWNER/$REPO
   Actions：https://github.com/$OWNER/$REPO/actions/workflows/$WORKFLOW
   IPA：   跑完后在该次 run 的 Artifacts 下载 neox-unsigned-ipa
           （内含 neox-<版本>-build<构建号>-unsigned.ipa + .sha256）
   首次约 15 分钟（装 xcodegen + 下 VLCKit ~1GB），之后命中缓存 6–8 分钟

   安全：token 已用完，建议去 Settings → Developer settings 吊销。
EOF
