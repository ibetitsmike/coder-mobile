#if DEBUG
import CoderNotifications
import Foundation
import SwiftUI

/// `Debug-NotificationActions` posts a question and a failed build with their
/// buttons. Postgres and Retry build work, the others fail.
@MainActor
enum NotificationActionsHarness {
    nonisolated static let screenIDs = ["Debug-NotificationActions"]

    static func screen(_ id: String) -> AnyView? {
        guard screenIDs.contains(id) else { return nil }
        return AnyView(NotificationActionsHarnessView())
    }
}

private struct NotificationActionsHarnessView: View {
    var body: some View {
        HarnessAgents()
            .onAppear {
                LocalNotifications.shared.routing = .init(
                    activeChatID: { nil },
                    perform: { choice, _ in
                        choice == .option(0) || choice == .retry ? nil : .init(message: String(localized: "Your answer was not sent"), canRepeat: true)
                    }
                )
            }
            .task {
                guard await LocalNotifications.shared.requestAuthorization() else { return }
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
