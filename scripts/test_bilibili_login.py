#!/usr/bin/env python3
"""判据：B 站账号密码登录是真实现，不是摆样子。

实现路径（和网页登录同一套公开接口）：
  1. GET  /x/passport-login/web/key        → hash + RSA 公钥
  2. PKCS#1 v1.5 加密 "hash + 密码"        → 明文只在本机内存里存在一次
  3. POST /x/passport-login/web/login      → Set-Cookie: SESSDATA / bili_jct / DedeUserID
  4. 凭证只经 DYIdentityStore（Keychain）落盘

判据钉六件事（都是"错了会出事"的）：
  · 密码必须加密后再发（不许把明文塞进请求体）；
  · 必须挑出 SESSDATA 才算登录成功（只有 code=0 不算）；
  · 错误码要翻译成人话（-629 账号密码错 / -105 验证码错 / 86038 风控）；
  · 验证码拿不到就如实说"改用扫码"，不许假装能过；
  · 密码框是 SecureField，且不许写进日志/UserDefaults；
  · 主机名只经 DYIdentityConfig（不许在别处拼 URL）。
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SERVICE = (ROOT / "neox/Account/DYBilibiliPasswordLogin.swift").read_text(encoding="utf-8")
SCREEN = (ROOT / "neox/Account/DYBilibiliLoginScreen.swift").read_text(encoding="utf-8")
MINE = (ROOT / "neox/DYMineScreen.swift").read_text(encoding="utf-8")

problems: list[str] = []

# 1. 加密
if "SecKeyCreateEncryptedData(" not in SERVICE:
    problems.append("密码没有用 RSA 公钥加密（SecKeyCreateEncryptedData）")
if ".rsaEncryptionPKCS1" not in SERVICE:
    problems.append("加密算法不是 PKCS#1 v1.5（B 站网页就是这么算的）")
if not re.search(r"hash\s*\+\s*password", SERVICE):
    problems.append("加密内容不是 hash+密码（少了 hash，服务端一定解不出）")

# 2. 成功判定必须有 SESSDATA
if 'found["SESSDATA"] != nil' not in SERVICE:
    problems.append("没有校验 SESSDATA：code=0 也可能没给登录态")

# 3. 错误码翻译
for code, meaning in (("-629", "账号或密码"), ("-105", "验证码"), ("86038", "风控")):
    if code not in SERVICE:
        problems.append(f"没有处理错误码 {code}（{meaning}）")

# 4. 验证码如实
if "needCaptcha" not in SERVICE or "needCaptcha" not in SCREEN:
    problems.append("需要验证码时没有如实提示（不许假装能过）")
if "改用扫码" not in SCREEN and "扫码登录" not in SCREEN:
    problems.append("需要验证码时没有引导去扫码")

# 5. 密码处理
if "SecureField(" not in SCREEN:
    problems.append("密码框不是 SecureField")
for leak in ("print(", "NSLog(", "DYLiveModel.log("):
    wiped = re.sub(r"\b\(error as\? LocalizedError\)[^\n]*", "", SERVICE)
    if leak in wiped and "password" in wiped.split(leak, 1)[-1][:200]:
        problems.append(f"密码可能被 {leak.strip('(')} 写进日志")

# 5b. 设备指纹 + 验证码重试（新设备不带 buvid 必被风控；过了验证码要能带上重试）
if "DYAnonymousIdentity.cookies" not in SERVICE:
    problems.append("登录请求没有带匿名设备指纹（buvid）：新设备必被风控拦")
if "validate: String?" not in SERVICE or 'name: "validate"' not in SERVICE:
    problems.append("验证码通过后没有带上 validate 重试（等于永远过不了验证码那一步）")

# 6. 主机名单一入口
if "https://passport" in SERVICE:
    problems.append("URL 里写死了主机名（应只经 DYIdentityConfig.host）")

# 7. 真的接进了界面
if "DYBilibiliLoginScreen(" not in MINE:
    problems.append("「我」里的 B 站行没有接这个登录页")

if problems:
    print(f"B 站登录判据：{len(problems)} 个问题")
    for p in problems:
        print("  ✗ " + p)
    sys.exit(1)
print("B 站登录判据：RSA 加密提交 · 只认 SESSDATA · 错误码说人话 · 验证码如实引导扫码 · 密码不进日志")
