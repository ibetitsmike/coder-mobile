import Testing
@testable import CoderApp

@Suite("A preview at full size and the chat on screen")
struct FullPreviewPlaceTests {
    @Test(arguments: [
        ("a", true, "b", false, true),
        ("a", true, nil, false, true),
        // The chat that opens has its own preview.
        ("a", false, "b", true, true),
        (nil, false, "b", true, true),
        // Git or the terminal stays at full size.
        ("a", false, "b", false, false),
        ("a", false, "a", true, false),
        ("a", true, "a", false, false),
    ] as [(String?, Bool, String?, Bool, Bool)])
    func anotherChatEndsIt(from: String?, wasFull: Bool, to: String?, isFull: Bool, ends: Bool) {
        #expect(FullPreviewPlace(chatID: from, isFull: wasFull).mustEnd(before: .init(chatID: to, isFull: isFull)) == ends)
    }
}
