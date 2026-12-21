import CoderAPI
import CoderModels
import Foundation
import Testing
@testable import CoderNotifications

private struct FixedToken: CredentialProvider {
    var value = "token"
    func accessToken() async throws -> String { value }
    func refreshedToken(after failedToken: String) async throws -> String { value }
}

/// A server for the server's APNs routes: each route answers the status set
/// for it, else 204. Records every request in order.
private final class PushServer: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var statuses: [String: Int] = [:]
    private var recorded: [(String, String)] = []
    private var tokens: [String] = []

    func answer(_ method: String, _ path: String, _ status: Int) {
        lock.withLock { statuses["\(method) \(path)"] = status }
    }

    /// "METHOD path" for each request.
    var requests: [String] { lock.withLock { recorded.map(\.0) } }
    var bodies: [String] { lock.withLock { recorded.map(\.1) } }
    /// The Authorization header of each request.
    var authorizations: [String] { lock.withLock { tokens } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let key = "\(request.httpMethod ?? "GET") \(request.url?.path() ?? "")"
        let body = request.httpBody.map { String(decoding: $0, as: UTF8.self) } ?? ""
        let status = lock.withLock { () -> Int in
            recorded.append((key, body))
            tokens.append(request.value(forHTTPHeaderField: "Authorization") ?? "")
            return statuses[key] ?? 204
        }
        let data = status >= 400 ? Data(#"{"message":"no","detail":"400 BadDeviceToken"}"#.utf8) : Data()
        return (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!)
    }
}

private let path = "/api/v2/chats/fork/push/apns"
private let tokenBytes = Data([0x0a, 0xbc, 0xff])
private let tokenHex = "0abcff"
private let account = PushDevice.Account(deployment: "coder.example.com", userID: "me")

@MainActor
private final class Harness {
    let server = PushServer()
    var settings = NotificationSettings(finishedTurns: true)
    var authorized = true
    var tokenRequests = 0
    var changes: [Bool] = []
    let defaults = UserDefaults(suiteName: UUID().uuidString)!
    /// Other signed-in accounts the device can reach.
    var others: [PushDevice.Account: APIClient] = [:]
    lazy var device = PushDevice(
        defaults: defaults,
        requestToken: { [unowned self] in tokenRequests += 1 },
        client: { [unowned self] in others[$0] }
    )
    lazy var registration = PushRegistration(
        client: client(),
        environment: .sandbox,
        account: account,
        device: device,
        dependencies: .init(
            settings: { [unowned self] in settings },
            isAuthorized: { [unowned self] in authorized },
            onActiveChange: { [unowned self] in changes.append($0) }
        )
    )

    func client(_ token: String = "token") -> APIClient {
        APIClient(baseURL: URL(string: "https://coder.example.com")!, credentials: FixedToken(value: token), transport: server)
    }

    /// Another process on the same device, or another account's session.
    func registration(on device: PushDevice, as other: PushDevice.Account = account, token: String = "token") -> PushRegistration {
        PushRegistration(
            client: client(token),
            environment: .sandbox,
            account: other,
            device: device,
            dependencies: .init(settings: { NotificationSettings(finishedTurns: true) }, isAuthorized: { true })
        )
    }

    func body(finished: Bool = true, questions: Bool = false, errors: Bool = false, sound: Bool = false) -> String {
        #"{"agent_errors":\#(errors),"device_token":"\#(tokenHex)","environment":"sandbox","finished_turns":\#(finished),"questions":\#(questions),"sound":\#(sound)}"#
    }

    func sync() async {
        registration.sync()
        await registration.settle()
    }

    func receiveToken() async {
        _ = registration
        device.receive(deviceToken: tokenBytes)
        await registration.settle()
    }
}

@MainActor
@Suite struct PushRegistrationTests {
    @Test func aChatKindAsksForATokenAndA204TurnsPushOn() async {
        let h = Harness()
        await h.sync()
        #expect(h.tokenRequests == 1)
        #expect(h.server.requests.isEmpty)
        #expect(!h.registration.isActive)

        await h.receiveToken()
        #expect(h.server.requests == ["POST \(path)"])
        #expect(h.registration.isActive)
        #expect(h.changes == [true])
        let sent = h.server.bodies.first.flatMap { try? JSONDecoder().decode(JSONValue.self, from: Data($0.utf8)) }
        #expect(sent == (try? JSONDecoder().decode(JSONValue.self, from: Data(h.body().utf8))))
    }

    @Test func noChatKindOrNoPermissionRegistersNothing() async {
        let h = Harness()
        h.settings = NotificationSettings(completionSound: true)
        await h.sync()
        #expect(h.tokenRequests == 0)

        h.settings = NotificationSettings(questions: true)
        h.authorized = false
        await h.sync()
        #expect(h.tokenRequests == 0)
        #expect(h.server.requests.isEmpty)
        #expect(!h.registration.isActive)
    }

    @Test(arguments: [403, 404, 500])
    func aRefusedRegistrationKeepsLocalAlerts(status: Int) async {
        let h = Harness()
        h.server.answer("POST", path, status)
        await h.receiveToken()
        #expect(h.server.requests == ["POST \(path)"])
        #expect(!h.registration.isActive)
        #expect(h.changes.isEmpty)
    }

    @Test func aLaterFailureBringsLocalAlertsBack() async {
        let h = Harness()
        await h.receiveToken()
        #expect(h.registration.isActive)

        h.settings.questions = true
        h.server.answer("POST", path, 404)
        await h.sync()
        #expect(!h.registration.isActive)
        #expect(h.changes == [true, false])

        // The next sync tries again.
        h.server.answer("POST", path, 204)
        await h.sync()
        #expect(h.registration.isActive)
        #expect(h.server.requests.count == 3)
    }

    @Test func aToggleChangePostsTheNewChoicesOnce() async {
        let h = Harness()
        await h.receiveToken()
        await h.sync()
        #expect(h.server.requests.count == 1, "the same choices are not sent again")

        h.settings.completionSound = true
        await h.sync()
        #expect(h.server.requests.count == 2)
    }

    @Test func turningEveryChatKindOffDeletesTheDevice() async {
        let h = Harness()
        await h.receiveToken()
        h.settings = NotificationSettings(buildFailures: false, completionSound: true)
        await h.sync()
        await h.sync()
        #expect(h.server.requests == ["POST \(path)", "DELETE \(path)"])
        #expect(!h.registration.isActive)
    }

    @Test func unregisterDeletesAndStopsLaterSyncs() async {
        let h = Harness()
        await h.receiveToken()
        await h.registration.unregister()
        #expect(h.server.requests == ["POST \(path)", "DELETE \(path)"])
        #expect(!h.registration.isActive)

        await h.sync()
        await h.receiveToken()
        #expect(h.server.requests.count == 2)
    }

    @Test func unregisterWithoutATokenSendsNothing() async {
        let h = Harness()
        await h.registration.unregister()
        #expect(h.server.requests.isEmpty)
    }

    @Test func aTokenFailureKeepsLocalAlerts() async {
        let h = Harness()
        await h.receiveToken()
        h.device.registrationFailed(URLError(.notConnectedToInternet))
        #expect(!h.registration.isActive)
    }

    @Test func theNextAccountWaitsForThePreviousUnregister() async {
        let first = Harness()
        await first.receiveToken()
        let unregister = Task { await first.registration.unregister() }
        let second = PushRegistration(
            client: APIClient(baseURL: URL(string: "https://coder.example.com")!, credentials: FixedToken(), transport: first.server),
            environment: .production,
            account: account,
            device: first.device,
            dependencies: .init(settings: { NotificationSettings(questions: true) }, isAuthorized: { true })
        )
        second.wait(for: unregister)
        first.device.receive(deviceToken: tokenBytes)
        await second.settle()
        #expect(first.server.requests == ["POST \(path)", "DELETE \(path)", "POST \(path)"])
        #expect(second.isActive)
    }

    @Test func theNextAccountSendsTheDeleteThePreviousOneOwes() async {
        let h = Harness()
        await h.receiveToken()
        h.server.answer("DELETE", path, 503)
        await h.registration.unregister()
        h.server.answer("DELETE", path, 204)
        h.others[account] = h.client()

        let next = h.registration(on: h.device, as: PushDevice.Account(deployment: "other.example.com", userID: "you"), token: "yours")
        next.sync()
        await next.settle()
        #expect(h.server.requests == ["POST \(path)", "DELETE \(path)", "DELETE \(path)", "POST \(path)"])
        #expect(h.server.authorizations == ["Bearer token", "Bearer token", "Bearer token", "Bearer yours"])
        #expect(h.device.owedRows.isEmpty)
        #expect(next.isActive)
    }

    @Test func anOwedDeleteWaitsForAnAccountTheDeviceCannotReach() async {
        let h = Harness()
        await h.receiveToken()
        h.server.answer("DELETE", path, 503)
        await h.registration.unregister()
        h.server.answer("DELETE", path, 204)

        let next = h.registration(on: h.device, as: PushDevice.Account(deployment: "other.example.com", userID: "you"))
        next.sync()
        await next.settle()
        #expect(h.server.requests == ["POST \(path)", "DELETE \(path)", "POST \(path)"])
        #expect(h.device.owedRows.map(\.account) == [account], "kept for when the device can reach the account")
    }

    @Test func aRelaunchKeepsPushOnUntilIOSHandsBackAnotherToken() async {
        let h = Harness()
        await h.receiveToken()
        let relaunched = PushDevice(defaults: h.defaults, requestToken: {})
        let next = h.registration(on: relaunched)
        #expect(next.isActive, "the server kept pushing while the app was not running")
        #expect(next.pushes(at: Date()))

        relaunched.receive(deviceToken: Data([0x01]))
        #expect(!next.isActive)
        await next.settle()
        #expect(next.isActive)
        #expect(h.server.requests == ["POST \(path)", "DELETE \(path)", "POST \(path)"])
        #expect(h.server.bodies[1].contains(tokenHex), "the row for the old token goes")
        #expect(h.server.bodies[2].contains(#""device_token":"01""#))
    }

    @Test func theTestPushReturnsTheServersDetail() async {
        let h = Harness()
        await h.receiveToken()
        await #expect(throws: Never.self) { try await h.registration.sendTest() }
        h.server.answer("POST", path + "/test", 502)
        do {
            try await h.registration.sendTest()
            Issue.record("expected an error")
        } catch {
            #expect(error.detail == "400 BadDeviceToken")
        }
    }
}
