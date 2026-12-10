// TokenParityTests —— L1 门：Swift 常量必须与真源 design-tokens.json 逐槽位相等。
//
// 两道腿：
//   ① scripts/gen_tokens.py --check ：生成物 == 真源（Python 侧 sha256 对账）
//   ② 本测试                        ：Swift 常量 == 夹具（= 真源字节副本）
// 任一失败即说明出现了第二套值（R-P79：导出 ≠ 接入）。

import Foundation
import Testing
@testable import NtUI

@Suite("Token parity")
struct TokenParityTests {
    nonisolated(unsafe) static let source: [String: Any] = {
        guard
            let url = Bundle.module.url(
                forResource: "design-tokens",
                withExtension: "json",
                subdirectory: "Fixtures"
            ),
            let data = try? Data(contentsOf: url),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            Issue.record("夹具 design-tokens.json 读取失败 —— 先跑 scripts/gen_tokens.py --write")
            return [:]
        }
        return json
    }()

    @Test("schema 版本一致")
    func schema() throws {
        let schema = try #require(Self.source["schema"] as? Int)
        #expect(NtToken.schema == schema)
    }

    @Test("语义色逐槽位一致（亮/暗）")
    func semanticColors() throws {
        let semantic = try #require(Self.source["semantic"] as? [String: [String: String]])
        let light = try #require(semantic["light"])
        let dark = try #require(semantic["dark"])
        let lightByToken = NtTheme.light.colors.byToken
        let darkByToken = NtTheme.dark.colors.byToken

        #expect(lightByToken.count == light.count, "亮色槽位数量与真源不一致")
        #expect(darkByToken.count == dark.count, "暗色槽位数量与真源不一致")

        for (key, hex) in light {
            let value = try #require(lightByToken[key], "亮色缺槽位 \(key)")
            #expect(value.hex == hex.uppercased(), "亮色 \(key) 漂移：\(value.hex) vs \(hex)")
        }
        for (key, hex) in dark {
            let value = try #require(darkByToken[key], "暗色缺槽位 \(key)")
            #expect(value.hex == hex.uppercased(), "暗色 \(key) 漂移：\(value.hex) vs \(hex)")
        }
    }

    @Test("几何槽位一致")
    func geometry() throws {
        let radius = try #require(Self.source["radius_px"] as? [String: Double])
        let space = try #require(Self.source["space_px"] as? [String: Double])
        let g = NtTheme.light.geometry

        #expect(Double(g.radiusFrame) == radius["frame"])
        #expect(Double(g.radiusBubble) == radius["bubble"])
        #expect(Double(g.radiusPanel) == radius["panel"])
        #expect(Double(g.radiusButtonSm) == radius["button_sm"])
        #expect(Double(g.radiusButtonMd) == radius["button_md"])
        #expect(Double(g.radiusButtonLg) == radius["button_lg"])

        #expect(Double(g.space1) == space["s1"])
        #expect(Double(g.space2) == space["s2"])
        #expect(Double(g.space4) == space["s4"])
        #expect(Double(g.space6) == space["s6"])
        #expect(Double(g.space8) == space["s8"])
        #expect(Double(g.space12) == space["s12"])
    }

    @Test("动效槽位一致")
    func motion() throws {
        let motion = try #require(Self.source["motion"] as? [String: Double])
        let m = NtTheme.light.motion
        #expect(m.tapMs == motion["tap_ms"])
        #expect(m.snapMs == motion["snap_ms"])
        #expect(m.panelMs == motion["panel_ms"])
        #expect(m.enterMs == motion["login_enter_ms"])
    }

    @Test("字号阶 9 档逐项一致")
    func typeScale() throws {
        let steps = try #require(Self.source["type_scale"] as? [[String: Any]])
        #expect(steps.count == NtToken.Typography.scale.count)

        for (index, step) in steps.enumerated() {
            let name = try #require(step["name"] as? String)
            let size = try #require(step["size_px"] as? Double)
            let lineHeight = try #require(step["line_height_px"] as? Double)
            let tracking = (step["tracking"] as? Double) ?? 0
            let actual = NtToken.Typography.scale[index]

            #expect(actual.name == name, "第 \(index) 档名字漂移")
            #expect(actual.size == size, "\(name) 字号漂移")
            #expect(actual.lineHeight == lineHeight, "\(name) 行高漂移")
            #expect(abs(actual.trackingEm - tracking) < 1e-9, "\(name) 字距漂移")
        }
    }

    @Test("品牌渐变一致")
    func gradient() throws {
        let gradient = try #require(Self.source["gradient"] as? [String: [String]])
        let nucleus = try #require(gradient["nucleus"])
        #expect(NtTheme.light.nucleusGradient.map(\.hex) == nucleus.map { $0.uppercased() })
    }
}
