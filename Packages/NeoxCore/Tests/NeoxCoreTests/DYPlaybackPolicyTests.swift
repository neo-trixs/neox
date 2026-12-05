import Foundation
import Testing
@testable import NeoxCore

@Test func resumePolicyIgnoresExplicitUserPause() {
    #expect(DYResumePolicy.shouldResumeAfterBackground(userPaused: true) == false)
    #expect(DYResumePolicy.shouldResumeAfterBackground(userPaused: false) == true)
}

@Test func playbackPauseReasonsAreDistinct() {
    #expect(DDPlaybackPauseReason.inactive != .background)
    #expect(DDPlaybackPauseReason.background != .cover)
    #expect(DDPlaybackPauseReason.inactive == .inactive)
}

@Test func boostTimingHoldIsPositive() {
    #expect(DYBoostTiming.holdSeconds > 0)
}

@Test func launchAnchorIsAvailable() {
    _ = DDLaunch.t0
    #expect(true)
}
