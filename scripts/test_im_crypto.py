#!/usr/bin/env python3
"""端到端加密判据：真编译、真跑正向与反向用例（不是只读源码）。

`neox/IM/DYIMCrypto.swift` 只依赖 Foundation + CryptoKit，所以可以在这里就地编译执行。
验的是「错了会坏」的那些点：
  - 同样的房间 + 同样的口令 ⇒ 解得开
  - 口令错 / 房间错 ⇒ 解不开（不能悄悄返回垃圾或空串）
  - 密文被改一位 ⇒ 认证失败（AES-GCM 的意义就在这里）
  - 口令太短 ⇒ 直接拒绝，而不是「也能加密」
  - 密文里看不到明文（中继确实只能看到密文）
"""

from __future__ import annotations

import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CRYPTO = ROOT / "neox/IM/DYIMCrypto.swift"
MODELS = ROOT / "neox/Models/DYIMModels.swift"   # 信封模型住在 Models/（数据不是视图）

HARNESS = r'''
import Foundation

var failures = 0
func check(_ condition: Bool, _ name: String) {
    if !condition { failures += 1; print("FAIL " + name) }
}

let room = "neox"
let secret = "correct horse battery"
let plaintext = "帮我看下这条视频的分镜"

// 1) 正向：同一个房间 + 同一口令
if let envelope = try? DYIMCrypto.seal(plaintext, chatID: "c1", sender: "iPhone",
                                       room: room, secret: secret) {
    let opened = try? DYIMCrypto.open(envelope, room: room, secret: secret)
    check(opened == plaintext, "同口令应能解开")
    // 2) 中继只看得到密文
    check(!envelope.ciphertext.contains("分镜"), "密文里不该出现明文")
    check(!envelope.deviceVisibleSummary.contains("分镜"), "摘要里不该出现明文")
    // 3) 口令错
    check((try? DYIMCrypto.open(envelope, room: room, secret: "wrong password")) == nil, "口令错必须失败")
    // 4) 房间错（同口令不同房间，密钥不同）
    check((try? DYIMCrypto.open(envelope, room: "other", secret: secret)) == nil, "换房间必须失败")
    // 5) 篡改：改一位密文，认证标签就该报错
    var tampered = envelope
    var bytes = Array(envelope.ciphertext)
    if bytes.count > 8 { bytes[4] = bytes[4] == "A" ? "B" : "A" }
    tampered.ciphertext = String(bytes)
    check((try? DYIMCrypto.open(tampered, room: room, secret: secret)) == nil, "被篡改的密文必须解不开")
} else {
    check(false, "seal 不该在合法输入上失败")
}

// 6) 口令太短：明确拒绝
check((try? DYIMCrypto.seal("hi", chatID: "c", sender: "s", room: room, secret: "123")) == nil,
      "口令少于 6 位应被拒绝")

print(failures == 0 ? "PASS im crypto: 往返/密文不含明文/错口令/错房间/篡改/短口令" : "CRYPTO FAILED \(failures)")
exit(failures == 0 ? 0 : 1)
'''


def main() -> int:
    if not CRYPTO.exists():
        print("缺 neox/IM/DYIMCrypto.swift")
        return 2
    with tempfile.TemporaryDirectory() as tmp:
        tmp_path = Path(tmp)
        harness = tmp_path / "main.swift"
        harness.write_text(HARNESS)
        binary = tmp_path / "crypto-tests"
        build = subprocess.run(["swiftc", str(MODELS), str(CRYPTO), str(harness), "-o", str(binary)],
                               capture_output=True, text=True, timeout=300)
        if build.returncode != 0:
            errors = [line for line in build.stderr.splitlines() if "error:" in line]
            print("编译失败：\n  " + "\n  ".join(errors[:6] or [build.stderr[-400:]]))
            return 1
        run = subprocess.run([str(binary)], capture_output=True, text=True, timeout=120)
        print((run.stdout + run.stderr).strip())
        return run.returncode


if __name__ == "__main__":
    sys.exit(main())
