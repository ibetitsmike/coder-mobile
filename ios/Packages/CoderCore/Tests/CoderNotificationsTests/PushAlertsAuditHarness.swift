import CoderAPI
@testable import CoderModels
import Foundation
@testable import CoderNotifications

// Helpers for PushAlertsAuditTests, the state machine audit's push and
// alert traces (m7) run on the real PushRegistration and Notifier.

private struct AuditToken: CredentialProvider {
    func accessToken() async throws -> String { "token" }
    func refreshedToken(after failedToken: String) async throws -> String { "token" }
}

/// A test server that keeps the device row: POST upserts it, DELETE removes
/// it, unless the method is set to fail (a network error before the server
/// sees it).
final class RowServer: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var failing: Set<String> = []
    private var row = false
    private var recorded: [String] = []

    func fail(_ method: String, _ on: Bool = true) {
        lock.withLock { if on { failing.insert(method) } else { failing.remove(method) } }
    }

    var hasRow: Bool { lock.withLock { row } }
    var requests: [String] { lock.withLock { recorded } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let method = request.httpMethod ?? "GET"
        let fails = lock.withLock { () -> Bool in
            recorded.append(method)
            return failing.contains(method)
        }
        if fails { throw URLError(.notConnectedToInternet) }
        lock.withLock {
            if method == "POST" { row = true }
            if method == "DELETE" { row = false }
        }
        return (Data(), HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: "HTTP/1.1", headerFields: nil)!)
    }
}

/// One process: its `PushRegistration`, with what the process keeps across
/// launches in `defaults`.
@MainActor
final class Launch {
    var settings = NotificationSettings(finishedTurns: true)
    var authorized = true
    let device: PushDevice
    let registration: PushRegistration

    init(server: RowServer, defaults: UserDefaults) {
        var me: Launch?
        device = PushDevice(defaults: defaults, requestToken: {})
        registration = PushRegistration(
            client: APIClient(baseURL: URL(string: "https://coder.example.com")!, credentials: AuditToken(), transport: server),
            environment: .sandbox,
            account: PushDevice.Account(deployment: "coder.example.com", userID: "me"),
            device: device,
            dependencies: .init(
                settings: { me?.settings ?? NotificationSettings() },
                isAuthorized: { me?.authorized ?? false }
            )
        )
        me = self
        device.start()
    }

    func sync() async {
        registration.sync()
        await registration.settle()
    }

    func receiveToken() async {
        device.receive(deviceToken: Data([0x0a, 0xbc, 0xff]))
        await registration.settle()
    }
}

@MainActor
final class Alerts {
    var posted: [LocalAlert] = []
    /// The launch whose registration the notifier asks about push.
    var push: Launch?
    let defaults = UserDefaults(suiteName: UUID().uuidString)!

    func notifier(labelWait: Duration = .zero, saveDelay: Duration = .zero) -> Notifier {
        Notifier(
            userID: "me",
            scope: "coder.example.com.me",
            dependencies: .init(
                settings: { NotificationSettings(questions: false, finishedTurns: true) },
                isOnScreen: { _ in false },
                pendingInput: { _ in nil },
                post: { [unowned self] in posted.append($0) },
                pushActive: { [unowned self] date in push?.registration.pushes(at: date) ?? false }
            ),
            defaults: defaults,
            labelWait: labelWait,
            saveDelay: saveDelay
        )
    }
}
