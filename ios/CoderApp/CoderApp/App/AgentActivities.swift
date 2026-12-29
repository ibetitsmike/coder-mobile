import ActivityKit
import CoderAPI
import CoderAuth
import CoderModels
import CoderNotifications
import os
import UIKit

/// Live Activities for the chats that work. iOS starts one only while the app
/// is on screen, and nothing updates it while the app is suspended: there are
/// no pushes (DECISIONS P87).
@MainActor
final class AgentActivities {
    typealias Attributes = AgentActivityAttributes

    /// ActivityKit, which the tests replace.
    struct System {
        struct Item {
            var id: String
            var attributes: Attributes
            var state: Attributes.ContentState
            /// False once it ended and only its last state is still shown.
            var isActive: Bool
        }

        var isEnabled: @MainActor () -> Bool
        var items: @MainActor () -> [Item]
        var start: @MainActor (Attributes, Attributes.ContentState, Date) throws -> String
        var update: @MainActor (String, Attributes.ContentState, Date) async -> Void
        /// Removes it at the date, or at once without one.
        var end: @MainActor (String, Attributes.ContentState, Date?) async -> Void
    }

    struct Account {
        var id: String
        var userID: String
        var host: String
    }

    private struct Entry {
        let activity: String
        let accountID: String
        var state: Attributes.ContentState
        var title: String?
        var titleUpdatedAt: Timestamp?
        var updatedAt: Timestamp?
        var isStopping = false

        /// Events can arrive out of order.
        mutating func takeTitle(_ chat: Chat) {
            if let titleUpdatedAt, chat.titleUpdatedAt < titleUpdatedAt { return }
            title = chat.title
            titleUpdatedAt = chat.titleUpdatedAt
        }
    }

    static let shared = AgentActivities(system: .live)
    /// More would fill the Lock Screen.
    static let limit = 3
    /// How long a state counts as current without another check.
    static let freshness: TimeInterval = 120
    /// How long the last state of a turn that ended in the background stays.
    static let lingering: TimeInterval = 300
    private static let log = Logger(subsystem: "com.coder.ios", category: "AgentActivities")

    private let system: System
    private let isInBackground: @MainActor () -> Bool
    private let isLocked: @MainActor () -> Bool
    private let stopPoll: Duration
    private var entries: [String: Entry] = [:]
    /// ActivityKit's calls are async; one at a time keeps their order.
    private var sending: Task<Void, Never>?

    init(
        system: System,
        isInBackground: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState == .background },
        isLocked: @escaping @MainActor () -> Bool = { AppModel.shared.requireBiometry },
        stopPoll: Duration = .seconds(1)
    ) {
        self.system = system
        self.isInBackground = isInBackground
        self.isLocked = isLocked
        self.stopPoll = stopPoll
        // The ones an earlier launch left.
        for item in system.items() where item.isActive {
            entries[item.attributes.chatID] = Entry(
                activity: item.id, accountID: item.attributes.accountID, state: item.state, title: item.state.title
            )
        }
    }

    var isEmpty: Bool { entries.isEmpty }

    // MARK: Chats

    func receive(_ event: ChatWatchEvent, for account: Account, isOn: Bool) {
        let chat = event.chat
        switch event.kind {
        case .deleted: end(chat.id)
        case .created, .statusChange, .actionRequired: follow(chat, for: account, isOn: isOn)
        case .titleChange:
            guard var entry = entries[chat.id] else { return }
            let shown = entry.title
            entry.takeTitle(chat)
            if entry.title == shown { entries[chat.id] = entry } else { set(entry, chat.id) }
        default: break
        }
    }

    /// Takes in a chat's current state, and starts its activity when it works.
    func follow(_ chat: Chat, for account: Account, isOn: Bool) {
        guard ChatAlertRules.counts(chat, userID: account.userID) else { return end(chat.id) }
        guard let phase = Attributes.Phase(chat.status) else { return }
        guard var entry = entries[chat.id] else {
            if isOn, phase.isBusy { start(chat, phase, for: account) }
            return
        }
        if let updatedAt = entry.updatedAt, chat.updatedAt < updatedAt { return }
        entry.updatedAt = chat.updatedAt
        entry.takeTitle(chat)
        entry.state.checkedAt = .now
        // A read from before the interrupt still says running.
        if !(entry.isStopping && phase == .working) {
            if entry.state.phase != phase { entry.state.stopFailed = false }
            entry.state.phase = phase
        }
        if phase.isBusy {
            set(entry, chat.id)
        } else {
            entry.state.since = .now
            finish(entry, chat.id)
        }
    }

    private func start(_ chat: Chat, _ phase: Attributes.Phase, for account: Account) {
        guard !isInBackground(), system.isEnabled(), system.items().count(where: \.isActive) < Self.limit else { return }
        let state = Attributes.ContentState(
            title: isLocked() ? nil : chat.title, phase: phase, since: min(chat.updatedAt.date, .now), checkedAt: .now
        )
        do {
            let id = try system.start(Attributes(chatID: chat.id, accountID: account.id, host: account.host), state, stale(state))
            entries[chat.id] = Entry(
                activity: id, accountID: account.id, state: state,
                title: chat.title, titleUpdatedAt: chat.titleUpdatedAt, updatedAt: chat.updatedAt
            )
        } catch {
            Self.log.error("Starting a Live Activity failed: \(String(describing: error), privacy: .public)")
        }
    }

    private func stale(_ state: Attributes.ContentState) -> Date { state.checkedAt.addingTimeInterval(Self.freshness) }

    private func set(_ entry: Entry, _ chatID: String) {
        var entry = entry
        entry.state.title = isLocked() ? nil : entry.title
        entries[chatID] = entry
        send { [system, stale] in await system.update(entry.activity, entry.state, stale(entry.state)) }
    }

    /// On screen the app itself shows how the turn ended.
    private func finish(_ entry: Entry, _ chatID: String) {
        var entry = entry
        entry.state.title = isLocked() ? nil : entry.title
        entries[chatID] = nil
        let date = isInBackground() ? Date.now.addingTimeInterval(Self.lingering) : nil
        send { [system] in await system.end(entry.activity, entry.state, date) }
    }

    private func end(_ chatID: String) {
        guard let entry = entries.removeValue(forKey: chatID) else { return }
        send { [system] in await system.end(entry.activity, entry.state, nil) }
    }

    func end(accountID: String) {
        for (chatID, entry) in entries where entry.accountID == accountID { end(chatID) }
        clearEnded { $0.attributes.accountID == accountID }
    }

    /// Back in the app, what ended meanwhile has been seen.
    func clearEnded(where matches: (System.Item) -> Bool = { _ in true }) {
        for item in system.items() where !item.isActive && matches(item) {
            send { [system] in await system.end(item.id, item.state, nil) }
        }
    }

    /// The app lock turned on or off.
    func lockChanged() {
        for (chatID, entry) in entries { set(entry, chatID) }
        // Their titles are on the Lock Screen as well.
        if isLocked() { clearEnded() }
    }

    private func send(_ work: @escaping @MainActor () async -> Void) {
        sending = Task { [sending] in
            await sending?.value
            await work()
        }
    }

    func settle() async { await sending?.value }

    // MARK: Server

    /// Reads every chat that has an activity.
    func refresh(in app: AppModel) async {
        for (chatID, entry) in entries {
            guard !Task.isCancelled else { break }
            guard let (account, credentials) = app.notificationAccount(entry.accountID) else {
                end(chatID)
                continue
            }
            await read(chatID, Account(account, id: entry.accountID), app.auth.apiClient(for: credentials))
        }
        await settle()
    }

    private func read(_ chatID: String, _ account: Account, _ client: APIClient) async {
        do {
            follow(try await client.send(API.getChat(chatID: chatID)), for: account, isOn: false)
        } catch where error.status == 404 {
            end(chatID)
        } catch {}
    }

    /// Holds the time iOS grants after the app leaves the screen, in which the
    /// chat watch still reports a turn's end.
    func watchFromBackground(in app: AppModel) {
        guard !isEmpty else { return }
        let end = SignedInSession.beginBackgroundTask("Working chats")
        Task {
            await refresh(in: app)
            while !isEmpty, isInBackground() { try? await Task.sleep(for: .seconds(1)) }
            await settle()
            end()
        }
    }

    func stop(chatID: String, accountID: String, in app: AppModel) async {
        guard var entry = entries[chatID], entry.accountID == accountID, !entry.isStopping, !isLocked(),
              let (saved, credentials) = app.notificationAccount(accountID) else { return }
        let account = Account(saved, id: accountID)
        let client = app.auth.apiClient(for: credentials)
        entry.isStopping = true
        entry.state.phase = .stopping
        entry.state.stopFailed = false
        set(entry, chatID)
        do {
            let chat = try await client.send(API.getChat(chatID: chatID))
            if ChatAlertRules.counts(chat, userID: account.userID), chat.status == .running {
                follow(try await client.send(API.interruptChat(chatID: chatID)), for: account, isOn: false)
            } else {
                follow(chat, for: account, isOn: false)
            }
            // The server ends the turn a little later.
            for _ in 0..<15 where entries[chatID]?.isStopping == true {
                try await Task.sleep(for: stopPoll)
                await read(chatID, account, client)
            }
        } catch {}
        // Nothing confirmed that the turn ended.
        if var entry = entries[chatID], entry.isStopping {
            entry.isStopping = false
            entry.state.phase = .working
            entry.state.stopFailed = true
            set(entry, chatID)
        }
        await settle()
    }
}

extension AgentActivities.Account {
    init(_ account: SavedAccount, id: String) {
        self.init(id: id, userID: account.userID, host: account.deployment.displayHost)
    }
}

extension AgentActivityAttributes.Phase {
    init?(_ status: ChatStatus) {
        switch status {
        case .running: self = .working
        case .interrupting: self = .stopping
        case .requiresAction: self = .needsYou
        case .waiting, .paused: self = .finished
        case .error: self = .failed
        case .unknown: return nil
        }
    }
}

extension AgentActivities.System {
    static let live = Self(
        isEnabled: { ActivityAuthorizationInfo().areActivitiesEnabled },
        items: {
            Activity<AgentActivityAttributes>.activities.compactMap {
                guard $0.activityState != .dismissed else { return nil }
                return Item(
                    id: $0.id, attributes: $0.attributes, state: $0.content.state,
                    isActive: $0.activityState == .active || $0.activityState == .stale
                )
            }
        },
        start: { try Activity.request(attributes: $0, content: .init(state: $1, staleDate: $2)).id },
        update: { await update($0, $1, stale: $2) },
        end: { await end($0, $1, at: $2) }
    )

    // `Activity` is not Sendable, so it must not come from the main actor.
    @concurrent private nonisolated static func update(_ id: String, _ state: AgentActivityAttributes.ContentState, stale: Date) async {
        for activity in Activity<AgentActivityAttributes>.activities where activity.id == id {
            await activity.update(.init(state: state, staleDate: stale))
        }
    }

    @concurrent private nonisolated static func end(_ id: String, _ state: AgentActivityAttributes.ContentState, at date: Date?) async {
        for activity in Activity<AgentActivityAttributes>.activities where activity.id == id {
            await activity.end(.init(state: state, staleDate: nil), dismissalPolicy: date.map { .after($0) } ?? .immediate)
        }
    }
}
