import CoderTestSupport
import Foundation
import Testing
@testable import CoderModels

/// The M2 captures (shared/fixtures/README.md): the sidebar list, five watch
/// frames, chat projects and the org chat model config.
@Suite("M2 fixture decoding")
struct M2FixtureDecodingTests {
    @Test("The captured sidebar chat list decodes")
    func sidebarChats() throws {
        let chats = try Fixture.decodeBody([Chat].self, "chats-sidebar-default")
        #expect(chats.count == 21)
        #expect(chats.allSatisfy { $0.parentChatID == nil })
        #expect(chats.allSatisfy { $0.status.isKnown })
        #expect(chats.allSatisfy { !$0.title.isEmpty })
    }

    @Test("Captured watch frames decode with the expected kind", arguments: [
        ("created", ChatWatchEventKind.created),
        ("deleted", ChatWatchEventKind.deleted),
        ("status_change", ChatWatchEventKind.statusChange),
        ("summary_change", ChatWatchEventKind.summaryChange),
        ("title_change", ChatWatchEventKind.titleChange),
    ])
    func watchFrames(name: String, kind: ChatWatchEventKind) throws {
        let event = try Fixture.decode(ChatWatchEvent.self, "chat-watch", name)
        #expect(event.kind == kind)
        #expect(event.kind.isKnown)
        #expect(!event.chat.id.isEmpty)
        #expect(event.chat.titleUpdatedAt.rawValue.isEmpty == false)
        #expect(event.changedDiffStatus == nil)
    }

    @Test("Captured chat projects decode")
    func chatProjects() throws {
        let projects = try Fixture.decodeBody([ChatProject].self, "chat-projects")
        #expect(projects.count == 2)
        #expect(projects.allSatisfy { !$0.id.isEmpty && !$0.name.isEmpty })
        #expect(projects.allSatisfy { !$0.createdAt.rawValue.isEmpty })
    }

    @Test("Captured org chat models decode")
    func chatModels() throws {
        let response = try Fixture.decodeBody(OrganizationChatModelsResponse.self, "chat-models")
        #expect(!response.models.isEmpty)
        #expect(!response.providers.isEmpty)
        #expect(response.models.allSatisfy { !$0.model.isEmpty && $0.contextLimit > 0 })
    }
}