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
    /// The call that asks. Nil for a plan.
    public var questionID: String?

    public init(body: String, action: AlertAction? = nil, questionID: String? = nil) {
        self.body = body
        self.action = action
        self.questionID = questionID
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
    /// The question last announced for each chat. An async question stays open over later turns.
    var announcedQuestions: [String: String]?
    /// Running chats whose question or request is known to be open.
    var waitingChats: Set<String>?
    /// The question that alerted in the turn that still runs, for each chat.
    var turnQuestions: [String: String]?
    /// Chats whose last alert is a question that a cleared flag takes away.
    var shownQuestions: Set<String>?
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
        /// Set when the chat has an open question or plan.
        public var pendingInput: @Sendable (Chat) async -> PendingAlert?
        public var post: @MainActor (LocalAlert) -> Void
        /// Plays the completion sound in the app.
        public var chime: @MainActor () -> Void
        /// Whether the alert with this identifier is still in Notification Center.
        public var isShown: @Sendable (String) async -> Bool
        /// Takes the alert with this identifier away.
        public var withdraw: @MainActor (String) -> Void

        public init(
            settings: @escaping @MainActor () -> NotificationSettings,
            isOnScreen: @escaping @MainActor (String) -> Bool,
            pendingInput: @escaping @Sendable (Chat) async -> PendingAlert?,
            post: @escaping @MainActor (LocalAlert) -> Void,
            chime: @escaping @MainActor () -> Void = {},
            isShown: @escaping @Sendable (String) async -> Bool = { _ in false },
            withdraw: @escaping @MainActor (String) -> Void = { _ in }
        ) {
            self.settings = settings
            self.isOnScreen = isOnScreen
            self.pendingInput = pendingInput
            self.post = post
            self.chime = chime
            self.isShown = isShown
            self.withdraw = withdraw
        }
    }

    /// A turn's alert waits for what the server writes after the status
    /// change: the turn's label and, on a first turn, the generated title.
    private struct LabelWait {
        var chat: Chat
        var outcome: TurnOutcome
        var previousDigest: Data?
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
    /// How long an alert waits for the turn's generated label and title,
    /// which the server writes after the status change
    /// (`chatd.go:2196-2235`).
    private let labelWait: Duration
    /// Watch events come in bursts, so their memory writes wait this long
    /// and go out as one.
    private let saveDelay: Duration
    private let questionRetry: Duration
    private let questionPause: Duration
    private var memory: AlertMemory
    public private(set) var revision = 0
    private var stopped = false
    private var pendingSave: Task<Void, Never>?
    private var labelWaits: [String: LabelWait] = [:]
    private var deliveries: [UUID: Task<Void, Never>] = [:]
    private var questionChecks: [String: Task<Void, Never>] = [:]
    /// The newest event of a chat that came while its check or the pause after it still ran.
    private var questionsAgain: [String: Chat] = [:]

    /// `scope` is `NotificationSettings.scope` of the account.
    public init(
        userID: String,
        scope: String,
        dependencies: Dependencies,
        defaults: UserDefaults = .standard,
        labelWait: Duration = .seconds(8),
        saveDelay: Duration = .seconds(1.5),
        questionRetry: Duration = .seconds(5),
        questionPause: Duration = .seconds(30)
    ) {
        self.userID = userID
        self.dependencies = dependencies
        self.defaults = defaults
        self.labelWait = labelWait
        self.saveDelay = saveDelay
        self.questionRetry = questionRetry
        self.questionPause = questionPause
        memoryKey = "notifications.\(scope).memory"
        memory = defaults.data(forKey: memoryKey).flatMap { try? JSONDecoder().decode(AlertMemory.self, from: $0) } ?? AlertMemory()
    }

    /// At a start: earlier versions stored the label of each chat's last turn as text. This rewrites
    /// the record of every account, also of those that are not open.
    public static func removeStoredSummaries(defaults: UserDefaults) {
        let oldKey = Data("\"\(SeenChat.OldKeys.lastTurnSummary.rawValue)\"".utf8)
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("notifications.") && key.hasSuffix(".memory") {
            guard let data = defaults.data(forKey: key), data.range(of: oldKey) != nil else { continue }
            let memory = try? JSONDecoder().decode(AlertMemory.self, from: data)
            defaults.set(memory.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
        }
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
        receiveActivity(chat)

        if var wait = labelWaits[chat.id] {
            // Events can carry an older title than one already seen.
            if chat.titleUpdatedAt >= wait.chat.titleUpdatedAt {
                wait.chat.title = chat.title
                wait.chat.titleSource = chat.titleSource
                wait.chat.titleUpdatedAt = chat.titleUpdatedAt
            }
            if let summary = chat.lastTurnSummary, SeenChat.digest(summary) != wait.previousDigest {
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
                chat: chat, outcome: outcome, previousDigest: previous?.summaryDigest, needsLabel: needsLabel, timer: timer
            )
        } else {
            deliver(chat, outcome, previousDigest: previous?.summaryDigest, live: true)
        }
    }

    /// A chat whose `fork_activity` changed or was just read. The server leaves it out of the other watch events.
    public func receiveActivity(_ chat: Chat) {
        guard !stopped, ChatAlertRules.counts(chat, userID: userID),
              let waitsForAnswer = chat.forkActivity?.waitsForAnswer else { return }
        revision += 1
        if !waitsForAnswer {
            let waitingChanged = memory.waitingChats?.remove(chat.id) != nil
            questionChecks[chat.id]?.cancel()
            questionChecks.removeValue(forKey: chat.id)
            questionsAgain.removeValue(forKey: chat.id)
            let turnQuestionChanged = memory.turnQuestions?.removeValue(forKey: chat.id) != nil
            let shownQuestionChanged = memory.shownQuestions?.remove(chat.id) != nil
            if shownQuestionChanged { dependencies.withdraw(Self.identifier(chat)) }
            if waitingChanged || turnQuestionChanged || shownQuestionChanged { scheduleSave() }
            return
        }
        guard Self.runs(chat.status) else { return }
        let wasWaiting = memory.waitingChats?.contains(chat.id) == true
        memory.waitingChats = (memory.waitingChats ?? []).union([chat.id])
        if !wasWaiting { scheduleSave() }
        if (!wasWaiting || memory.announcedQuestions?[chat.id] != nil) && dependencies.settings().questions && !dependencies.isOnScreen(chat.id) {
            if questionChecks[chat.id] != nil {
                questionsAgain[chat.id] = chat
            } else {
                questionChecks[chat.id] = Task { [weak self] in await self?.checkQuestions(chat) }
            }
        }
    }

    private static func runs(_ status: ChatStatus) -> Bool { status == .running || status == .interrupting }

    private func checkQuestions(_ chat: Chat) async {
        var chat = chat
        while true {
            await checkQuestion(chat)
            guard !Task.isCancelled, !stopped else { return }
            try? await Task.sleep(for: questionPause)
            guard !Task.isCancelled, !stopped else { return }
            guard let next = questionsAgain.removeValue(forKey: chat.id) else { break }
            chat = next
        }
        questionChecks[chat.id] = nil
    }

    private func checkQuestion(_ chat: Chat) async {
        for attempt in 0..<2 {
            if attempt > 0 {
                // The flag can come before the journal.
                try? await Task.sleep(for: questionRetry)
            }
            guard !Task.isCancelled, !stopped else { return }
            let question = await dependencies.pendingInput(chat)
            guard !Task.isCancelled, !stopped else { return }
            if let question, let questionID = question.questionID, questionID != memory.announcedQuestions?[chat.id] {
                alertWhileWorking(chat, question)
                break
            }
        }
    }

    private func alertWhileWorking(_ chat: Chat, _ question: PendingAlert) {
        if let status = memory.chats[chat.id]?.status, !Self.runs(status) { return }
        guard let questionID = question.questionID, dependencies.settings().questions, !dependencies.isOnScreen(chat.id),
              questionID != memory.announcedQuestions?[chat.id] else { return }
        dependencies.post(questionAlert(chat, question))
        memory.shownQuestions = (memory.shownQuestions ?? []).union([chat.id])
        memory.announcedQuestions = memory.announcedQuestions ?? [:]
        memory.announcedQuestions?[chat.id] = questionID
        memory.turnQuestions = memory.turnQuestions ?? [:]
        memory.turnQuestions?[chat.id] = questionID
        save()
    }

    private func questionAlert(_ chat: Chat, _ question: PendingAlert) -> LocalAlert {
        LocalAlert(identifier: Self.identifier(chat), kind: .question, title: chat.title, body: question.body,
                   link: AlertLink.chat(chat.id), playsSound: dependencies.settings().completionSound, action: question.action)
    }

    private func candidate(_ chat: Chat) -> TurnOutcome? {
        guard let since = memory.since,
              let outcome = ChatAlertRules.snapshotOutcome(previous: memory.chats[chat.id], chat: chat, userID: userID, since: since),
              !dependencies.isOnScreen(chat.id) else { return nil }
        return outcome
    }

    /// Background reads resolve questions before committing the snapshot. A
    /// failed lookup must not consume the turn or turn it into a completion.
    public func questionCandidates(in chats: [Chat]) -> [Chat] {
        guard dependencies.settings().questions else { return [] }
        return chats.filter { candidate($0) == .finished }
    }

    public func runningQuestionCandidates(in chats: [Chat]) -> [Chat] {
        guard dependencies.settings().questions else { return [] }
        let candidates = chats.filter {
            ChatAlertRules.counts($0, userID: userID) && Self.runs($0.status) && $0.forkActivity?.waitsForAnswer == true
                && !dependencies.isOnScreen($0.id)
        }
        return candidates.filter { memory.turnQuestions?[$0.id] == nil } + candidates.filter { memory.turnQuestions?[$0.id] != nil }
    }

    public func receiveSnapshot(
        _ chats: [Chat], announce: Bool, readAt: Timestamp = Timestamp(date: Date()),
        questions: [String: PendingAlert]? = nil, deferred: Set<String> = [], shown: Set<String> = []
    ) {
        guard !stopped else { return }
        revision += 1
        let since = memory.since
        for chat in chats where !deferred.contains(chat.id) {
            let previous = memory.chats[chat.id]
            if announce, chat.forkActivity?.waitsForAnswer == false { receiveActivity(chat) }
            if announce, let outcome = candidate(chat) {
                if let questions {
                    present(chat, outcome, previousDigest: previous?.summaryDigest, live: false, question: questions[chat.id],
                            isShown: shown.contains(chat.id))
                } else {
                    deliver(chat, outcome, previousDigest: previous?.summaryDigest, live: false)
                }
            }
            var seen = SeenChat(chat)
            // A quiet page can be served after a status change the watch
            // has not delivered yet: the watch event still decides the turn.
            if !announce, let previous, previous.status == .running, chat.status != .running {
                seen.status = previous.status
                seen.summaryDigest = previous.summaryDigest
            }
            memory.chats[chat.id] = seen
            if announce, Self.runs(chat.status), chat.forkActivity?.waitsForAnswer == true,
               let question = questions?[chat.id], question.questionID != nil {
                alertWhileWorking(chat, question)
            }
        }
        for chat in chats where !announce && !deferred.contains(chat.id) { receiveActivity(chat) }
        if deferred.isEmpty, let newest = chats.map(\.updatedAt).max() ?? (since == nil ? readAt : nil) {
            memory.since = max(newest, since ?? newest)
        }
        if memory.chats.count > AlertMemory.maxChats {
            let kept = Set(chats.map(\.id))
            memory.chats = memory.chats.filter { kept.contains($0.key) }
            memory.announcedQuestions = memory.announcedQuestions?.filter { kept.contains($0.key) }
            memory.waitingChats = memory.waitingChats?.filter { kept.contains($0) }
            memory.shownQuestions = memory.shownQuestions?.filter { kept.contains($0) }
            memory.turnQuestions = memory.turnQuestions?.filter { kept.contains($0.key) }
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
        for task in questionChecks.values { task.cancel() }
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
        deliver(wait.chat, wait.outcome, previousDigest: wait.previousDigest, live: true)
    }

    private func deliver(_ chat: Chat, _ outcome: TurnOutcome, previousDigest: Data?, live: Bool) {
        let id = UUID()
        deliveries[id] = Task { [weak self] in
            await self?.post(chat, outcome, previousDigest: previousDigest, live: live)
            self?.deliveries[id] = nil
        }
    }

    private func post(_ chat: Chat, _ outcome: TurnOutcome, previousDigest: Data?, live: Bool) async {
        guard !stopped else { return }
        let settings = dependencies.settings()
        let question = outcome == .finished && settings.questions ? await dependencies.pendingInput(chat) : nil
        guard !Task.isCancelled else { return }
        var isShown = false
        if memory.turnQuestions?[chat.id] != nil { isShown = await dependencies.isShown(Self.identifier(chat)) }
        guard !Task.isCancelled else { return }
        present(chat, outcome, previousDigest: previousDigest, live: live, question: question, isShown: isShown)
    }

    private func present(_ chat: Chat, _ outcome: TurnOutcome, previousDigest: Data?, live: Bool, question: PendingAlert?, isShown: Bool) {
        guard !stopped else { return }
        let turnQuestion = memory.turnQuestions?[chat.id]
        memory.turnQuestions?.removeValue(forKey: chat.id)
        questionChecks[chat.id]?.cancel()
        questionChecks.removeValue(forKey: chat.id)
        questionsAgain.removeValue(forKey: chat.id)
        let settings = dependencies.settings()
        if outcome == .finished, settings.questions, let turnQuestion, question?.questionID == turnQuestion, isShown {
            save()
            // The question is still there to answer, and its alert says so.
            return
        }
        var question = question
        if let questionID = question?.questionID, questionID == memory.announcedQuestions?[chat.id] {
            question = nil
        }
        var alert: LocalAlert?
        if settings.questions, let question {
            alert = questionAlert(chat, question)
        } else if outcome == .failed ? settings.agentErrors : settings.finishedTurns {
            alert = LocalAlert(
                identifier: Self.identifier(chat),
                kind: outcome == .failed ? .failedTurn : .finishedTurn,
                title: chat.title,
                body: ChatAlertRules.body(for: outcome, chat: chat, previousDigest: previousDigest),
                link: AlertLink.chat(chat.id)
            )
        }
        guard !dependencies.isOnScreen(chat.id) else { return }
        if var alert {
            alert.playsSound = settings.completionSound
            dependencies.post(alert)
            if alert.kind == .question, let questionID = question?.questionID {
                memory.shownQuestions = (memory.shownQuestions ?? []).union([chat.id])
                var announcedQuestions = memory.announcedQuestions ?? [:]
                announcedQuestions[chat.id] = questionID
                memory.announcedQuestions = announcedQuestions
                save()
            } else if memory.shownQuestions?.remove(chat.id) != nil {
                save()
            }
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
