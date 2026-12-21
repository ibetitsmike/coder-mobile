#if DEBUG
import CoderAuth
import Foundation
import SwiftUI

/// Where a server push goes, for `xcrun simctl push`: the harness stands in
/// for the signed-in session on `https://coder.example.com`, showing the chat
/// list until a route opens `ConversationHarness.chatID`. `-ChatOpen` starts
/// on that chat.
@MainActor
enum PushRoutingHarness {
    nonisolated static let screenIDs = ["Debug-PushRouting", "Debug-PushRouting-ChatOpen"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        return AnyView(PushRoutingHarnessView(openChatID: id.hasSuffix("-ChatOpen") ? ConversationHarness.chatID : nil))
    }
}

@MainActor
@Observable
private final class PushRoutingHarnessModel {
    var openChatID: String?

    init(openChatID: String?) {
        self.openChatID = openChatID
    }
}

private struct PushRoutingHarnessView: View {
    @State private var model: PushRoutingHarnessModel

    init(openChatID: String?) {
        _model = State(initialValue: PushRoutingHarnessModel(openChatID: openChatID))
    }

    var body: some View {
        Group {
            if model.openChatID == ConversationHarness.chatID {
                HarnessConversation()
            } else {
                HarnessAgents()
            }
        }
        .onAppear {
            let model = model
            LocalNotifications.shared.routing = .init(
                deployment: { DeploymentID(baseURL: URL(string: "https://coder.example.com")!) },
                activeChatID: { model.openChatID },
                open: { route in
                    if case .chat(let id, _) = route { model.openChatID = id } else { model.openChatID = nil }
                }
            )
        }
        // Real authorization, unlike the settings screens' stub: `simctl
        // push` shows no banner to tap until notifications are allowed.
        .task { _ = await LocalNotifications.shared.requestAuthorization() }
    }
}
#endif
