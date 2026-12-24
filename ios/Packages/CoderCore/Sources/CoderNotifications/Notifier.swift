import CoderModels
import Foundation

/// A notification for the system to show. One per chat at a time: a newer
/// one replaces the last in Notification Center.
public struct LocalAlert: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case question
        case finishedTurn
        case failedTurn
        case buildFailed
        /// An inbox notification an agent sent the user.
        case agentMessage
    }

    public var identifier: String
    public var kind: Kind
    public var title: String
    public var body: String
    /// The deep link a tap opens (docs/02, Navigation); without one a tap
    /// opens the Agents tab.
    public var link: URL?
    /// The completion sound is on.
    public var playsSound: Bool
    public var action: AlertAction?

    public init(
        identifier: String, kind: Kind, title: String, body: String, link: URL?, playsSound: Bool = false, action: AlertAction? = nil
    ) {
        self.identifier = identifier
        self.kind = kind
        self.title = title
        self.body = body
        self.link = link
        self.playsSound = playsSound
        self.action = action
    }
}

/// What the user can do from the notification, without the app.
public enum AlertAction: Codable, Hashable, Sendable {
    /// Answers the question of one `ask_user_question` call.
    case answer(chatID: String, toolID: String, choices: [String])
    /// Repeats the build that had failed by that time.
    case retryBuild(workspaceID: String, failedAt: Date)
}

/// The open question or plan a turn ended with.
public struct PendingAlert: Hashable, Sendable {
    public var body: String
    public var action: AlertAction?

    public init(body: String, action: AlertAction? = nil) {
        self.body = body
        self.action = action
    }
}

/// `coder-ios://chat/<id>` and `coder-ios://workspace/<id>` (docs/02, Navigation).
public enum AlertLink {
    public static let scheme = "coder-ios"

    public static func chat(_ id: String) -> URL {
        URL(string: "\(scheme)://chat/\(id)")!
    }

    public static func workspace(_ id: String) -> URL {
        URL(string: "\(scheme)://workspace/\(id)")!
    }
}

/// What the notifier remembers for one account between launches.
struct AlertMemory: Codable, Hashable {
    var chats: [String: SeenChat] = [:]
    /// The newest `updated_at` of the last list snapshot, in server time.
    var since: Timestamp?
    var inboxBaselines: [String: Timestamp]?
    var inboxIDs: [String]?

    static let maxChats = 300
}

/// Turns chat list changes into local notifications. It reads the watch stream while the app runs and a list page on
/// each background refresh.
@MainActor
public final class Notifier {
    public struct Dependencies {
        public var settings: @MainActor () -> NotificationSettings
        /// True while the app is active and the chat is open on screen.
        public var isOnScreen: @MainActor (String) -> Bool
        /// Set when the chat's last turn ended with an open question or
        /// plan.
        public var pendingInput: @Sendable (Chat) async -> PendingAlert?
        public var post: @MainActor (LocalAlert) -> Void
        /// Plays the completion sound in the app.
        public var chime: @MainActor () -> Void
        /// True when this account's server pushed the chat alerts at that
        /// time (`PushRegistration.pushes(at:)`). The notifier asks with the
        /// time the turn ended, as push can turn on or off while an alert
        /// waits for its label.
        public var pushActive: @MainActor (Date) -> Bool

        public init(
            settings: @escaping @MainActor () -> NotificationSettings,
            isOnScreen: @escaping @MainActor (String) -> Bool,
            pendingInput: @escaping @Sendable (Chat) async -> PendingAlert?,
            post: @escaping @MainActor (LocalAlert) -> Void,
            chime: @escaping @MainActor () -> Void = {},
            pushActive: @escaping @MainActor (Date) -> Bool = { _ in false }
        ) {
            self.settings = settings
            self.isOnScreen = isOnScreen
            self.pendingInput = pendingInput
            self.post = post
            self.chime = chime
            self.pushActive = pushActive
        }
    }

    /// A turn's alert waits for what the server writes after the status
    /// change: the turn's label and, on a first turn, the generated title.
    private struct LabelWait {
        var chat: Chat
        var outcome: TurnOutcome
        var previousSummary: String?
        var needsLabel: Bool
        var timer: Task<Void, Never>

        var isComplete: Bool {
            !needsLabel && chat.titleSource != .fallback
        }
    }

    private let userID: String
    private let dependencies: Dependencies
    private let defaults: UserDefaults
    private let memoryKey: String
    private let schedule: NotificationSchedule
    /// How long an alert waits for the turn's generated label and title,
    /// which the server writes after the status change
    /// (`chatd.go:2196-2235`).
    private let labelWait: Duration
    /// Watch events come in bursts, so their memory writes wait this long
    /// and go out as one.
    private let saveDelay: Duration
    private var memory: AlertMemory
    public private(set) var revision = 0
    private var stopped = false
    private var pendingSave: Task<Void, Never>?
    private var labelWaits: [String: LabelWait] = [:]
    private var deliveries: [UUID: Task<Void, Never>] = [:]

    /// `scope` is `NotificationSettings.scope` of the account.
    public init(
        userID: String,
        scope: String,
        dependencies: Dependencies,
        defaults: UserDefaults = .standard,
        labelWait: Duration = .seconds(8),
        saveDelay: Duration = .seconds(1.5)
    ) {
        self.userID = userID
        self.dependencies = dependencies
        self.defaults = defaults
        self.labelWait = labelWait
        self.saveDelay = saveDelay
        schedule = NotificationSchedule(scope: scope, defaults: defaults)
        memoryKey = "notifications.\(scope).memory"
        memory = defaults.data(forKey: memoryKey).flatMap { try? JSONDecoder().decode(AlertMemory.self, from: $0) } ?? AlertMemory()
    }

    /// One watch stream event.
    public func receive(_ event: ChatWatchEvent) {
        guard !stopped else { return }
        revision += 1
        let chat = event.chat
        let previous = memory.chats[chat.id]
        var seen = SeenChat(chat)
        if event.kind == .statusChange {
            // The web marks a chat unread on a status change unless it is
            // the open chat (`queries/chats.ts:887-890`).
            seen.hasUnread = !dependencies.isOnScreen(chat.id)
        } else if let previous {
            seen.hasUnread = previous.hasUnread
        }
        memory.chats[chat.id] = seen
        scheduleSave()

        if var wait = labelWaits[chat.id] {
            // Events can carry an older title than one already seen.
            if chat.titleUpdatedAt >= wait.chat.titleUpdatedAt {
                wait.chat.title = chat.title
                wait.chat.titleSource = chat.titleSource
                wait.chat.titleUpdatedAt = chat.titleUpdatedAt
            }
            if let summary = chat.lastTurnSummary, summary != wait.previousSummary {
                wait.chat.lastTurnSummary = summary
                wait.needsLabel = false
            }
            labelWaits[chat.id] = wait
            if wait.isComplete {
                finishLabelWait(chat.id)
                return
            }
        }
        guard event.kind == .statusChange,
              !dependencies.isOnScreen(chat.id),
              let outcome = ChatAlertRules.liveOutcome(previous: previous?.status, chat: chat, userID: userID)
        else { return }
        // A process killed before the delayed write would announce the turn
        // again on its next background refresh.
        save()
        let settings = dependencies.settings()
        // Only the finished turn's own body needs the label.
        let needsLabel = outcome == .finished && settings.finishedTurns
        let alerts = outcome == .finished ? settings.questions || settings.finishedTurns : settings.agentErrors
        let needsTitle = alerts && chat.titleSource == .fallback
        if labelWait > .zero, needsLabel || needsTitle {
            labelWaits[chat.id]?.timer.cancel()
            let wait = labelWait
            let timer = Task { [weak self] in
                try? await Task.sleep(for: wait)
                guard !Task.isCancelled else { return }
                self?.finishLabelWait(chat.id)
            }
            labelWaits[chat.id] = LabelWait(
                chat: chat, outcome: outcome, previousSummary: previous?.lastTurnSummary, needsLabel: needsLabel, timer: timer
            )
        } else {
            deliver(chat, outcome, previousSummary: previous?.lastTurnSummary, live: true)
        }
    }

    private func candidate(_ chat: Chat) -> TurnOutcome? {
        guard let since = memory.since,
              let outcome = ChatAlertRules.snapshotOutcome(previous: memory.chats[chat.id], chat: chat, userID: userID, since: since),
              !dependencies.isOnScreen(chat.id), !dependencies.pushActive(chat.updatedAt.date),
              !schedule.wasPushed(at: chat.updatedAt.date) else { return nil }
        return outcome
    }

    /// Background reads resolve questions before committing the snapshot. A
    /// failed lookup must not consume the turn or turn it into a completion.
    public func questionCandidates(in chats: [Chat]) -> [Chat] {
        guard dependencies.settings().questions else { return [] }
        return chats.filter { candidate($0) == .finished }
    }

    public func receiveSnapshot(
        _ chats: [Chat], announce: Bool, readAt: Timestamp = Timestamp(date: Date()),
        questions: [String: PendingAlert]? = nil, deferred: Set<String> = []
    ) {
        guard !stopped else { return }
        revision += 1
        let since = memory.since
        for chat in chats where !deferred.contains(chat.id) {
            let previous = memory.chats[chat.id]
            if announce, let outcome = candidate(chat) {
                if let questions {
                    present(chat, outcome, previousSummary: previous?.lastTurnSummary, live: false, question: questions[chat.id])
                } else {
                    deliver(chat, outcome, previousSummary: previous?.lastTurnSummary, live: false)
                }
            }
            var seen = SeenChat(chat)
            // A quiet page can be served after a status change the watch
            // has not delivered yet: the watch event still decides the turn.
            if !announce, let previous, previous.status == .running, chat.status != .running {
                seen.status = previous.status
                seen.lastTurnSummary = previous.lastTurnSummary
            }
            memory.chats[chat.id] = seen
        }
        if deferred.isEmpty, let newest = chats.map(\.updatedAt).max() ?? (since == nil ? readAt : nil) {
            memory.since = max(newest, since ?? newest)
        }
        if memory.chats.count > AlertMemory.maxChats {
            let kept = Set(chats.map(\.id))
            memory.chats = memory.chats.filter { kept.contains($0.key) }
        }
        save()
    }

    private static let autobuildFailureTemplate = "381df2a9-c0c0-4749-420f-80a9280c66f9"

    /// The inbox templates for a failed workspace build
    /// (`coderd/notifications/events.go:14-19`). The autobuild one goes to
    /// the workspace owner, the manual one to template admins
    /// (`provisionerdserver.go:1546-1594`).
    public static let buildFailureTemplates = [
        autobuildFailureTemplate,
        "2faeee0f-26cb-4e96-821c-85ccb9f71513",
    ]

    /// `TemplateCustomNotification` (`coderd/notifications/events.go:54`),
    /// from `POST /api/v2/notifications/custom` (`coderd/notifications.go:356`).
    /// Agents on deployments with notification support send it through the
    /// `notify_user` tool. It follows the question toggle.
    public static let agentMessageTemplate = "39b1e189-c857-4b0c-877a-511144c18516"

    /// The inbox templates the notifier reads.
    public static let inboxTemplates = buildFailureTemplates + [agentMessageTemplate]

    public static func inboxTemplates(for settings: NotificationSettings) -> [String] {
        (settings.buildFailures ? buildFailureTemplates : []) + (settings.questions ? [agentMessageTemplate] : [])
    }

    /// Each filter needs its own quiet first page. The watch and the page
    /// can both see the same ID, including two items with equal timestamps.
    public func receiveInboxPage(_ notifications: [InboxNotification], readAt: Timestamp) {
        guard !stopped else { return }
        var baselines = memory.inboxBaselines ?? [:]
        for template in Self.inboxTemplates(for: dependencies.settings()) {
            let rows = notifications.filter { $0.templateID == template }.sorted { $0.createdAt < $1.createdAt }
            let since = baselines[template]
            for row in rows where remember(row.id) {
                if let since, row.createdAt >= since { postInbox(row) }
            }
            let newest = rows.last?.createdAt ?? since ?? readAt
            baselines[template] = max(since ?? newest, newest)
        }
        memory.inboxBaselines = baselines
        save()
    }

    public func receiveInboxFrame(_ notification: InboxNotification) {
        guard !stopped, remember(notification.id) else { return }
        postInbox(notification)
        save()
    }

    private func remember(_ id: String) -> Bool {
        var ids = memory.inboxIDs ?? []
        guard !ids.contains(id) else { return false }
        ids.append(id)
        memory.inboxIDs = Array(ids.suffix(300))
        return true
    }

    public func settingsChanged(from old: NotificationSettings, to new: NotificationSettings) {
        guard !stopped else { return }
        revision += 1
        if new.questions && !old.questions || new.finishedTurns && !old.finishedTurns || new.buildFailures && !old.buildFailures {
            memory.since = nil
        }
        for template in Self.inboxTemplates(for: old) where !Self.inboxTemplates(for: new).contains(template) {
            memory.inboxBaselines?[template] = nil
        }
        save()
    }

    public func stop() {
        stopped = true
        revision += 1
        for wait in labelWaits.values { wait.timer.cancel() }
        labelWaits.removeAll()
        for task in deliveries.values { task.cancel() }
        flush()
    }

    /// Pages and frames both carry markdown, which the app turns into plain
    /// text: the server's plaintext format keeps inline code backticks.
    private func postInbox(_ notification: InboxNotification) {
        guard notification.readAt == nil else { return }
        let settings = dependencies.settings()
        let kind: LocalAlert.Kind
        let link: URL?
        var action: AlertAction?
        if Self.buildFailureTemplates.contains(notification.templateID) {
            guard settings.buildFailures, let workspaceID = notification.targets.first else { return }
            kind = .buildFailed
            link = AlertLink.workspace(workspaceID)
            // The other template tells admins about someone else's workspace.
            if notification.templateID == Self.autobuildFailureTemplate {
                action = .retryBuild(workspaceID: workspaceID, failedAt: notification.createdAt.date)
            }
        } else if notification.templateID == Self.agentMessageTemplate {
            guard settings.questions else { return }
            kind = .agentMessage
            link = nil
        } else {
            return
        }
        dependencies.post(LocalAlert(
            identifier: "inbox.\(notification.id)",
            kind: kind,
            title: Self.plainText(fromMarkdown: notification.title),
            body: Self.plainText(fromMarkdown: notification.content),
            link: link,
            playsSound: settings.completionSound,
            action: action
        ))
    }

    /// Waits until every notification decided so far has been posted. Label
    /// waits are cut short, as a background task cannot wait for them.
    public func settle() async {
        flush()
        for id in Array(labelWaits.keys) { finishLabelWait(id) }
        while let (_, task) = deliveries.first {
            await task.value
        }
    }

    private func finishLabelWait(_ chatID: String) {
        guard let wait = labelWaits.removeValue(forKey: chatID) else { return }
        wait.timer.cancel()
        deliver(wait.chat, wait.outcome, previousSummary: wait.previousSummary, live: true)
    }

    private func deliver(_ chat: Chat, _ outcome: TurnOutcome, previousSummary: String?, live: Bool) {
        let id = UUID()
        deliveries[id] = Task { [weak self] in
            await self?.post(chat, outcome, previousSummary: previousSummary, live: live)
            self?.deliveries[id] = nil
        }
    }

    private func post(_ chat: Chat, _ outcome: TurnOutcome, previousSummary: String?, live: Bool) async {
        guard !stopped else { return }
        let settings = dependencies.settings()
        if dependencies.pushActive(chat.updatedAt.date) {
            // The server pushes every chat alert, and a finished turn when
            // either toggle is on. Only the chime for a turn it does not
            // push stays local.
            let pushed = settings.finishedTurns || settings.questions
            if live, outcome == .finished, settings.completionSound, !pushed, !dependencies.isOnScreen(chat.id) {
                dependencies.chime()
            }
            return
        }
        let question = outcome == .finished && settings.questions ? await dependencies.pendingInput(chat) : nil
        guard !Task.isCancelled else { return }
        present(chat, outcome, previousSummary: previousSummary, live: live, question: question)
    }

    private func present(_ chat: Chat, _ outcome: TurnOutcome, previousSummary: String?, live: Bool, question: PendingAlert?) {
        guard !stopped, !dependencies.pushActive(chat.updatedAt.date) else { return }
        let settings = dependencies.settings()
        var alert: LocalAlert?
        if settings.questions, let question {
            alert = LocalAlert(
                identifier: Self.identifier(chat), kind: .question, title: chat.title, body: question.body,
                link: AlertLink.chat(chat.id), action: question.action
            )
        } else if outcome == .failed ? settings.agentErrors : settings.finishedTurns {
            alert = LocalAlert(
                identifier: Self.identifier(chat),
                kind: outcome == .failed ? .failedTurn : .finishedTurn,
                title: chat.title,
                body: ChatAlertRules.body(for: outcome, chat: chat, previousSummary: previousSummary),
                link: AlertLink.chat(chat.id)
            )
        }
        guard !dependencies.isOnScreen(chat.id) else { return }
        if var alert {
            alert.playsSound = settings.completionSound
            dependencies.post(alert)
        } else if live, outcome == .finished, settings.completionSound {
            // The web's chime: a finished turn, while the app is open
            // (docs/07 section 9.1). A posted alert carries the sound itself.
            dependencies.chime()
        }
    }

    static func plainText(fromMarkdown source: String) -> String {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: source, options: options)).map { String($0.characters) } ?? source
    }

    private static func identifier(_ chat: Chat) -> String { "chat.\(chat.id)" }

    /// Writes a memory change that is still waiting for its delay.
    public func flush() {
        if pendingSave != nil { save() }
    }

    private func scheduleSave() {
        guard pendingSave == nil else { return }
        let delay = saveDelay
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    private func save() {
        pendingSave?.cancel()
        pendingSave = nil
        if let data = try? JSONEncoder().encode(memory) { defaults.set(data, forKey: memoryKey) }
    }
}
