import Testing
@testable import NeoxCore

@Test func noticeBadgePrefersServerAllGroup() {
    let groups = [(group: 700, count: 7), (group: 2, count: 3)]
    #expect(DYNoticeBadge.total(from: groups, allGroup: 700) == 7)
}

@Test func noticeBadgeSumsGroupsWhenNoAllGroup() {
    let groups = [(group: 2, count: 3), (group: 3, count: 4), (group: 401, count: 1)]
    #expect(DYNoticeBadge.total(from: groups, allGroup: 700) == 8)
}

@Test func noticeBadgeEmptyIsZero() {
    #expect(DYNoticeBadge.total(from: [], allGroup: 700) == 0)
}
