#!/bin/bash
# 拉 GitHub Actions artifact：绕开「下载到 90% 就停」的坑。
#
# 坑的真相（2026-12-08 实测）：
#   - api.github.com 的 artifact 下载地址是 302，**重定向那一跳不支持 Range**
#   - 真正的文件在 Azure Blob（productionresultssa*.blob.core.windows.net），**它支持 Range**
#   - 所以 `curl -L -C -` 一定失败：Range 发给了不支持的 302 那一跳
#
# 做法：先拿重定向后的 blob 直链，再按 1MB 分块用 Range 取，最后拼起来。
# 每块都校验 206 + 字节数；遇到 403（SAS 过期）就重新取一次直链。
# 分块的好处：单块失败只需重来那 1MB，而整包失败要重来 24MB。
#
# 用法：
#   scripts/fetch_artifact.sh <run_id> <artifact_name> <输出文件>
#   例：scripts/fetch_artifact.sh 48049787434 neox-unsigned-ipa ~/Downloads/neox.ipa
set -u

RUN_ID="${1:?用法: fetch_artifact.sh <run_id> <artifact_name> <out>}"
ART_NAME="${2:?缺 artifact 名称}"
OUT="${3:?缺输出文件}"
REPO="${REPO:-neo-trixs/neox}"
TOKEN_FILE="${TOKEN_FILE:-/tmp/.ghtok_x}"
CHUNK="${CHUNK:-1000000}"

GH_TOKEN=$(cat "$TOKEN_FILE" 2>/dev/null || echo "")
[ -z "$GH_TOKEN" ] && { echo "缺 token：$TOKEN_FILE"; exit 2; }
export GH_TOKEN
unset HTTPS_PROXY HTTP_PROXY ALL_PROXY        # 本机代理不稳，直连反而更可靠

ART_ID=$(curl -sS -H "Authorization: Bearer $GH_TOKEN" \
  "https://api.github.com/repos/$REPO/actions/runs/$RUN_ID/artifacts" \
  | python3 -c "import json,sys;print(next(a['id'] for a in json.load(sys.stdin)['artifacts'] if a['name']=='$ART_NAME'))")
[ -z "$ART_ID" ] && { echo "找不到 artifact：$ART_NAME"; exit 3; }
echo "artifact id = $ART_ID"

new_url() {
  curl -sS -H "Authorization: Bearer $GH_TOKEN" -o /dev/null -w '%{redirect_url}' \
    "https://api.github.com/repos/$REPO/actions/artifacts/$ART_ID/zip"
}

URL=$(new_url)
TOTAL=$(curl -sS -I --http1.1 "$URL" | awk 'tolower($1)=="content-length:"{print $2}' | tr -d '\r')
[ -z "$TOTAL" ] && { echo "拿不到 Content-Length"; exit 4; }
echo "总大小 $TOTAL 字节，按 $CHUNK 字节分块"

: > "$OUT.part"
start=0
while [ "$start" -lt "$TOTAL" ]; do
  end=$((start + CHUNK - 1)); [ $end -ge $TOTAL ] && end=$((TOTAL - 1))
  want=$((end - start + 1)); got=0
  for attempt in 1 2 3; do
    code=$(curl -sS --http1.1 -r "$start-$end" -o /tmp/.artifact_chunk "$URL" -w "%{http_code}" 2>/dev/null)
    got=$(stat -f%z /tmp/.artifact_chunk 2>/dev/null || echo 0)
    [ "$code" = "206" ] && [ "$got" = "$want" ] && break
    if [ "$code" = "403" ] || [ "$code" = "404" ]; then URL=$(new_url); fi
  done
  if [ "$got" != "$want" ]; then echo "第 $attempt 次仍失败：$start（code=$code got=$got want=$want）"; exit 5; fi
  cat /tmp/.artifact_chunk >> "$OUT.part"
  start=$((end + 1))
  printf '\r%s/%s' "$start" "$TOTAL"
done
echo
mv "$OUT.part" "$OUT"
echo "完成：$OUT（$(stat -f%z "$OUT") 字节）"
