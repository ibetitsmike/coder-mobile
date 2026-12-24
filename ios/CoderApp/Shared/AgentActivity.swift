import ActivityKit
import AppIntents
import Foundation

/// A working chat's Live Activity. The app and the controls extension both
/// compile it.
struct AgentActivityAttributes: ActivityAttributes {
    enum Phase: String, Codable {
        case working, stopping, needsYou, finished, failed

        var isBusy: Bool { self == .working || self == .stopping || self == .needsYou }
    }

    struct ContentState: Codable, Hashable {
        /// Nil with the app lock on, which also hides the host and Stop.
        var title: String?
        var phase: Phase
        /// When the turn began, or ended.
        var since: Date
        /// The app last heard from the server then. iOS suspends the app soon
        /// after it leaves the screen, so a turn can end without it knowing.
        var checkedAt: Date
        var stopFailed = false
    }

    let chatID: String
    /// `SignedInSession.notificationID`.
    let accountID: String
    let host: String
}

/// Stop on a Live Activity. The system performs it in the app, in the
/// background.
struct StopAgentIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Agent"
    static let isDiscoverable = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Chat") var chatID: String
    @Parameter(title: "Account") var accountID: String

    init() {}

    init(chatID: String, accountID: String) {
        self.chatID = chatID
        self.accountID = accountID
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        #if !CODER_WIDGET
        await AgentActivities.shared.stop(chatID: chatID, accountID: accountID, in: .shared)
        #endif
        return .result()
    }
}
