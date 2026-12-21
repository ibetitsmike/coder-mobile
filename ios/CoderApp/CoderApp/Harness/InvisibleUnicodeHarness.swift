#if DEBUG
import ConversationFeature
import SwiftUI

/// A pasted prompt with three hidden characters, in the open chat's
/// composer and the new chat prompt (`AgentChatInput.tsx:1136-1146`).
@MainActor
enum InvisibleUnicodeHarness {
    nonisolated static let screenIDs = ["Debug-Composer-InvisibleUnicode", "Debug-NewChat-InvisibleUnicode"]

    static let prompt = "Update the release notes\u{200B}\u{2060} and merge the branch\u{200B}."

    static func screen(_ id: String) -> AnyView? {
        switch id {
        case "Debug-Composer-InvisibleUnicode":
            return AnyView(HarnessConversation(composer: {
                let composer = ConversationHarness.composer(for: $0)
                composer.text = prompt
                composer.requestCaret(at: prompt.count)
                return composer
            }))
        case "Debug-NewChat-InvisibleUnicode":
            return AnyView(HarnessNewChat(prompt: prompt))
        default:
            return nil
        }
    }
}
#endif
