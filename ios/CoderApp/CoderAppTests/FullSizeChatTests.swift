import Testing
@testable import CoderApp

@Suite("Full size and the chat on screen")
struct FullSizeChatTests {
    @Test(arguments: [
        // A restored window, and the same chat after a workspace over it.
        ("a", [nil, "a", nil, "a"], [false, false, false, false]),
        // A sub-agent, and the way back.
        ("a", ["a", "b", "a"], [false, true, true]),
        // Through a project in between.
        ("a", ["a", nil, "b"], [false, false, true]),
        // A link opened the window instead of its saved chat.
        ("a", [nil, "b"], [false, true]),
        (nil, [nil, "b"], [false, true]),
    ] as [(String?, [String?], [Bool])])
    func anotherChatEndsIt(saved: String?, chats: [String?], ends: [Bool]) {
        var chat = FullSizeChat(id: saved)
        #expect(chats.map { chat.isReplaced(by: $0) } == ends)
    }
}
