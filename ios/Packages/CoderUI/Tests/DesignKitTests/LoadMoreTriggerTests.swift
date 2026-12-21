import Testing
@testable import DesignKit

@Suite("Load more trigger")
struct LoadMoreTriggerTests {
    @Test func appearingLoadsOnceWhenThereIsANextPage() {
        var trigger = LoadMoreTrigger()
        let withNextPage = trigger.appear(hasNextPage: true, isFetching: false)
        let withoutNextPage = trigger.appear(hasNextPage: false, isFetching: false)
        let whileFetching = trigger.appear(hasNextPage: true, isFetching: true)
        #expect(withNextPage)
        #expect(!withoutNextPage)
        #expect(!whileFetching)
    }

    /// A page that adds no visible rows leaves the row on screen, so it
    /// never appears again (ANWybvFpfhWt76kBYsqXZPk).
    @Test func aPageThatLeavesTheRowVisibleLoadsOncePerFetchEnd() {
        var trigger = LoadMoreTrigger()
        _ = trigger.appear(hasNextPage: true, isFetching: false)
        var loads = 0
        for _ in 0..<3 {
            if trigger.fetchChanged(wasFetching: false, isFetching: true, failed: false, hasNextPage: true) { loads += 1 }
            if trigger.fetchChanged(wasFetching: true, isFetching: false, failed: false, hasNextPage: true) { loads += 1 }
        }
        #expect(loads == 3)
    }

    @Test func nothingLoadsAfterTheLastPage() {
        var trigger = LoadMoreTrigger()
        _ = trigger.appear(hasNextPage: true, isFetching: false)
        #expect(!trigger.fetchChanged(wasFetching: true, isFetching: false, failed: false, hasNextPage: false))
    }

    @Test func aFailedPageWaitsForTheRowToAppearAgain() {
        var trigger = LoadMoreTrigger()
        _ = trigger.appear(hasNextPage: true, isFetching: false)
        #expect(!trigger.fetchChanged(wasFetching: true, isFetching: false, failed: true, hasNextPage: true))
        trigger.disappear()
        let reappeared = trigger.appear(hasNextPage: true, isFetching: false)
        #expect(reappeared)
    }

    @Test func aRowOutOfViewDoesNotLoad() {
        var trigger = LoadMoreTrigger()
        _ = trigger.appear(hasNextPage: true, isFetching: false)
        trigger.disappear()
        #expect(!trigger.fetchChanged(wasFetching: true, isFetching: false, failed: false, hasNextPage: true))
    }
}
