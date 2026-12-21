import Testing
@testable import ConversationFeature

@MainActor
@Suite("Transcript row state store")
struct TranscriptRowStoreTests {
    @Test("A value outlives the views that set it, per key")
    func keepsValuesPerKey() {
        let store = TranscriptRowStore()
        store.slot("message:1/tool:a#card", default: { false }).value = true
        #expect(store.slot("message:1/tool:a#card", default: { false }).value == true)
        #expect(store.slot("message:1/tool:b#card", default: { false }).value == false)
    }
}
