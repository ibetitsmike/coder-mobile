#if DEBUG
import ConversationFeature
import SwiftUI

/// A message longer than the room between the top bars and the keyboard,
/// with and without the queued message and attachments, under the
/// queued-for-capacity notice, in both composers, and with the "/" menu
/// open on it.
@MainActor
enum ComposerRoomHarness {
    nonisolated static let screenIDs = [
        "Debug-Composer-Tall", "Debug-Composer-TallBare", "Debug-Composer-TallSlash", "Debug-Composer-TallCapacity",
        "Debug-NewChat-Tall",
    ]

    static let message = (1...14).map { "Step \($0): rerun the provisioner suite and compare" }.joined(separator: "\n")

    static func screen(_ id: String) -> AnyView? {
        switch id {
        case "Debug-NewChat-Tall":
            return AnyView(TallNewChat(model: NewChatHarness.model(prompt: message)))
        case "Debug-Composer-Tall", "Debug-Composer-TallBare", "Debug-Composer-TallSlash", "Debug-Composer-TallCapacity":
            let bare = id == "Debug-Composer-TallBare"
            let capacity = id == "Debug-Composer-TallCapacity"
                ? HarnessCapacityQueue(entitlements: .unlicensed, canManageLicenses: false) : nil
            let model = ConversationHarness.model(queued: !bare && capacity == nil, capacity: capacity)
            return AnyView(HarnessConversation(model: model, composer: { conversation in
                let text = id == "Debug-Composer-TallSlash" ? message + "\n/" : message
                let composer = ConversationHarness.slashComposer(for: conversation, text: text, personalSkills: SlashMenuHarness.skills())
                if !bare {
                    PastedFilesHarness.attachFiles { composer.attach(name: $0, mediaType: $1, size: $2, previewData: $3, textContent: $4, load: $5) }
                }
                Task { composer.requestFocus() }
                return composer
            }))
        default:
            return nil
        }
    }
}

private struct TallNewChat: View {
    @State var model: NewChatModel

    var body: some View {
        HarnessNewChat(model: model)
            .task {
                while model.effectiveOrganization == nil {
                    try? await Task.sleep(for: .milliseconds(20))
                }
                PastedFilesHarness.attachFiles {
                    model.attach(name: $0, mediaType: $1, size: $2, previewData: $3, textContent: $4, load: $5)
                }
                model.requestFocus()
            }
    }
}
#endif
