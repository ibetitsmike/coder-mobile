import CoderAPI
import CoderModels
import CoderNotifications
import ConversationFeature
import UserNotifications
import WorkspacesFeature

extension PendingAlert {
    /// A notification shows ten buttons, and Reply is one of them. With more
    /// choices it has none, as the ones left out would go unseen.
    private static let maxChoices = 9

    init?(_ input: PendingInput?, chatID: String) {
        switch input {
        case .question(let asked):
            let choices = asked.single?.options.map(\.label).filter { !$0.isEmpty }
            self.init(
                body: asked.text.isEmpty ? String(localized: "notifications.question.fallback") : asked.text,
                action: choices.flatMap { $0.count > Self.maxChoices ? nil : .answer(chatID: chatID, toolID: asked.toolID, choices: $0) },
                questionID: asked.toolID
            )
        case .plan: self.init(body: String(localized: "notifications.plan.ready"))
        case .workspace: self.init(body: String(localized: "notifications.workspace.asked"))
        case nil: return nil
        }
    }
}

/// The buttons on a question's and a failed build's notification. They work
/// without opening the app, on an unlocked device.
@MainActor
enum NotificationActions {
    enum Choice: Equatable {
        case option(Int)
        case reply(String)
        case retry
    }

    enum Failure: Error {
        case failed
        /// The question was answered, or the workspace moved on.
        case outdated
    }

    struct FailureNote: Equatable {
        var message: String
        var canRepeat: Bool
    }

    nonisolated fileprivate static let optionPrefix = "option."
    nonisolated fileprivate static let replyID = "reply"
    nonisolated fileprivate static let retryID = "retry"
    private static let actionKey = "action"
    /// The system gives a background action about 30 seconds.
    private static let timeout: Duration = .seconds(20)

    static func set(_ action: AlertAction?, on content: UNMutableNotificationContent) {
        content.userInfo[actionKey] = action.flatMap { try? JSONEncoder().encode($0) }
        content.categoryIdentifier = switch action {
        case .answer(_, let toolID, _): "question.\(toolID)"
        case .retryBuild: "build-failed"
        case nil: ""
        }
    }

    static func action(of content: UNNotificationContent) -> AlertAction? {
        (content.userInfo[actionKey] as? Data).flatMap { try? JSONDecoder().decode(AlertAction.self, from: $0) }
    }

    /// Each question has a category of its own, as its choices are the
    /// buttons' titles.
    static func category(for content: UNNotificationContent) -> UNNotificationCategory? {
        let actions: [UNNotificationAction]
        switch action(of: content) {
        case .answer(_, _, let choices):
            actions = choices.enumerated().map { index, label in
                UNNotificationAction(identifier: optionPrefix + String(index), title: label, options: .authenticationRequired)
            } + [UNTextInputNotificationAction(
                identifier: replyID, title: String(localized: "Reply"), options: .authenticationRequired,
                textInputButtonTitle: String(localized: "Send"), textInputPlaceholder: ""
            )]
        case .retryBuild:
            actions = [UNNotificationAction(identifier: retryID, title: String(localized: "Retry build"), options: .authenticationRequired)]
        case nil: return nil
        }
        return UNNotificationCategory(identifier: content.categoryIdentifier, actions: actions, intentIdentifiers: [])
    }

    /// Nil when it worked, or when the account is gone and its
    /// notifications with it.
    static func perform(_ choice: Choice, content: UNNotificationContent, in app: AppModel) async -> FailureNote? {
        guard let action = action(of: content), let accountID = content.userInfo[LocalNotifications.accountKey] as? String,
              let (account, credentials) = app.notificationAccount(accountID) else { return nil }
        do {
            guard !app.requireBiometry else { throw Failure.failed }
            let client = app.auth.apiClient(for: credentials)
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { try await send(choice, action, client: client, userID: account.userID) }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    throw Failure.failed
                }
                try await group.next()
                group.cancelAll()
            }
            return nil
        } catch {
            guard app.notificationAccount(accountID) != nil else { return nil }
            let outdated = if case Failure.outdated = error { true } else { false }
            let message = switch action {
            case .answer: outdated ? String(localized: "This question is no longer open") : String(localized: "Your answer was not sent")
            case .retryBuild: outdated ? String(localized: "This build can no longer be retried") : String(localized: "The build was not retried")
            }
            return FailureNote(message: message, canRepeat: !outdated)
        }
    }

    nonisolated private static func send(_ choice: Choice, _ action: AlertAction, client: APIClient, userID: String) async throws {
        switch (action, choice) {
        case (.answer(let chatID, let toolID, let choices), .option), (.answer(let chatID, let toolID, let choices), .reply):
            let answer: QuestionAnswer
            switch choice {
            case .option(let index) where choices.indices.contains(index): answer = .option(label: choices[index], index: index)
            case .reply(let text): answer = .other(text: text)
            default: throw Failure.failed
            }
            guard answer.isValid else { throw Failure.failed }
            let chat = try await client.send(API.getChat(chatID: chatID))
            guard chat.ownerID == userID, !chat.archived,
                  case .question(let asked)? = try await ConversationService.live(client: client, chatID: chatID).fetchPendingInput(),
                  asked.toolID == toolID, let question = asked.single else { throw Failure.outdated }
            _ = try await client.send(API.createChatMessage(chatID: chatID, request: CreateChatMessageRequest(
                content: [.text(answerMessage(formatAnswerMessage([question], [answer]), toolID: toolID, isAsync: asked.isAsync))],
                modelConfigID: chat.lastModelConfigID.isEmpty ? nil : chat.lastModelConfigID,
                mcpServerIDs: chat.mcpServerIDs, reasoningEffort: chat.lastReasoningEffort
            )))
        case (.retryBuild(let workspaceID, let failedAt), .retry):
            let workspace = try await client.send(API.getWorkspace(workspaceID: workspaceID))
            let build = workspace.latestBuild
            guard workspace.ownerID == userID, build.createdAt.date <= failedAt,
                  WorkspaceAbilities(workspace, canDebug: false, isOwner: false).actions.contains(.retry) else { throw Failure.outdated }
            let request = switch build.transition {
            case .start: API.startWorkspace(workspaceID: workspaceID, templateVersionID: build.templateVersionID)
            case .stop: API.stopWorkspace(workspaceID: workspaceID)
            // Only a workspace page asks before it deletes.
            case .delete, .unknown: throw Failure.outdated
            }
            _ = try await client.send(request)
        default: throw Failure.failed
        }
    }
}

extension NotificationActions.Choice {
    /// Nil for a plain tap, which opens the app.
    nonisolated init?(_ response: UNNotificationResponse) {
        let id = response.actionIdentifier
        if let reply = response as? UNTextInputNotificationResponse {
            self = .reply(reply.userText)
        } else if id == NotificationActions.retryID {
            self = .retry
        } else if id.hasPrefix(NotificationActions.optionPrefix), let index = Int(id.dropFirst(NotificationActions.optionPrefix.count)) {
            self = .option(index)
        } else {
            return nil
        }
    }
}
