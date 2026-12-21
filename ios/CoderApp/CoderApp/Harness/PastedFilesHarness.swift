#if DEBUG
import ConversationFeature
import DesignKit
import SwiftUI
import UniformTypeIdentifiers

/// A text file and a pasted image in both composers, and each composer's
/// drop ring (`AttachmentPreview.tsx:131-189`, `AgentChatInput.tsx:1029`).
@MainActor
enum PastedFilesHarness {
    nonisolated static let screenIDs = [
        "Debug-Composer-PastedText", "Debug-NewChat-PastedText",
        "Debug-Composer-DropTarget", "Debug-NewChat-DropTarget", "Debug-NewChat-Cover",
        "Debug-Composer-PastedHEIC",
        // Enough chips that the row scrolls sideways.
        "Debug-Composer-ManyFiles", "Debug-NewChat-ManyFiles",
    ]

    static let log = (1...20).map { "=== RUN   TestProvisionerJob_Timeout/attempt_\($0)" }.joined(separator: "\n")

    static func screen(_ id: String) -> AnyView? {
        switch id {
        case "Debug-Composer-PastedText", "Debug-Composer-DropTarget", "Debug-Composer-ManyFiles":
            let dropTarget = id == "Debug-Composer-DropTarget"
            let copies = id == "Debug-Composer-ManyFiles" ? 4 : 1
            return AnyView(HarnessConversation(composer: {
                let composer = ConversationHarness.composer(for: $0)
                if dropTarget {
                    composer.isFileDropTargeted = true
                } else {
                    for _ in 0..<copies {
                        attachFiles { composer.attach(name: $0, mediaType: $1, size: $2, previewData: $3, textContent: $4, load: $5) }
                    }
                }
                return composer
            }))
        case "Debug-NewChat-PastedText", "Debug-NewChat-DropTarget", "Debug-NewChat-ManyFiles":
            let model = NewChatHarness.model(prompt: "Find the race in these runs.")
            return AnyView(PastedFilesNewChat(
                model: model, dropTarget: id == "Debug-NewChat-DropTarget", copies: id == "Debug-NewChat-ManyFiles" ? 4 : 1
            ))
        case "Debug-NewChat-Cover":
            return AnyView(NewChatCover())
        case "Debug-Composer-PastedHEIC":
            // A HEIC image alone on the clipboard, pasted into the focused
            // composer through its own paste action.
            UIPasteboard.general.setData(PasteboardSeed.fixtureHEIC, forPasteboardType: UTType.heic.identifier)
            return AnyView(HarnessConversation(composer: { conversation in
                let composer = ConversationHarness.composer(for: conversation)
                Task {
                    composer.requestFocus()
                    try? await Task.sleep(for: .seconds(1.5))
                    UIApplication.shared.sendAction(#selector(UIResponderStandardEditActions.paste(_:)), to: nil, from: nil, for: nil)
                }
                return composer
            }))
        default:
            return nil
        }
    }

    static func attachFiles(
        _ attach: (String, String, Int, Data?, String?, @escaping @Sendable (Int?) async throws -> AttachmentBytes) -> Void
    ) {
        let text = Data(log.utf8)
        attach("test-output.txt", "text/plain", text.count, nil, log) { _ in AttachmentBytes(data: text) }
        let png = PasteboardSeed.fixturePNG
        attach("image.png", "image/png", png.count, png, nil) { _ in AttachmentBytes(data: png) }
    }
}

/// An empty new chat page in a full screen cover, as the app presents it,
/// for pasting into it live.
private struct NewChatCover: View {
    @State private var isPresented = false

    var body: some View {
        CoderColor.surfacePrimary.ignoresSafeArea()
            .onAppear { isPresented = true }
            .fullScreenCover(isPresented: $isPresented) {
                HarnessNewChat(prompt: "")
            }
    }
}

/// The new chat page attaches once its organization settles.
private struct PastedFilesNewChat: View {
    @State var model: NewChatModel
    let dropTarget: Bool
    var copies = 1

    var body: some View {
        HarnessNewChat(model: model)
            .task {
                if dropTarget {
                    model.isFileDropTargeted = true
                    return
                }
                while model.effectiveOrganization == nil {
                    try? await Task.sleep(for: .milliseconds(20))
                }
                for _ in 0..<copies {
                    PastedFilesHarness.attachFiles {
                        model.attach(name: $0, mediaType: $1, size: $2, previewData: $3, textContent: $4, load: $5)
                    }
                }
            }
    }
}
#endif
