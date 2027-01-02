import CoderAPI
import CoderAuth
import CoderDemo
import CoderRealtime
import Foundation
import Testing
@testable import CoderApp

/// Answers every deployment as the demo does, and counts the sockets of a chat for each host.
private final class SocketCounter: HTTPTransport, WebSocketConnecting, @unchecked Sendable {
    private let server: DemoServer
    private let lock = NSLock()
    private var open: [String: Int] = [:]
    private var attempts: [String: Int] = [:]
    private let drops: Bool
    private var gate: CheckedContinuation<Void, Never>?
    private var answered = 0

    init(drops: Bool = false) throws {
        server = try DemoServer()
        self.drops = drops
    }

    var userID: String { server.user.id }
    func openSockets(_ host: String) -> Int { lock.withLock { open[host, default: 0] } }
    func attempts(_ host: String) -> Int { lock.withLock { attempts[host, default: 0] } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let isMessage = request.httpMethod == "POST" && request.url?.path().hasSuffix("/messages") == true
        if isMessage { await withCheckedContinuation { gate in lock.withLock { self.gate = gate } } }
        let answer = try await server.send(demo(request))
        if isMessage { lock.withLock { answered += 1 } }
        return answer
    }

    var isMessageWaiting: Bool { lock.withLock { gate != nil } }
    var answeredMessages: Int { lock.withLock { answered } }

    func answerMessage() {
        lock.withLock {
            gate?.resume()
            gate = nil
        }
    }

    /// The demo answers its own host only.
    private func demo(_ request: URLRequest) -> URLRequest {
        guard let url = request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return request }
        parts.host = DemoServer.baseURL.host()
        var request = request
        request.url = parts.url
        return request
    }

    func connect(_ request: URLRequest) -> AsyncThrowingStream<SocketSignal, any Error> {
        connect(request, outbox: SocketOutbox())
    }

    func connect(_ request: URLRequest, outbox: SocketOutbox) -> AsyncThrowingStream<SocketSignal, any Error> {
        guard let host = request.url?.host(), request.url?.path().hasSuffix("/stream") == true else {
            return server.connect(demo(request), outbox: outbox)
        }
        lock.withLock { attempts[host, default: 0] += 1 }
        if drops { return AsyncThrowingStream { $0.finish(throwing: SocketClosed(closeCode: 1006)) } }
        lock.withLock { open[host, default: 0] += 1 }
        let signals = server.connect(demo(request), outbox: outbox)
        return AsyncThrowingStream { continuation in
            let relay = Task {
                do {
                    for try await signal in signals { continuation.yield(signal) }
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in
                relay.cancel()
                self.lock.withLock { self.open[host, default: 0] -= 1 }
            }
        }
    }
}

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct SessionEndTests {
    enum Leaving: CaseIterable { case switching, signingOut, expiring }

    private func eventually(_ what: String, _ condition: @MainActor () -> Bool) async {
        for _ in 0..<1000 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(condition(), "Timed out waiting for \(what)")
    }

    private func account(_ host: String, _ userID: String, in auth: AuthService) throws -> SavedAccount {
        let deployment = try #require(DeploymentID(baseURL: URL(string: "https://\(host)")!))
        let endpoint = deployment.baseURL.appending(path: "oauth2")
        try auth.vault.setRegistration(ClientRegistration(
            clientID: "client", registrationAccessToken: "registration", registrationClientURI: endpoint, redirectURI: "coder-ios://oauth",
            endpoints: OAuth2Endpoints(issuer: deployment.baseURL, authorization: endpoint, token: endpoint, revocation: nil, registration: nil)
        ), for: deployment)
        try auth.vault.setTokens(TokenSet(accessToken: host, refreshToken: nil, expiresAt: nil, scope: nil), for: deployment)
        let account = SavedAccount(
            deployment: deployment, userID: userID, username: "sam", name: "Sam", avatarURL: nil,
            lastUsedAt: .now, signedOut: false
        )
        auth.accounts.upsert(account)
        return account
    }

    @Test(arguments: Leaving.allCases, [false, true])
    func leavingEndsTheStreamsOfOpenChats(_ leaving: Leaving, whileReconnecting: Bool) async throws {
        let suite = "session-end-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sockets = try SocketCounter(drops: whileReconnecting)
        let auth = AuthService(store: MemoryStore(), accounts: AccountDirectory(defaults: defaults), transport: sockets)
        let (one, two) = (try account("one.test", sockets.userID, in: auth), try account("two.test", sockets.userID, in: auth))
        let app = AppModel(auth: auth, defaults: defaults)
        app.select(one)
        let session = try #require(app.currentSession)
        #expect(session.account.deployment == one.deployment)
        let chat = try #require(try await session.client.send(API.getChats(limit: 1, offset: 0, q: "archived:false")).first)
        let (screens, window) = (ChatScreenStore(session: session), ChatScreenStore(session: session))
        screens.retain(only: [chat.id])
        let models = screens.models(for: chat.id, isOnPath: true)
        _ = window.models(for: chat.id, isOnPath: true)
        models.composer.text = "Half written"
        if whileReconnecting {
            await eventually("the dropped stream") { sockets.attempts("one.test") == 2 }
            // Into the wait for the next attempt, which is at least 0.7 seconds.
            try await Task.sleep(for: .milliseconds(200))
        } else {
            await eventually("the stream") { sockets.openSockets("one.test") == 2 }
        }

        switch leaving {
        case .switching: app.select(two)
        case .signingOut: await app.signOut()
        case .expiring: app.sessionExpired(one.deployment)
        }
        await eventually("the end of the stream") { sockets.openSockets("one.test") == 0 }
        // A second chat that the shell still shows starts none.
        _ = screens.models(for: UUID().uuidString, isOnPath: true)
        let attempts = sockets.attempts("one.test")
        // Longer than the first waits of the backoff.
        try await Task.sleep(for: .seconds(4))
        #expect(sockets.attempts("one.test") == attempts)
        #expect(sockets.openSockets("one.test") == 0)

        guard leaving == .switching else { return }
        #expect(app.currentSession?.account.deployment == two.deployment)
        app.select(one)
        let again = ChatScreenStore(session: try #require(app.currentSession))
        #expect(again.models(for: chat.id, isOnPath: true).composer.text == "Half written")
        await app.signOut()
    }

    @Test func onlyTheChatOnScreenStreams() async throws {
        let suite = "session-end-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sockets = try SocketCounter()
        let auth = AuthService(store: MemoryStore(), accounts: AccountDirectory(defaults: defaults), transport: sockets)
        let app = AppModel(auth: auth, defaults: defaults)
        app.select(try account("one.test", sockets.userID, in: auth))
        let session = try #require(app.currentSession)
        let chat = try #require(try await session.client.send(API.getChats(limit: 1, offset: 0, q: "archived:false")).first)
        let screens = ChatScreenStore(session: session)
        screens.retain(only: [chat.id])
        let models = screens.models(for: chat.id, isOnPath: true)
        models.composer.text = "Half written"
        screens.show(chat.id)
        await eventually("the stream") { sockets.openSockets("one.test") == 1 }

        screens.show(nil)
        await eventually("the end of the covered stream") { sockets.openSockets("one.test") == 0 }
        screens.show(chat.id)
        await eventually("the stream after Back") { sockets.openSockets("one.test") == 1 }
        #expect(screens.existing(chat.id) === models)
        #expect(models.composer.text == "Half written")

        // Made while another page is on screen.
        screens.retain(only: [])
        await eventually("the end of the closed chat") { sockets.openSockets("one.test") == 0 }
        screens.show(nil)
        screens.retain(only: [chat.id])
        let attempts = sockets.attempts("one.test")
        let again = screens.models(for: chat.id, isOnPath: true)
        await eventually("the page") { again.conversation.transcript != nil }
        try await Task.sleep(for: .milliseconds(200))
        #expect(sockets.attempts("one.test") == attempts)
        screens.show(chat.id)
        await eventually("the stream of the chat that was covered") { sockets.openSockets("one.test") == 1 }
        await app.signOut()
    }

    enum Parting: CaseIterable { case switching, signingOut, closingTheWindow }

    /// As in the app, nothing but the shell holds the store, and the shell goes.
    @Test(arguments: Parting.allCases, [false, true])
    func chatsEndWithTheirStore(_ parting: Parting, whileSending: Bool) async throws {
        let suite = "session-end-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sockets = try SocketCounter()
        let auth = AuthService(store: MemoryStore(), accounts: AccountDirectory(defaults: defaults), transport: sockets)
        let (one, two) = (try account("one.test", sockets.userID, in: auth), try account("two.test", sockets.userID, in: auth))
        let app = AppModel(auth: auth, defaults: defaults)
        app.select(one)
        let client = try #require(app.currentSession).client
        let chat = try #require(try await client.send(API.getChats(limit: 1, offset: 0, q: "archived:false")).first)
        var screens: ChatScreenStore? = ChatScreenStore(session: try #require(app.currentSession))
        weak let store = screens
        weak let composer = screens?.models(for: chat.id, isOnPath: true).composer
        await eventually("the stream") { sockets.openSockets("one.test") == 1 }
        if whileSending {
            let catalog = Task { [composer] in await composer?.observeModels() }
            composer?.text = "On its way"
            await eventually("the composer") { composer?.canSend == true }
            Task { [composer] in await composer?.send() }
            await eventually("the message") { sockets.isMessageWaiting }
            catalog.cancel()
        }

        switch parting {
        case .switching: app.select(two)
        case .signingOut: await app.signOut()
        case .closingTheWindow: break
        }
        screens = nil
        await eventually("the end of the store") { store == nil }
        if whileSending {
            try await Task.sleep(for: .milliseconds(100))
            sockets.answerMessage()
            await eventually("the answer") { sockets.answeredMessages == 1 }
        }
        await eventually("the end of the stream") { sockets.openSockets("one.test") == 0 }
        let attempts = sockets.attempts("one.test")
        try await Task.sleep(for: .seconds(2))
        #expect(sockets.attempts("one.test") == attempts)
        #expect(sockets.openSockets("one.test") == 0)
        #expect(composer == nil)
        if app.currentSession != nil { await app.signOut() }
    }
}
