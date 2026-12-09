#!/usr/bin/env python3
"""逐条核对「用户提的问题到底修没修」—— 只输出机器能验的事实，不写感想。

为什么单独做这个：判据是给 CI 拦回归的，颗粒度是"某个机制还在不在"；
而用户问的是"我提的那几件事修了没有"。两者不是一回事，所以这里按**问题**逐条验，
每条都给出它落在哪个文件/哪一行证据上。验不到的就说验不到。

Run: python3 scripts/audit_status.py
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
N = ROOT / "neox"


def read(rel: str) -> str:
    p = ROOT / rel
    return p.read_text(encoding="utf-8") if p.exists() else ""


def has(rel: str, *needles: str) -> bool:
    body = read(rel)
    return bool(body) and all(n in body for n in needles)


def count(rel: str, needle: str) -> int:
    return read(rel).count(needle)


rows: list[tuple[str, bool, str]] = []


def check(claim: str, ok: bool, evidence: str) -> None:
    rows.append((claim, ok, evidence))


# ---- 本轮修的问题
check("数据源「关不掉」",
      count("neox/DYMediaSource.swift", "DYSourcePreferenceStore.isEnabled") >= 2
      and "DYSourcePreferenceStore.isEnabled" in read("neox/DYRemoteSourceStore.swift"),
      "DYMediaStore.load() + 外部源取数都按偏好过滤")

check("会话界面按 WeChat 排",
      "enum ListWeChat" in read("neox/DYTelegramTheme.swift")
      and count("neox/IM/DYIMChatListScreen.swift", "ListWeChat") >= 5
      and "topTrailing) { unreadBadge" in read("neox/IM/DYIMChatListScreen.swift"),
      "ListWeChat 度量组 + 红点压头像右上角")

check("登录后自动加载私信",
      ".dyAccountChanged" in read("neox/DYMineScreen.swift")
      and "publisher(for: .dyAccountChanged)" in read("neox/IM/DYIMChatListScreen.swift"),
      "dyAccountChanged 广播 + 会话列表监听")

check("发现页已移除",
      not (N / "DYDiscoverScreen.swift").exists()
      and "case recommend, messages, mine" in read("neox/DYBottomTab.swift"),
      "文件已删；底栏 = 推荐/信息/我")

check("推荐只推能加载的 抖音/B站/小红书",
      'allowed: Set<String> = ["douyin", "bilibili", "xiaohongshu"]' in read("neox/DYMediaSource.swift")
      and "DYRecommendSources.accepts($0)" in read("neox/DYFeedModel.swift"),
      "DYRecommendSources + 合并时过滤")

check("上下划切视频（长按不再抢手势）",
      "simultaneousGesture(" in read("neox/DYVideoPages.swift")
      and ".onLongPressGesture(" not in "\n".join(
          l for l in read("neox/DYVideoPages.swift").splitlines() if not l.strip().startswith("//")),
      "改 simultaneousGesture")

check("单击「推荐」= 刷新",
      "refreshRecommend()" in read("neox/DYUpstreamFeedScreen.swift"),
      "refreshRecommend：清空重拉")

# 设置里还有没有重复项：按标题/键去重
feature = read("neox/Features/DYFeature.swift")
titles = re.findall(r'title: "([^"]+)"', feature)
keys = re.findall(r'key: "([^"]+)"', feature)
check("设置里没有重复开关",
      len(titles) == len(set(titles)) and len(keys) == len(set(keys)),
      f"{len(titles)} 个开关，无重复标题/键")

check("默认最高画质",
      read("neox/Features/DYFeature.swift").count("defaultChoice: DYVideoQuality.p1080.rawValue") >= 2,
      "Wi-Fi / 蜂窝默认 1080")

check("默认去广告",
      'douyin_feed_ads_v1") as? Bool ?? false' in read("neox/DYFeedModel.swift"),
      "广告开关默认关（= 默认去广告）")

check("信息能收私信/回复（标签 + 双通道）",
      "case recommend, messages, mine" in read("neox/DYBottomTab.swift")
      and "dyOpenMessages" in read("neox/DYMineScreen.swift")
      and "publisher(for: .dyOpenMessages)" in read("neox/DYUpstreamFeedScreen.swift"),
      "底栏信息 + 「我→信息」入口")

check("B 站账号密码登录（代码链路）",
      all(s in read("neox/Account/DYBilibiliPasswordLogin.swift") for s in
          ("SecKeyCreateEncryptedData(", ".rsaEncryptionPKCS1", "DYAnonymousIdentity.cookies",
           'found["SESSDATA"] != nil', "validate: String?"))
      and "DYBilibiliLoginScreen(" in read("neox/DYMineScreen.swift"),
      "/key → PKCS#1(hash+密码) → /login → 只认 SESSDATA；已接进「我」")

# ---- 明确没做的
check("按两张截图做 UI 微调", False, "视觉模型对 IMG_1474/1475 返回 HTTP 403，图读不到 → 未动任何视觉")
check("小红书 / X 登录", False, "按你的口径：不能同类型实现就先不做（小红书要签名器、X 要 OAuth 凭据）")
check("真机验证", False, "本机无 iOS SDK、无可用设备；以上全部是静态判据 + CI 编译通过")
check("逐页动效打磨（「交互丝滑」）", False, "只做了手势冲突修复 + 触觉分级 + 既有弹簧动画，没有逐页过一遍")

# ---- 已知缺口（台账里认下的）
ledger = read("docs/interaction-principles.md")
gaps = [l.strip(" -") for l in ledger.splitlines() if "🔜" in l]
check("台账里仍标 🔜 的缺口", len(gaps) == 0, f"{len(gaps)} 条：撤销吐司 / 动态字号 / 减弱动态效果 等")

width = max(len(r[0]) for r in rows)
done = sum(1 for _, ok, _ in rows if ok)
print(f"状态核对：{done}/{len(rows)} 项已修\n")
for claim, ok, evidence in rows:
    print(f"{'✅' if ok else '❌'} {claim.ljust(width)}  {evidence}")
print()
if any(ok for _, ok, _ in rows if "截图" in _ or "登录" in _):
    pass
sys.exit(0)
