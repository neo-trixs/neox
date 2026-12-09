#!/bin/bash
# 无线连真机做取证：找设备 → 读版本 → 抓一段日志 → 拉崩溃报告。
#
# 为什么要有它：真机上的「白屏」在这一侧是看不见的 —— 本机没有 iOS SDK，
# 也没有 Xcode 的截图服务（screenshotr 要挂开发者镜像）。但**日志和崩溃报告
# 不需要签名、不需要 Xcode**，只需要手机上「信任这台电脑 + 同 Wi-Fi」。
# 于是判据变成：装完之后有没有进程、有没有崩溃、日志里说了什么。
#
# 用法：
#   scripts/device_probe.sh                 # 自动找设备，抓 20 秒全量日志
#   scripts/device_probe.sh -s 40           # 抓 40 秒
#   scripts/device_probe.sh -p neox         # 只留进程名/关键词含 neox 的行
#   scripts/device_probe.sh -c              # 仅拉崩溃报告
#
# 依赖：brew install libimobiledevice
set -uo pipefail

UDID=${UDID:-}
SECONDS_TO_WATCH=20
FILTER=""
CRASH_ONLY=0

while getopts "s:p:u:c" opt; do
  case $opt in
    s) SECONDS_TO_WATCH=$OPTARG ;;
    p) FILTER=$OPTARG ;;
    u) UDID=$OPTARG ;;
    c) CRASH_ONLY=1 ;;
    *) echo "用法: $0 [-s 秒数] [-p 关键词] [-u UDID] [-c]"; exit 2 ;;
  esac
done

command -v idevice_id >/dev/null || { echo "缺 libimobiledevice：brew install libimobiledevice"; exit 2; }

# 无线设备是间歇可见的（usbmuxd 靠 mDNS 重新发现），所以重试是正常路径，不是异常。
find_device() {
  for attempt in 1 2 3 4 5 6; do
    if [ -z "$UDID" ]; then
      UDID=$(timeout 15 idevice_id -n -l 2>/dev/null | head -1 | awk '{print $1}')
    fi
    if [ -n "$UDID" ] && timeout 15 idevice_id -n -l 2>/dev/null | grep -q "$UDID"; then
      echo "$UDID"; return 0
    fi
    sleep 4
  done
  return 1
}

if ! UDID=$(find_device); then
  cat <<'MSG'
没找到无线设备。依次查：
  1. 手机和 Mac 在同一个 Wi-Fi（不同网段/AP 隔离就看不到）；
  2. 手机「设置 → 开发者 → 通过网络连接」不是必须的，但 USB 连过一次并「信任」过是必须的；
  3. `dns-sd -B _apple-mobdev2._tcp local.` 能看到设备才算在同一广播域；
  4. 锁屏状态下有时会掉，解锁重试一次。
MSG
  exit 1
fi

echo "设备：$UDID"
timeout 20 ideviceinfo -n -u "$UDID" 2>/dev/null |
  grep -E "^(DeviceName|ProductType|ProductVersion|BuildVersion)" | sed 's/^/  /'

if [ "$CRASH_ONLY" = 0 ]; then
  note=""
  [ -n "$FILTER" ] && note="（关键词：$FILTER）"
  echo "== 抓日志 ${SECONDS_TO_WATCH}s ${note} =="
  if [ -n "$FILTER" ]; then
    timeout "$SECONDS_TO_WATCH" idevicesyslog -n -u "$UDID" 2>/dev/null | grep -i --line-buffered "$FILTER" | head -200
  else
    timeout "$SECONDS_TO_WATCH" idevicesyslog -n -u "$UDID" 2>/dev/null | head -200
  fi
  echo "== 日志结束（无输出 = 这 ${SECONDS_TO_WATCH}s 内没有对应进程在说话） =="
fi

echo "== 崩溃报告（com.opa334 / neox / 最近 3 个） =="
tmp=$(mktemp -d)
if timeout 60 idevicecrashreport -n -u "$UDID" -k "$tmp" >/dev/null 2>&1; then
  ls -t "$tmp" 2>/dev/null | grep -iE "neox|TrollStore|JetsamEvent" | head -3 | while read -r f; do
    echo "--- $f ---"
    grep -aE "^(Process|Exception Type|Termination Reason|Triggered by Thread)" "$tmp/$f" 2>/dev/null | head -6
  done
  [ -z "$(ls -A "$tmp" 2>/dev/null)" ] && echo "  （没有崩溃报告）"
else
  echo "  （读不到崩溃目录：设备未信任，或该服务在无线下不可用）"
fi
rm -rf "$tmp"
