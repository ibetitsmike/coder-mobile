import CoderModels
import CoderRealtime
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

/// The deployment's gateway state and the chat streams opened against it.
private final class Gateway: @unchecked Sendable {
    private let lock = NSLock()
    private var enabled: Bool?
    private var opened = 0
    private var closed = 0

    init(enabled: Bool?) { self.enabled = enabled }

    var streamsOpened: Int { lock.withLock { opened } }
    var streamsClosed: Int { lock.withLock { closed } }
    func set(enabled: Bool?) { lock.withLock { self.enabled = enabled } }

    func entitlements() throws -> Entitlements {
        struct Failure: Error {}
        guard let enabled = lock.withLock({ enabled }) else { throw Failure() }
        return Entitlements(features: ["aibridge": Feature(entitlement: .entitled, enabled: enabled)], hasLicense: true)
    }

    func stream() -> AsyncStream<RealtimeEvent> {
        lock.withLock { opened += 1 }
        return AsyncStream { continuation in
            continuation.onTermination = { _ in self.lock.withLock { self.closed += 1 } }
        }
    }
}

@MainActor
@Suite("AI Gateway holds the chat stream")
struct AIGatewayStreamTests {
    private let cache = QueryCache()

    private func open(_ gateway: Gateway) throws -> (ConversationModel, Task<Void, Never>) {
        let chat = try WireJSON.decoder.decode(Chat.self, from: Fixture.data("chat", "no-children"))
        let page = try Fixture.page("chat-messages", "no-children")
        let model = ConversationModel(
            chatID: chat.id,
            service: ConversationService(
                getChat: { chat },
                fetchMessages: { _, _, _ in page },
                streamEvents: { _, _ in gateway.stream() },
                entitlements: { try gateway.entitlements() }
            ),
            cache: cache,
            registry: ChatStoreRegistry()
        )
        return (model, Task { await model.run() })
    }

    private func until(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<400 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("condition not met")
    }

    @Test("A disabled gateway loads the history without opening the stream")
    func disabled() async throws {
        let gateway = Gateway(enabled: false)
        let (model, run) = try open(gateway)
        defer { run.cancel() }
        try await until { model.store != nil && model.isAIGatewayDisabled }
        try await Task.sleep(for: .milliseconds(50))
        #expect(gateway.streamsOpened == 0)
    }

    @Test("The stream reports its start when it requests the socket, not while the gateway holds it")
    func reportsStart() async throws {
        let gateway = Gateway(enabled: false)
        let (model, run) = try open(gateway)
        defer { run.cancel() }
        var starts: [Int] = []
        model.onStreamStart = { starts.append(gateway.streamsOpened) }
        try await until { model.store != nil && model.isAIGatewayDisabled }
        try await Task.sleep(for: .milliseconds(50))
        #expect(starts.isEmpty)
        gateway.set(enabled: true)
        await model.recheckAIGatewayOnForeground()
        try await until { gateway.streamsOpened == 1 }
        #expect(starts == [0])
    }

    @Test("Returning to the foreground after the gateway is enabled opens the stream")
    func enabledOnForeground() async throws {
        let gateway = Gateway(enabled: false)
        let (model, run) = try open(gateway)
        defer { run.cancel() }
        try await until { model.store != nil && model.isAIGatewayDisabled }
        gateway.set(enabled: true)
        await model.recheckAIGatewayOnForeground()
        try await until { gateway.streamsOpened == 1 }
        #expect(!model.isAIGatewayDisabled)
    }

    @Test("A gateway reported disabled closes the stream, and enabling it opens a new one")
    func closesAndReopens() async throws {
        let gateway = Gateway(enabled: true)
        let (_, run) = try open(gateway)
        defer { run.cancel() }
        try await until { gateway.streamsOpened == 1 }
        gateway.set(enabled: false)
        await cache.refetch(.entitlements)
        try await until { gateway.streamsClosed == 1 }
        gateway.set(enabled: true)
        await cache.refetch(.entitlements)
        try await until { gateway.streamsOpened == 2 }
        #expect(gateway.streamsClosed == 1)
    }

    @Test("Entitlements that fail to load leave the stream open")
    func failedEntitlements() async throws {
        let gateway = Gateway(enabled: nil)
        let (_, run) = try open(gateway)
        defer { run.cancel() }
        try await until { gateway.streamsOpened == 1 }
    }

    @Test("Leaving the chat closes the stream")
    func leaving() async throws {
        let gateway = Gateway(enabled: true)
        let (_, run) = try open(gateway)
        try await until { gateway.streamsOpened == 1 }
        run.cancel()
        try await until { gateway.streamsClosed == 1 }
    }

    @Test("Enabling the gateway re-enables the chat composer and clears its notice")
    func composerFollowsTheGateway() async throws {
        let fixture = try ComposerFixture()
        try await fixture.start()
        defer { fixture.stop() }
        func entitlements(enabled: Bool) -> Entitlements {
            Entitlements(features: ["aibridge": Feature(entitlement: .entitled, enabled: enabled)], hasLicense: true)
        }
        fixture.cache.setData(.entitlements, as: Entitlements.self) { _ in entitlements(enabled: false) }
        #expect(fixture.composer.isInputDisabled)
        #expect(fixture.composer.setupNotice == .aiGatewayDisabled)
        fixture.cache.setData(.entitlements, as: Entitlements.self) { _ in entitlements(enabled: true) }
        #expect(!fixture.composer.isInputDisabled)
        #expect(fixture.composer.setupNotice == nil)
    }
}
