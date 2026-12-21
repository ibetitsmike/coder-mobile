import CoderModels
import CoderRealtime
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import ConversationFeature

@Suite("QueuedForCapacityCallout's text (QueuedForCapacityCallout.tsx:15-69)")
struct QueuedForCapacityNoticeTests {
    private func notice(hasLicense: Bool, hours: Feature? = nil, admin: Bool = false) -> QueuedForCapacityNotice {
        let features = hours.map { ["agent_runtime_hours": $0] } ?? [:]
        return QueuedForCapacityNotice(entitlements: Entitlements(features: features, hasLicense: hasLicense), canManageLicenses: admin)
    }

    @Test("Without a licence the Community limit applies; with one, the licence's")
    func limits() {
        #expect(notice(hasLicense: false) == QueuedForCapacityNotice(limit: .community, action: .learnMore))
        #expect(notice(hasLicense: true) == QueuedForCapacityNotice(limit: .license, action: .learnMore))
    }

    @Test("A reached Agent Hours hard limit wins over the licence limit")
    func agentHours() {
        let reached = Feature(entitlement: .entitled, enabled: true, actual: 40, hardLimit: 40)
        #expect(notice(hasLicense: true, hours: reached).limit == .agentHours(40))
        #expect(notice(hasLicense: false, hours: reached).limit == .agentHours(40))
        let under = Feature(entitlement: .entitled, enabled: true, actual: 39, hardLimit: 40)
        #expect(notice(hasLicense: true, hours: under).limit == .license)
    }

    @Test("A licence admin is told to contact sales when licensed and offered a trial otherwise")
    func actions() {
        #expect(notice(hasLicense: true, admin: true).action == .contactSales)
        #expect(notice(hasLicense: false, admin: true).action == .startTrial)
        #expect(notice(hasLicense: true, admin: false).action == .learnMore)
    }
}

/// The chat record the server returns, and the licence checks asked.
private final class Server: @unchecked Sendable {
    private let lock = NSLock()
    private var chat: Chat
    private var checks = 0
    private let permission: Bool?

    init(chat: Chat, permission: Bool?) {
        self.chat = chat
        self.permission = permission
    }

    var licenseChecks: Int { lock.withLock { checks } }
    func setQueued(_ queued: Bool) { lock.withLock { chat.queuedForCapacity = queued } }
    func getChat() -> Chat { lock.withLock { chat } }

    func canViewAllLicenses() throws -> Bool {
        struct Failure: Error {}
        lock.withLock { checks += 1 }
        guard let permission else { throw Failure() }
        return permission
    }
}

@MainActor
@Suite("The open chat shows the queued-for-capacity callout")
struct QueuedForCapacityModelTests {
    private let cache = QueryCache()

    private func open(_ server: Server) throws -> (ConversationModel, Task<Void, Never>) {
        let page = try Fixture.page("chat-messages", "no-children")
        let model = ConversationModel(
            chatID: server.getChat().id,
            service: ConversationService(
                getChat: { server.getChat() },
                fetchMessages: { _, _, _ in page },
                streamEvents: { _, _ in AsyncStream { _ in } },
                entitlements: { Entitlements(features: [:], hasLicense: true) },
                canViewAllLicenses: { try server.canViewAllLicenses() }
            ),
            cache: cache,
            registry: ChatStoreRegistry()
        )
        return (model, Task { await model.run() })
    }

    private func server(queued: Bool, permission: Bool?) throws -> Server {
        var chat = try WireJSON.decoder.decode(Chat.self, from: Fixture.data("chat", "no-children"))
        chat.queuedForCapacity = queued
        return Server(chat: chat, permission: permission)
    }

    private func until(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<400 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("condition not met")
    }

    @Test("A chat that is not queued shows no callout and asks for no licence permission")
    func notQueued() async throws {
        let server = try server(queued: false, permission: true)
        let (model, run) = try open(server)
        defer { run.cancel() }
        try await until { model.store != nil && model.chat != nil }
        try await Task.sleep(for: .milliseconds(50))
        #expect(model.queuedForCapacityNotice == nil)
        #expect(server.licenseChecks == 0)
    }

    @Test("A chat that becomes queued asks once, and the callout leaves when the queue lets it go")
    func becomesQueued() async throws {
        let server = try server(queued: false, permission: true)
        let (model, run) = try open(server)
        defer { run.cancel() }
        try await until { model.store != nil && model.chat != nil }
        server.setQueued(true)
        await cache.refetch(.chatEntity(chatID: model.chatID))
        try await until { model.queuedForCapacityNotice != nil }
        #expect(model.queuedForCapacityNotice == QueuedForCapacityNotice(limit: .license, action: .contactSales))

        server.setQueued(false)
        await cache.refetch(.chatEntity(chatID: model.chatID))
        #expect(model.queuedForCapacityNotice == nil)
        server.setQueued(true)
        await cache.refetch(.chatEntity(chatID: model.chatID))
        #expect(model.queuedForCapacityNotice != nil)
        #expect(server.licenseChecks == 1)
    }

    @Test("A failed licence check falls back to the member's text")
    func failedCheck() async throws {
        let server = try server(queued: true, permission: nil)
        let (model, run) = try open(server)
        defer { run.cancel() }
        try await until { model.queuedForCapacityNotice != nil }
        #expect(model.queuedForCapacityNotice == QueuedForCapacityNotice(limit: .license, action: .learnMore))
    }
}
