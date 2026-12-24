#if DEBUG
import CoderAuth
import CoderNotifications
import Foundation
import SwiftUI

/// Where a server push goes, for `xcrun simctl push`: the harness stands in
/// for the signed-in session on `https://coder.example.com`, showing the chat
/// list until a route opens `ConversationHarness.chatID`. `-ChatOpen` starts
/// on that chat. `Debug-NotificationActions` posts a question and a failed
/// build with their buttons. Postgres and Retry build work, the others fail.
@MainActor
enum PushRoutingHarness {
    nonisolated static let screenIDs = ["Debug-PushRouting", "Debug-PushRouting-ChatOpen", "Debug-NotificationActions"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        return AnyView(PushRoutingHarnessView(
            openChatID: id.hasSuffix("-ChatOpen") ? ConversationHarness.chatID : nil, postsAlerts: id == "Debug-NotificationActions"
        ))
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
    private let postsAlerts: Bool

    init(openChatID: String?, postsAlerts: Bool) {
        self.postsAlerts = postsAlerts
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
                },
                perform: { choice, _ in
                    choice == .option(0) || choice == .retry ? nil : .init(message: String(localized: "Your answer was not sent"), canRepeat: true)
                }
            )
        }
        // Real authorization, unlike the settings screens' stub: `simctl
        // push` shows no banner to tap until notifications are allowed.
        .task {
            guard await LocalNotifications.shared.requestAuthorization(), postsAlerts else { return }
            let chatID = ConversationHarness.chatID
            LocalNotifications.shared.post(LocalAlert(
                identifier: "inbox.build", kind: .buildFailed, title: "Workspace autobuild failed", body: "Automatic start of dev failed.",
                link: AlertLink.workspace("dev"), action: .retryBuild(workspaceID: "dev", failedAt: .now)
            ), accountID: "harness")
            LocalNotifications.shared.post(LocalAlert(
                identifier: "chat.\(chatID)", kind: .question, title: "Add storage", body: "Which database should the service use?",
                link: AlertLink.chat(chatID), action: .answer(chatID: chatID, toolID: "question", choices: ["Postgres", "SQLite", "Keep files on disk"])
            ), accountID: "harness")
        }
    }
}
#endif
