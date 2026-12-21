import CoderAPI
import CoderModels
import Foundation

/// Registers this device with the server's APNs routes for one account.
/// `isActive` is set after the server answered 204, and kept across launches
/// while iOS hands back the same token, so until then, and after any failed
/// request, the `Notifier` keeps posting chat alerts itself. A server
/// without the experiment answers 403 and one without an APNs key 404,
/// which leave it off.
@MainActor
public final class PushRegistration {
    public struct Dependencies {
        public var settings: @MainActor () -> NotificationSettings
        /// The user's answer to the notification permission prompt.
        public var isAuthorized: @MainActor () async -> Bool
        public var onActiveChange: @MainActor (Bool) -> Void

        public init(
            settings: @escaping @MainActor () -> NotificationSettings,
            isAuthorized: @escaping @MainActor () async -> Bool,
            onActiveChange: @escaping @MainActor (Bool) -> Void = { _ in }
        ) {
            self.settings = settings
            self.isAuthorized = isAuthorized
            self.onActiveChange = onActiveChange
        }
    }

    public private(set) var isActive = false {
        didSet { if isActive != oldValue { dependencies.onActiveChange(isActive) } }
    }

    private enum Sent: Equatable {
        case registered(RegisterChatAPNsDeviceRequest)
        case deleted(token: String)
    }

    /// From a 204 that turned push on until push was lost.
    private struct Coverage {
        var start: Date
        var end: Date?
    }

    private let client: APIClient
    private let environment: ChatAPNsEnvironment
    private let account: PushDevice.Account
    private let device: PushDevice
    private let dependencies: Dependencies
    /// What the server last confirmed in this launch.
    private var sent: Sent?
    private var coverage: [Coverage] = []
    /// Requests run one at a time, each reading the settings when it starts.
    private var queue: Task<Void, Never>?
    private var stopped = false
    /// How long `unregister()` waits for this launch's token when the device
    /// knows of no row the account could have.
    private static let tokenWait = Duration.seconds(5)

    public init(
        client: APIClient,
        environment: ChatAPNsEnvironment,
        account: PushDevice.Account,
        device: PushDevice,
        dependencies: Dependencies
    ) {
        self.client = client
        self.environment = environment
        self.account = account
        self.device = device
        self.dependencies = dependencies
        // A background relaunch reads the chats before any request answers,
        // and the server has kept pushing to the row it confirmed.
        if let row = device.confirmedRow(for: account), let start = row.confirmedAt, device.token == nil || device.token == row.token {
            coverage = [Coverage(start: start)]
            isActive = true
        }
        device.attach(self)
    }

    /// Whether the server pushed this account's chat alerts to the device at
    /// `date`: from the 204 that turned push on until a failure or a DELETE.
    /// A turn that ended before the 204 had no row to go to.
    public func pushes(at date: Date) -> Bool {
        coverage.contains { $0.start <= date && $0.end.map { date < $0 } ?? true }
    }

    /// Holds later requests until `task` ends: the previous account's
    /// `unregister()`, which must finish before this account registers the
    /// same device.
    public func wait(for task: Task<Void, Never>) {
        enqueue { _ in await task.value }
    }

    /// Brings the server in line with the settings: at launch, on sign-in,
    /// on a toggle change and on return to the app.
    public func sync() {
        enqueue { await $0.reconcile() }
    }

    /// Removes the device from this account before sign-out revokes the
    /// token, or before another account registers it. Later syncs do nothing.
    /// A DELETE that fails stays owed: a later `unregister()` or the next
    /// session sends it again.
    public func unregister() async {
        stopped = true
        let previous = queue
        await previous?.value
        lose()
        var token = device.token
        if token == nil, !device.hasRows(of: account) {
            token = await device.waitForToken(upTo: Self.tokenWait)
        }
        device.owe(account, token: token.flatMap { sent == .deleted(token: $0) ? nil : $0 })
        await payOwedDeletes(ownOnly: true)
        if let token, !device.hasRows(of: account) { sent = .deleted(token: token) }
    }

    /// The server's test route. Throws the server's answer when APNs refused.
    public func sendTest() async throws(APIError) {
        guard let token = device.token else { throw .http(status: 404, response: nil, body: nil) }
        _ = try await client.send(API.testChatAPNsDevice(ChatAPNsDeviceRequest(deviceToken: token)))
    }

    /// Waits for the requests queued so far.
    public func settle() async {
        await queue?.value
    }

    /// The push started counting for another token, which iOS no longer
    /// delivers to.
    func tokenArrived() {
        if isActive, let row = device.confirmedRow(for: account), row.token != device.token {
            lose()
        }
        sync()
    }

    func tokenFailed() {
        lose()
    }

    private func enqueue(_ body: @escaping @MainActor (PushRegistration) async -> Void) {
        guard !stopped else { return }
        let previous = queue
        queue = Task { [weak self] in
            await previous?.value
            guard let self, !self.stopped else { return }
            await body(self)
        }
    }

    private func reconcile() async {
        let settings = dependencies.settings()
        guard settings.notifiesAboutChats else {
            lose()
            let token = device.token
            device.owe(account, token: token.flatMap { sent == .deleted(token: $0) ? nil : $0 })
            await payOwedDeletes(ownOnly: false)
            if let token, !device.hasRows(of: account) { sent = .deleted(token: token) }
            return
        }
        if let token = device.token { device.oweOtherTokens(of: account, than: token) }
        // Before this account registers anything, as an owed row of the
        // same user would otherwise outlive its DELETE.
        await payOwedDeletes(ownOnly: false)
        guard await dependencies.isAuthorized(), !stopped else {
            lose()
            return
        }
        guard let token = device.token else {
            device.requestTokenIfNeeded()
            return
        }
        let request = RegisterChatAPNsDeviceRequest(
            deviceToken: token,
            environment: environment,
            finishedTurns: settings.finishedTurns,
            questions: settings.questions,
            agentErrors: settings.agentErrors,
            sound: settings.completionSound
        )
        guard sent != .registered(request) || !isActive else { return }
        device.registering(account, token: token)
        do {
            _ = try await client.send(API.registerChatAPNsDevice(request))
            sent = .registered(request)
            if !stopped { confirm(token) }
        } catch {
            sent = nil
            lose()
        }
    }

    /// Sends the DELETEs the device owes: this account's with its own
    /// client, another signed-in account's with that account's.
    private func payOwedDeletes(ownOnly: Bool) async {
        for row in device.owedRows where !ownOnly || row.account == account {
            guard let client = row.account == account ? client : device.client(for: row.account) else { continue }
            do {
                _ = try await client.send(API.deleteChatAPNsDevice(ChatAPNsDeviceRequest(deviceToken: row.token)))
                device.paid(row)
            } catch {
                continue
            }
        }
    }

    private func confirm(_ token: String) {
        if !isActive {
            coverage = coverage.suffix(3) + [Coverage(start: Date())]
        }
        if let start = coverage.last?.start { device.confirm(account, token: token, since: start) }
        isActive = true
    }

    private func lose() {
        if isActive, let last = coverage.indices.last, coverage[last].end == nil {
            coverage[last].end = Date()
        }
        device.unconfirm(account)
        isActive = false
    }
}
