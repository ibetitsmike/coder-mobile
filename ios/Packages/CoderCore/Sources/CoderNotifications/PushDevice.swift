import CoderAPI
import Foundation
import os

/// The device's side of server push, shared by every account: the APNs
/// token, asked for at every launch whatever the settings, and the rows this
/// device may have left on each account's server, kept across launches. So
/// a launch that never registers, or another account's session, can still
/// remove a row an earlier launch made.
@MainActor
public final class PushDevice {
    /// One user on one deployment. A deployment keeps one row per device
    /// token, so a token another user registers moves to that user.
    public struct Account: Codable, Hashable, Sendable {
        public var deployment: String
        public var userID: String

        public init(deployment: String, userID: String) {
            self.deployment = deployment
            self.userID = userID
        }
    }

    struct Row: Codable, Hashable {
        var account: Account
        var token: String
        /// When the server push started counting for this registration, set
        /// by a 204; nil once a request failed or the row must go.
        var confirmedAt: Date?
        /// The app decided the row must go. Only a 204 to its DELETE ends it.
        var owed = false
    }

    /// This launch's token from iOS.
    public private(set) var token: String?
    private(set) var rows: [Row]
    private var isRequesting = false
    private var tokenWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var registrations: [WeakRegistration] = []
    private let defaults: UserDefaults
    private let requestToken: @MainActor () -> Void
    private let client: @MainActor (Account) -> APIClient?
    private static let rowsKey = "notifications.push.rows"
    private static let log = Logger(subsystem: "com.coder.ios", category: "Push")
    private static var loggedTokenFailure = false

    /// `requestToken` asks iOS for the token, which arrives in
    /// `receive(deviceToken:)`. `client` reaches an account that is not
    /// signed in on screen, for a DELETE it still owes; nil when it cannot.
    public init(
        defaults: UserDefaults = .standard,
        requestToken: @escaping @MainActor () -> Void,
        client: @escaping @MainActor (Account) -> APIClient? = { _ in nil }
    ) {
        self.defaults = defaults
        self.requestToken = requestToken
        self.client = client
        rows = defaults.data(forKey: Self.rowsKey).flatMap { try? JSONDecoder().decode([Row].self, from: $0) } ?? []
    }

    /// At every launch.
    public func start() {
        requestTokenIfNeeded()
    }

    /// `didRegisterForRemoteNotificationsWithDeviceToken`.
    public func receive(deviceToken: Data) {
        isRequesting = false
        token = deviceToken.map { String(format: "%02x", $0) }.joined()
        resumeTokenWaiters()
        for registration in liveRegistrations() { registration.tokenArrived() }
    }

    /// `didFailToRegisterForRemoteNotificationsWithError`, as on a build
    /// without the push entitlement. Local alerts stay on.
    public func registrationFailed(_ error: any Error) {
        if !Self.loggedTokenFailure {
            Self.loggedTokenFailure = true
            Self.log.error("Remote notification registration failed: \(String(describing: error), privacy: .public)")
        }
        isRequesting = false
        resumeTokenWaiters()
        for registration in liveRegistrations() { registration.tokenFailed() }
    }

    /// Records that `account`'s rows must go, plus `token` when the server
    /// may hold a row for it that the device has no record of. The current
    /// session sends the DELETEs; a session that expired pays them after the
    /// user signs in to it again.
    public func owe(_ account: Account, token: String? = nil) {
        update { rows in
            if let token, !rows.contains(where: { $0.account == account && $0.token == token }) {
                rows.append(Row(account: account, token: token))
            }
            for index in rows.indices where rows[index].account == account {
                rows[index].owed = true
                rows[index].confirmedAt = nil
            }
        }
    }

    func requestTokenIfNeeded() {
        guard token == nil, !isRequesting else { return }
        isRequesting = true
        requestToken()
    }

    /// The token, waiting up to `limit` for a request in flight.
    func waitForToken(upTo limit: Duration) async -> String? {
        guard token == nil, isRequesting else { return token }
        let id = UUID()
        let timeout = Task { [weak self] in
            try? await Task.sleep(for: limit)
            self?.tokenWaiters.removeValue(forKey: id)?.resume()
        }
        await withCheckedContinuation { tokenWaiters[id] = $0 }
        timeout.cancel()
        return token
    }

    func attach(_ registration: PushRegistration) {
        registrations = registrations.filter { $0.value != nil } + [WeakRegistration(value: registration)]
    }

    func client(for account: Account) -> APIClient? {
        client(account)
    }

    public func hasConfirmedPush(for account: Account) -> Bool {
        guard let row = confirmedRow(for: account) else { return false }
        return token == nil || token == row.token
    }

    func confirmedRow(for account: Account) -> Row? {
        rows.first { $0.account == account && !$0.owed && $0.confirmedAt != nil }
    }

    func hasRows(of account: Account) -> Bool {
        rows.contains { $0.account == account }
    }

    var owedRows: [Row] {
        rows.filter(\.owed)
    }

    /// Before a POST: the server may hold the row from now on, even if the
    /// answer is lost.
    func registering(_ account: Account, token: String) {
        update { rows in
            if let index = rows.firstIndex(where: { $0.account == account && $0.token == token }) {
                rows[index].owed = false
            } else {
                rows.append(Row(account: account, token: token))
            }
        }
    }

    /// A 204 to the POST. The deployment moved the token to this user.
    func confirm(_ account: Account, token: String, since start: Date) {
        update { rows in
            rows.removeAll { $0.account != account && $0.account.deployment == account.deployment && $0.token == token }
            for index in rows.indices where rows[index].account == account && rows[index].token == token {
                rows[index].confirmedAt = start
            }
        }
    }

    func unconfirm(_ account: Account) {
        if let start = confirmedRow(for: account)?.confirmedAt {
            let scope = NotificationSettings.scope(deployment: account.deployment, userID: account.userID)
            NotificationSchedule(scope: scope, defaults: defaults).endedPush(start: start, end: Date())
        }
        update { rows in
            for index in rows.indices where rows[index].account == account {
                rows[index].confirmedAt = nil
            }
        }
    }

    /// Rows the account registered with an earlier token: iOS changed it.
    func oweOtherTokens(of account: Account, than token: String) {
        update { rows in
            for index in rows.indices where rows[index].account == account && rows[index].token != token {
                rows[index].owed = true
                rows[index].confirmedAt = nil
            }
        }
    }

    /// A 204 to the DELETE.
    func paid(_ row: Row) {
        update { rows in rows.removeAll { $0.account == row.account && $0.token == row.token } }
    }

    private func update(_ change: (inout [Row]) -> Void) {
        var next = rows
        change(&next)
        guard next != rows else { return }
        rows = next
        if let data = try? JSONEncoder().encode(rows) { defaults.set(data, forKey: Self.rowsKey) }
    }

    private func resumeTokenWaiters() {
        let waiters = tokenWaiters.values
        tokenWaiters = [:]
        for waiter in waiters { waiter.resume() }
    }

    private func liveRegistrations() -> [PushRegistration] {
        registrations.compactMap(\.value)
    }
}

private struct WeakRegistration {
    weak var value: PushRegistration?
}
