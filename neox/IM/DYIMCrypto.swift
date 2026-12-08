//
//  DYIMCrypto.swift
//  信封 + 端到端加密（只依赖 Foundation 与 CryptoKit，所以能被单独编译、真跑测试）。
//
//  为什么单独一个文件：加密是最不能「看着像对」的部分 ——
//  它必须能被脚本编出来、跑一遍正向与反向用例（见 scripts/test_im_crypto.py）。
//

import CryptoKit
import Foundation

// MARK: - 信封

// MARK: - 加密

enum DYIMCrypto {
    enum Failure: LocalizedError {
        case badSecret
        case badPayload
        var errorDescription: String? {
            switch self {
            case .badSecret: "房间口令太短（至少 6 位）"
            case .badPayload: "这条消息解不开：口令不一致，或不是发给这个房间的"
            }
        }
    }

    /// 房间口令 → 256 位对称密钥。
    /// 用 HKDF 而不是直接拿口令当 key：口令熵低，必须先拉伸、再按房间加盐，
    /// 这样同一个口令在不同房间里得到的密钥不同（串房间也解不开）。
    static func key(room: String, secret: String) throws -> SymmetricKey {
        guard secret.count >= 6 else { throw Failure.badSecret }
        return HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(secret.utf8)),
                                      salt: Data(room.utf8),
                                      info: Data("neox.im.v1".utf8),
                                      outputByteCount: 32)
    }

    static func seal(_ plaintext: String, chatID: String, sender: String,
                     room: String, secret: String, now: Date = Date()) throws -> DYIMEnvelope {
        let box = try AES.GCM.seal(Data(plaintext.utf8), using: key(room: room, secret: secret))
        return DYIMEnvelope(chatID: chatID,
                            sender: sender,
                            nonce: Data(box.nonce).base64EncodedString(),
                            ciphertext: box.ciphertext.base64EncodedString(),
                            tag: box.tag.base64EncodedString(),
                            sentAtMS: UInt64(now.timeIntervalSince1970 * 1000))
    }

    static func open(_ envelope: DYIMEnvelope, room: String, secret: String) throws -> String {
        guard let nonce = Data(base64Encoded: envelope.nonce),
              let ciphertext = Data(base64Encoded: envelope.ciphertext),
              let tag = Data(base64Encoded: envelope.tag) else {
            throw Failure.badPayload
        }
        guard let plain = try? AES.GCM.open(
            AES.GCM.SealedBox(nonce: try AES.GCM.Nonce(data: nonce), ciphertext: ciphertext, tag: tag),
            using: key(room: room, secret: secret)
        ), let text = String(data: plain, encoding: .utf8) else {
            throw Failure.badPayload
        }
        return text
    }
}

