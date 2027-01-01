import AgentsFeature
import AppIntents
import CoderModels
import ConversationFeature
import UIKit

/// Siri, Shortcuts and Spotlight. Every intent but Check My Agents needs
/// an unlocked device: they read and create chats with the stored session.
/// With the app lock on they show nothing and start no agent.

/// Starts a chat with the same request as the new chat page.
struct AskCoderIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Coder"
    static let description = IntentDescription("Starts a Coder chat with your request.")
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Request", requestValueDialog: "What should Coder do?")
    var prompt: String

    @Parameter(title: "Workspace")
    var workspace: WorkspaceEntity?

    @Parameter(title: "Project")
    var project: ProjectEntity?

    @Parameter(title: "Model")
    var model: ModelEntity?

    @Parameter(title: "Open the chat", default: false)
    var opensChat: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Ask Coder \(\.$prompt)") {
            \.$workspace
            \.$project
            \.$model
            \.$opensChat
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<ChatEntity> & ProvidesDialog {
        let session = try SignedInSession.forIntent()
        let choices = QuickChat.Choices(workspaceID: workspace?.id, project: project?.project, modelID: model?.id)
        let chat: Chat
        do {
            chat = try await QuickChat.create(prompt: HiddenCharacters.removed(from: prompt), choices: choices, service: .live(client: session.client), cache: session.cache, storage: session.drafts)
        } catch {
            throw CoderIntentError.failed(error.message)
        }
        if opensChat {
            AppModel.shared.open(.chat(id: chat.id, voiceMode: false))
            try await continueInForeground(alwaysConfirm: false)
        }
        // No closing period: titles often end in their own punctuation.
        return .result(value: ChatEntity(chat), dialog: "Started \u{201C}\(chat.title)\u{201D}")
    }
}

/// The morning summary: the chats that need you, the recent failed and
/// finished ones, and how many are still working. Its result is the same
/// text, so an automation can pass it to Show Notification or Speak Text.
struct CheckMyAgentsIntent: AppIntent {
    static let title: LocalizedStringResource = "Check My Agents"
    static let description = IntentDescription("Tells you which Coder chats need you, which failed or finished since yesterday, and how many are still working.")
    static let supportedModes: IntentModes = .background
    // Read-only, so a morning automation runs on a locked phone. Titles stay
    // off a locked phone or when the app lock is on.
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog & ShowsSnippetView {
        do {
            let digest = try await Self.digest()
            let output = digest.output(deviceLocked: !UIApplication.shared.isProtectedDataAvailable || AppModel.shared.requireBiometry)
            return .result(
                value: output.text,
                dialog: IntentDialog(full: "\(output.text)", supporting: "\(output.supporting)"),
                view: AgentsDigestSnippet(digest: output.showsNames ? digest : nil)
            )
        } catch {
            // Returned, not thrown: a thrown error stops the automation
            // before its Show Notification step.
            return .result(value: error.message, dialog: "\(error.message)", view: AgentsDigestSnippet(digest: nil))
        }
    }

    /// The demo's chats are not the user's, and its session must not reach
    /// a real server.
    @MainActor
    private static func digest() async throws(AgentsDigestFailure) -> AgentsDigest {
        #if DEBUG
        if AgentsDigestHarness.usesFixture { return AgentsDigestHarness.digest() }
        #endif
        if AppModel.shared.currentSession?.isDemo == true { throw .demo }
        guard let session = AppModel.shared.accountSession else { throw .signedOut }
        if session.canUseAgents == false { throw .agentsUnavailable }
        let client = session.client
        do {
            return try await AgentsDigest.fetch(service: .live(client: client)) { chat in
                if chat.forkActivity?.waitsForAnswer == true { return true }
                return try await ConversationService.live(client: client, chatID: chat.id).fetchPendingInput() != nil
            }
        } catch {
            throw AgentsDigestFailure(error, host: session.account.deployment.displayHost)
        }
    }
}

/// The Agents list, from the summary's snippet.
struct OpenCoderIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Coder"
    static let isDiscoverable = false
    static let supportedModes: IntentModes = .foreground(.immediate)

    @MainActor
    func perform() async throws -> some IntentResult {
        AppModel.shared.open(.agents)
        return .result()
    }
}

/// Opens a conversation.
struct OpenChatIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Chat"
    static let description = IntentDescription("Opens a Coder chat.")
    static let supportedModes: IntentModes = .foreground(.immediate)
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Chat")
    var chat: ChatEntity

    init() {}

    init(chat: ChatEntity) {
        self.chat = chat
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Open \(\.$chat)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        _ = try SignedInSession.forIntent(behindLock: true)
        AppModel.shared.open(.chat(id: chat.id, voiceMode: false))
        return .result()
    }
}

/// Voice mode on a chat, or on a new chat whose prompt is dictated.
struct TalkToCoderIntent: AppIntent {
    static let title: LocalizedStringResource = "Talk to Coder"
    static let description = IntentDescription("Opens voice mode on a chat, or dictates a new chat and then opens voice mode.")
    static let supportedModes: IntentModes = .foreground(.immediate)
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Chat")
    var chat: ChatEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Talk to Coder about \(\.$chat)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        _ = try SignedInSession.forIntent(behindLock: true)
        AppModel.shared.open(chat.map { .chat(id: $0.id, voiceMode: true) } ?? .newChat(voiceMode: true))
        return .result()
    }
}

/// Phrases that work in Siri and Spotlight with no setup.
struct CoderShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: AskCoderIntent(),
            phrases: ["Ask \(.applicationName)", "Start a chat in \(.applicationName)"],
            shortTitle: "Ask Coder",
            systemImageName: "square.and.pencil"
        )
        AppShortcut(
            intent: CheckMyAgentsIntent(),
            phrases: ["Check my agents in \(.applicationName)", "Check my \(.applicationName) agents"],
            shortTitle: "Check My Agents",
            systemImageName: "checklist"
        )
        AppShortcut(
            intent: TalkToCoderIntent(),
            phrases: ["Talk to \(.applicationName)", "Start voice mode in \(.applicationName)"],
            shortTitle: "Talk to Coder",
            systemImageName: "waveform"
        )
        AppShortcut(
            intent: OpenChatIntent(),
            phrases: ["Open a chat in \(.applicationName)"],
            shortTitle: "Open Chat",
            systemImageName: "bubble.left"
        )
    }
}
