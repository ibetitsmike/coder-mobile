import Testing
@testable import ConversationFeature

/// The picker's "Recent" models (DECISIONS D89-2): newest first, each once,
/// at most three, kept per user.
struct RecentModelsTests {
    @Test func newestFirstWithoutDuplicatesAndCapped() {
        let storage = DraftStorage.inMemory()
        for id in ["a", "b", "c", "a", "d"] {
            RecentModels.record(id, in: storage, userID: "u1")
        }
        #expect(RecentModels.read(storage, userID: "u1") == ["d", "a", "c"])
    }

    @Test func eachUserHasTheirOwnList() {
        let storage = DraftStorage.inMemory()
        RecentModels.record("a", in: storage, userID: "u1")
        RecentModels.record("b", in: storage, userID: "u2")
        #expect(RecentModels.read(storage, userID: "u1") == ["a"])
        #expect(RecentModels.read(storage, userID: "u2") == ["b"])
    }

    @Test func anEmptyIDIsNotRecorded() {
        let storage = DraftStorage.inMemory()
        RecentModels.record("", in: storage, userID: "u1")
        #expect(RecentModels.read(storage, userID: "u1").isEmpty)
    }
}
