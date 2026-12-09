#!/usr/bin/env python3
"""登录/匿名身份判据：真编译解析器 + 静态检查凭证存放位置。

要防的三类错：
  1. 凭证进了 UserDefaults（等于明文存在 plist 里）
  2. "登录成功"却没拿到凭证 —— 假成功比登录失败更糟
  3. 匿名身份每次随机（服务端把它当新设备，内容会被降级）

Set-Cookie 解析与状态映射都是纯函数，这里直接编译真源码跑断言，
不复制逻辑 —— 复制一份测的是复制品。
"""

from __future__ import annotations

import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
ACCOUNT = ROOT / "neox/Account"

FIXTURE = r"""
import Foundation

var problems: [String] = []

// 1) 一个响应头里挤了多个 Set-Cookie，且 Expires 里带逗号 —— 不能把 Expires 当成新 cookie
let header = "SESSDATA=abc%2C123; Path=/; Domain=.bilibili.com; Expires=Wed, 21 Oct 2026 07:28:00 GMT, "
    + "bili_jct=deadbeef; Path=/; HttpOnly, DedeUserID=4242; Path=/; Expires=Thu, 22 Oct 2026 07:28:00 GMT"
let parsed = DYCookieParser.cookies(fromSetCookieHeaders: [header])
if parsed["SESSDATA"] != "abc%2C123" { problems.append("SESSDATA 解析错：\(parsed["SESSDATA"] ?? "nil")") }
if parsed["bili_jct"] != "deadbeef" { problems.append("bili_jct 解析错") }
if parsed["DedeUserID"] != "4242" { problems.append("DedeUserID 解析错") }
if parsed.keys.contains("Expires") || parsed.keys.contains("GMT") { problems.append("把属性当成 cookie 了：\(parsed.keys.sorted())") }

// 2) 空值不要（那是删除 cookie 的写法）
let cleared = DYCookieParser.cookies(fromSetCookieHeaders: ["SESSDATA=; Path=/; Max-Age=0"])
if !cleared.isEmpty { problems.append("空值 cookie 被收下了：\(cleared)") }

// 3) 多个独立头也要能合并
let multi = DYCookieParser.cookies(fromSetCookieHeaders: ["a=1; Path=/", "b=2; Path=/"])
if multi != ["a": "1", "b": "2"] { problems.append("多头上游合并失败：\(multi)") }

// 4) 状态映射：成功必须真的带凭证，否则算过期（假成功比失败更糟）
let fake = DYQRLoginStatus.from(code: 0, cookies: [:])
if case .confirmed = fake { problems.append("没有凭证也报登录成功") }
let noUID = DYQRLoginStatus.from(code: 0, cookies: ["SESSDATA": "x"])
if case .confirmed = noUID { problems.append("没有 uid 也报登录成功") }
let real = DYQRLoginStatus.from(code: 0, cookies: ["SESSDATA": "x", "DedeUserID": "42"])
if case .confirmed(_, let uid, _) = real { if uid != "42" { problems.append("uid 取错") } }
else { problems.append("带齐凭证却不算成功") }

let waiting = DYQRLoginStatus.from(code: 86101, cookies: [:])
if waiting != .waiting { problems.append("86101 应当是等待扫码") }
let scanned = DYQRLoginStatus.from(code: 86090, cookies: [:])
if scanned != .scanned { problems.append("86090 应当是已扫码") }
let expired = DYQRLoginStatus.from(code: 86038, cookies: [:])
if expired != .expired { problems.append("86038 应当是过期") }

// 5) 二维码有效期：过期的票不该继续轮询
let old = DYQRLoginTicket(key: "k", url: "u", issuedAt: Date().timeIntervalSince1970 - 400)
if !old.isExpired { problems.append("过期票据没被判过期") }
let freshTicket = DYQRLoginTicket(key: "k", url: "u", issuedAt: Date().timeIntervalSince1970)
if freshTicket.isExpired { problems.append("新票据被判过期") }

if !problems.isEmpty {
    print("登录判据：\(problems.count) 个问题")
    for p in problems { print("  ✗ " + p) }
    exit(1)
}
print("登录判据：0 个问题（Set-Cookie 解析 / 空值 / 多头 / 假成功拒绝 / 状态映射 / 票据过期）")
"""


def static_checks() -> list[str]:
    problems: list[str] = []
    account = (ACCOUNT / "DYIdentity.swift").read_text()
    service = (ACCOUNT / "DYIdentityService.swift").read_text()

    # 凭证只准进 Keychain
    if re.search(r"UserDefaults\.standard\.set\([^)]*cookie", account, re.I):
        problems.append("cookie 进了 UserDefaults（凭证必须进 Keychain）")
    if "DYIMKeychain.setSecret" not in account:
        problems.append("凭证没写进 Keychain")
    if "encodeCookies" not in account or "decodeCookies" not in account:
        problems.append("凭证序列化只在 DYAccountStore 里做（别处不要自己拼 cookie）")

    # 匿名身份必须持久、稳定
    for key in ("neox.account.deviceID", "neox.account.buvid"):
        if key not in account:
            problems.append(f"匿名身份缺持久化键 {key}（每次随机 = 每次都是新设备）")
    if "static func reset()" in account and "退出登录时不动匿名身份" not in account:
        problems.append("匿名身份与账号没分开（退出登录会把设备身份一起清掉）")

    # 登录主机只在一个地方
    hosts = re.findall(r"https?://([a-z0-9.\-]+\.[a-z]{2,})", service)
    if hosts:
        problems.append(f"登录服务主机写死在 URL 里：{sorted(set(hosts))}（应只经 DYAccountConfig.host）")
    if "static var host: String" not in service:
        problems.append("缺 DYAccountConfig.host 单一入口")

    # 轮询不能无限
    if "for _ in 0..<60" not in (ACCOUNT / "DYIdentityLoginScreen.swift").read_text():
        problems.append("轮询没有次数上限（无限轮询是被风控的主要特征）")

    # 不登录必须能用（发现页已移除，口径落在「我」的账号列表与推荐流上）
    mine = (ROOT / "neox/DYMineScreen.swift").read_text()
    if "isSignedIn" not in mine:
        problems.append("「我」没有区分匿名/已登录身份")
    if "未登录" not in mine and "匿名" not in mine:
        problems.append("「我」没说清楚不登录也能用（要有一句未登录也能浏览的说明）")
    return problems



def check_bilibili_entry_is_honest() -> list[str]:
    """「B 站登录不了」的根因是：那一行点开的是**抖音**登录页。

    登完也不会变成 B 站账号，用户只能得出"登录不了"的结论。
    现在的口径：B 站内容走公开接口（不需要登录），账号态未接入就如实说明。
    判据钉住：B 站那一行不许再打开 DYAppLoginScreen。
    """
    mine = (ROOT / "neox/DYMineScreen.swift").read_text()
    problems = []
    marker = 'accessibilityIdentifier("mine.account.bilibili")'
    if marker not in mine:
        return ["「我」里没有 B 站账号行"]
    start = max(0, mine.index(marker) - 700)
    segment = mine[start:mine.index(marker)]
    if "showLogin = true" in segment:
        problems.append("点 B 站还是弹抖音登录页（登完也不是 B 站账号，等于登录不了）")
    if "showBilibiliInfo" not in mine:
        problems.append("B 站账号没有如实说明（内容不需登录 / 账号态未接入）")
    return problems


def main() -> int:
    problems = static_checks() + check_bilibili_entry_is_honest()
    if problems:
        print(f"登录判据：{len(problems)} 个问题")
        for p in problems:
            print("  ✗ " + p)
        return 1

    with tempfile.TemporaryDirectory() as tmp:
        fixture = Path(tmp) / "main.swift"
        fixture.write_text(FIXTURE)
        binary = Path(tmp) / "account"
        src = str(ACCOUNT / "DYQRLogin.swift")
        build = subprocess.run(["swiftc", src, str(fixture), "-o", str(binary)],
                               capture_output=True, text=True)
        if build.returncode != 0:
            print("登录判据：1 个问题")
            print("  ✗ 舱内编译失败：" + build.stderr.strip()[:400])
            return 1
        run = subprocess.run([str(binary)], capture_output=True, text=True)
        print(run.stdout.strip() or run.stderr.strip())
        return run.returncode


if __name__ == "__main__":
    sys.exit(main())
