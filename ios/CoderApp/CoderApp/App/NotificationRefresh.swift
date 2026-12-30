import AgentsFeature
import CoderAPI
import CoderAuth
import CoderModels
import CoderNotifications
import ConversationFeature
import Foundation

extension SavedAccount {
    var notificationScope: String { NotificationSettings.scope(deployment: deployment.rawValue, userID: userID) }
}

/// One OS request covers the earliest eligible account. Claiming before
/// network I/O lets a slow deployment neither duplicate nor starve a pass.
@MainActor
final class NotificationRefresh {
    static var chatList: APIRequest<[Chat]> {
        API.getChats(limit: 50, offset: 0, q: AgentsListModel.defaultParams.queryString)
    }

    struct Plan: Equatable {
        let settings: NotificationSettings
        let chats: Bool
        let templates: [String]

        @MainActor init?(_ settings: NotificationSettings, canUseAgents: Bool) {
            self.settings = settings
            chats = canUseAgents && settings.notifiesAboutChats
            templates = Notifier.inboxTemplates(for: settings)
            if !chats && templates.isEmpty { return nil }
        }
    }

    private let defaults: UserDefaults
    private let authorized: @MainActor () async -> Bool
    private let post: @MainActor (LocalAlert, String) -> Void
    private let isShown: @Sendable (String, String) async -> Bool
    private let withdraw: @MainActor (String, String) -> Void
    private var running: [String: Task<Bool, Never>] = [:]

    init(
        defaults: UserDefaults = .standard,
        authorized: @escaping @MainActor () async -> Bool,
        post: @escaping @MainActor (LocalAlert, String) -> Void,
        isShown: @escaping @Sendable (String, String) async -> Bool,
        withdraw: @escaping @MainActor (String, String) -> Void
    ) {
        self.defaults = defaults
        self.authorized = authorized
        self.post = post
        self.isShown = isShown
        self.withdraw = withdraw
    }

    private func visible(_ account: SavedAccount, in app: AppModel) -> SignedInSession? {
        guard let session = app.accountSession, session.account.notificationScope == account.notificationScope else { return nil }
        return session
    }

    private func plan(for account: SavedAccount, in app: AppModel) -> Plan? {
        guard !account.signedOut, !app.removingAccounts.contains(account.deployment) else { return nil }
        let session = visible(account, in: app)
        return Plan(
            NotificationSettings.load(from: defaults, scope: account.notificationScope),
            canUseAgents: session?.canUseAgents != false
        )
    }

    private func plans(in app: AppModel, now: Date) -> [(account: SavedAccount, plan: Plan, due: Date)] {
        app.auth.accounts.accounts.compactMap { account in
            guard let plan = plan(for: account, in: app) else { return nil }
            let schedule = NotificationSchedule(scope: account.notificationScope, defaults: defaults)
            return (account, plan, schedule.due(for: plan.settings.interval, now: now))
        }.sorted { $0.2 < $1.2 }
    }

    func next(in app: AppModel, now: Date = .now) async -> Date? {
        guard await authorized() else { return nil }
        return plans(in: app, now: now).first?.due
    }

    func cancel(_ account: SavedAccount) {
        running[account.notificationScope]?.cancel()
    }

    func run(in app: AppModel, now: Date = .now, claimed: @MainActor () -> Void = {}) async -> Bool {
        guard await authorized(), !Task.isCancelled else { return false }
        var tasks: [Task<Bool, Never>] = []
        for (account, plan, due) in plans(in: app, now: now) where due <= now {
            let scope = account.notificationScope
            let schedule = NotificationSchedule(scope: scope, defaults: defaults)
            guard running[scope] == nil, schedule.claim(plan.settings.interval, now: now) else { continue }
            let work = Task {
                defer { running[scope] = nil }
                return await check(account, plan, schedule, in: app, now: now)
            }
            running[scope] = work
            tasks.append(work)
            if tasks.count == 4 { break }
        }
        claimed()
        return await withTaskCancellationHandler {
            var success = true
            for task in tasks {
                if await !task.value { success = false }
            }
            return success && !Task.isCancelled
        } onCancel: { [tasks] in
            for task in tasks { task.cancel() }
        }
    }

    private func check(_ account: SavedAccount, _ plan: Plan, _ schedule: NotificationSchedule, in app: AppModel, now: Date) async -> Bool {
        guard !Task.isCancelled, self.plan(for: account, in: app) == plan,
              let credentials = app.notificationCredentials(account) else { return false }
        let session = visible(account, in: app)
        let scope = account.notificationScope
        let id = schedule.deliveryID()
        let isShown = self.isShown
        let withdraw = self.withdraw
        let notifier = session?.notifier ?? Notifier(userID: account.userID, scope: scope, dependencies: .init(
            settings: { plan.settings }, isOnScreen: { _ in false }, pendingInput: { _ in nil },
            post: { [post] in post($0, id) },
            isShown: { identifier in await isShown(identifier, id) },
            withdraw: { identifier in withdraw(identifier, id) }
        ), defaults: defaults)
        let revision = notifier.revision
        let transport = RefreshTransport(base: app.auth.apiClient(for: credentials).transport)
        let client = APIClient(baseURL: account.deployment.baseURL, credentials: credentials, transport: transport)
        func valid() -> Bool {
            !Task.isCancelled && schedule.identifier == id && app.auth.sessions.session(for: account.deployment) === credentials
                && visible(account, in: app) === session && self.plan(for: account, in: app) == plan
                && app.auth.accounts.account(for: account.deployment).map { !$0.signedOut && $0.notificationScope == scope } == true
        }
        let readAt = Timestamp(date: now)
        var chats: [Chat]?
        var inbox: [InboxNotification]?
        var questions: [String: PendingAlert] = [:]
        var deferred: Set<String> = []
        var shown: Set<String> = []
        if plan.chats {
            chats = try? await client.send(Self.chatList)
        }
        if valid(), !plan.templates.isEmpty {
            inbox = try? await client.send(API.getInboxNotifications(templates: plan.templates, readStatus: "unread")).notifications
        }
        if let chats, valid(), notifier.revision == revision {
            let candidates = notifier.questionCandidates(in: chats)
            let running = notifier.runningQuestionCandidates(in: chats)
            deferred = Set(candidates.map(\.id))
            let finished = candidates.prefix(3)
            let reads = Array(finished) + Array(running.prefix(3 - finished.count))
            for chat in reads {
                guard valid(), notifier.revision == revision else { break }
                // Unlike conversation history, never fill a partial turn with older pages.
                guard let page = try? await client.send(API.getChatMessages(chatID: chat.id, limit: 50)) else { continue }
                do {
                    let input = try await ConversationService.live(client: client, chatID: chat.id).pendingInput(in: page)
                    questions[chat.id] = PendingAlert(input, chatID: chat.id)
                } catch { continue }
                deferred.remove(chat.id)
            }
            for chat in candidates where await isShown("chat.\(chat.id)", id) {
                shown.insert(chat.id)
            }
        }
        if let retry = await transport.retry, schedule.identifier == id { schedule.deferUntil(retry) }
        guard await authorized(), valid() else { return false }
        if let chats, notifier.revision == revision {
            notifier.receiveSnapshot(chats, announce: true, readAt: readAt, questions: questions, deferred: deferred, shown: shown)
        }
        if let inbox { notifier.receiveInboxPage(inbox, readAt: readAt) }
        return (!plan.chats || chats != nil) && (plan.templates.isEmpty || inbox != nil) && deferred.isEmpty
    }
}

/// Observe Retry-After before APIClient converts HTTP errors to APIError.
private actor RefreshTransport: HTTPTransport {
    let base: any HTTPTransport
    private(set) var retry: Date?

    init(base: any HTTPTransport) { self.base = base }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        guard retry == nil else { throw CancellationError() }
        var request = request
        request.timeoutInterval = 8
        let (data, response) = try await base.send(request)
        if response.statusCode >= 400, let value = response.value(forHTTPHeaderField: "Retry-After") {
            if let seconds = Int(value), seconds >= 0 {
                retry = Date(timeIntervalSinceNow: TimeInterval(seconds))
            } else {
                let format = DateFormatter()
                format.locale = Locale(identifier: "en_US_POSIX")
                format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
                retry = format.date(from: value)
            }
        }
        return (data, response)
    }
}
