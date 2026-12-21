import CoderAPI
import CoderModels
import Foundation
import Testing
@testable import ConversationFeature

/// The context sheet's Clear context, and the confirmation Compact and
/// Clear context both ask first.
@MainActor
@Suite("Clear context and the confirmations in the context sheet")
struct ContextClearTests {
    private func started(_ chat: [String: Any], queued: [[String: Any]] = []) async throws -> ComposerFixture {
        let fixture = try ComposerFixture(chat: chat, queued: queued)
        try await fixture.start()
        return fixture
    }

    @Test(arguments: ["waiting", "error"])
    func clearEnabledForIdleOrErroredOwner(status: String) async throws {
        let fixture = try await started(["status": status])
        defer { fixture.stop() }
        #expect(fixture.composer.contextClearAvailability == .enabled)
    }

    @Test func clearHiddenForViewerAndArchived() async throws {
        let viewer = try await started(["status": "waiting", "owner_id": "6f1c2a0e-0000-4000-8000-000000000002"])
        defer { viewer.stop() }
        #expect(viewer.composer.contextClearAvailability == .hidden)
        let archived = try await started(["status": "waiting", "archived": true])
        defer { archived.stop() }
        #expect(archived.composer.contextClearAvailability == .hidden)
    }

    @Test func clearDisabledWhileRunning() async throws {
        let fixture = try await started(["status": "running"])
        defer { fixture.stop() }
        #expect(fixture.composer.contextClearAvailability == .running)
        fixture.composer.askContextAction(.clear)
        #expect(fixture.composer.pendingContextAction == nil)
    }

    /// chatd refuses `ClearContext` from E1, an errored chat with a queue.
    @Test func clearDisabledWithQueuedMessages() async throws {
        let fixture = try await started(["status": "error"], queued: [queuedRow(7, "Also add a changelog entry")])
        defer { fixture.stop() }
        #expect(fixture.composer.contextClearAvailability == .queued)
        #expect(fixture.composer.contextCompactAvailability == .enabled)
    }

    @Test func clearAsksFirstThenCallsService() async throws {
        let fixture = try await started(["status": "waiting"])
        defer { fixture.stop() }
        fixture.composer.askContextAction(.clear)
        #expect(fixture.composer.pendingContextAction == .clear)
        #expect(fixture.server.calls.isEmpty)
        // The dialog clears the pending action before its button runs.
        fixture.composer.pendingContextAction = nil
        #expect(await fixture.composer.confirmContextAction(.clear))
        #expect(fixture.server.calls == [.clear])
        #expect(fixture.composer.pendingContextAction == nil)
        #expect(fixture.composer.clearError == nil)
        #expect(!fixture.composer.isClearing)
    }

    @Test func clearFailureShowsServerMessage() async throws {
        let fixture = try await started(["status": "waiting"])
        defer { fixture.stop() }
        fixture.server.fail("clear", with: APIError.http(status: 409, response: APIErrorResponse(message: "Nothing to clear."), body: nil))
        #expect(await fixture.composer.confirmContextAction(.clear) == false)
        #expect(fixture.composer.clearError == "Nothing to clear.")
        #expect(fixture.composer.notice == nil)
        fixture.composer.clearContextSheetErrors()
        #expect(fixture.composer.clearError == nil)
    }

    @Test func compactAsksFirstAndSendsOnlyOnConfirm() async throws {
        let fixture = try await started(["status": "waiting"])
        defer { fixture.stop() }
        fixture.composer.askContextAction(.compact)
        #expect(fixture.composer.pendingContextAction == .compact)
        // Cancel dismisses the dialog and sends nothing.
        fixture.composer.pendingContextAction = nil
        #expect(fixture.server.calls.isEmpty)

        fixture.composer.askContextAction(.compact)
        #expect(await fixture.composer.confirmContextAction(.compact))
        #expect(fixture.server.calls == [.compact])
        #expect(fixture.composer.pendingContextAction == nil)
    }

    /// A turn may start while the dialog is up; the confirm sends nothing then.
    @Test func confirmRechecksAvailability() async throws {
        let fixture = try await started(["status": "running"])
        defer { fixture.stop() }
        #expect(await fixture.composer.confirmContextAction(.clear) == false)
        #expect(await fixture.composer.confirmContextAction(.compact) == false)
        #expect(fixture.server.calls.isEmpty)
    }
}
