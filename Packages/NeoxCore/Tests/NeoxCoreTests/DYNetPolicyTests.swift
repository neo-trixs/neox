import Foundation
import Testing
@testable import NeoxCore

@Test func netPolicyWifiDefault() {
    let p = DYNetPolicy.plan(cellular: false, wifiSaver: false, cellSaver: false, streaming: true, limit: 5)
    #expect(p == DYNetPolicy.Plan(lowQuality: false, preload: 5, whole: 5))
}

@Test func netPolicyWifiSaverKeepsOnlyHead() {
    let p = DYNetPolicy.plan(cellular: false, wifiSaver: true, cellSaver: false, streaming: true, limit: 5)
    #expect(p == DYNetPolicy.Plan(lowQuality: false, preload: 5, whole: 0))
}

@Test func netPolicyCellularSaverUsesLowQualityHead() {
    let p = DYNetPolicy.plan(cellular: true, wifiSaver: false, cellSaver: true, streaming: true, limit: 5)
    #expect(p == DYNetPolicy.Plan(lowQuality: true, preload: 1, whole: 0))
}

@Test func netPolicyCellularDefaultUsesSmallWindow() {
    let p = DYNetPolicy.plan(cellular: true, wifiSaver: false, cellSaver: false, streaming: true, limit: 5)
    #expect(p == DYNetPolicy.Plan(lowQuality: false, preload: 2, whole: 2))
}

@Test func netPolicyStreamingOffIgnoresSavers() {
    let p = DYNetPolicy.plan(cellular: true, wifiSaver: true, cellSaver: true, streaming: false, limit: 7)
    #expect(p == DYNetPolicy.Plan(lowQuality: false, preload: 7, whole: 7))
}

@Test func netPolicyClampsLimit() {
    let lo = DYNetPolicy.plan(cellular: false, wifiSaver: false, cellSaver: false, streaming: true, limit: 0)
    let hi = DYNetPolicy.plan(cellular: false, wifiSaver: false, cellSaver: false, streaming: true, limit: 99)
    #expect(lo.preload == 1 && lo.whole == 1)
    #expect(hi.preload == 10 && hi.whole == 10)
}
