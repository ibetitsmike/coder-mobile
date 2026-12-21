import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import ConversationFeature

@MainActor
@Suite("Summary tab attachments")
struct ChatSummaryAttachmentsTests {
    private func attachment(_ id: Int64, _ role: ChatMessageRole, _ mediaType: String, fileID: String) -> MessageAttachment {
        MessageAttachment(messageID: id, partIndex: 0, role: role, file: ChatFilePart(mediaType: mediaType, name: "f\(id)", fileID: fileID))
    }

    @Test func overviewFiltersAttachmentsByAuthorWithOwnerFallback() {
        let agent = attachment(1, .assistant, "image/png", fileID: "a")
        let owner = attachment(2, .user, "image/png", fileID: "b")
        var viewer = attachment(3, .user, "text/plain", fileID: "c")
        viewer.createdBy = "viewer"
        let team = OverviewAttachmentList(items: [agent, owner, viewer], ownerID: "owner", viewerID: "viewer", selected: .team)
        #expect(team.options == [.all, .you, .team, .agent])
        #expect(team.counts[.all] == 3)
        #expect(team.attachments == [owner])
        let mine = OverviewAttachmentList(items: [owner, viewer], ownerID: "owner", viewerID: "owner", selected: .you)
        #expect(mine.attachments == [owner])
        let missing = OverviewAttachmentList(items: [agent, owner], ownerID: "owner", viewerID: "owner", selected: .team)
        #expect(missing.active == .all)
        #expect(missing.attachments == [agent, owner])
        let restored = OverviewAttachmentList(items: [agent, owner, viewer], ownerID: "owner", viewerID: "owner", selected: missing.active)
        #expect(restored.attachments == [agent, owner, viewer])
        let single = OverviewAttachmentList(items: [viewer], ownerID: "owner", viewerID: "viewer", selected: .you)
        #expect(single.active == .all)
    }

    @Test func earlierAttachmentCarriesOptionalAuthor() throws {
        let earlier = try WireJSON.decoder.decode(ChatAttachmentsResponse.self, from: Data(#"""
        {"attachments": [{"message_id": 5, "part_index": 0, "role": "user", "created_by": "viewer",
          "file": {"type": "file", "media_type": "image/png", "name": "past.png", "file_id": "file"}}]}
        """#.utf8))
        #expect(earlierMessageAttachments(earlier.attachments).first?.createdBy == "viewer")
    }

    @Test("Groups kept files by sender and counts them without deleted text files")
    func groupsAndCount() {
        let attachments = [
            attachment(1, .assistant, "image/png", fileID: "a"),
            attachment(2, .tool, "text/plain", fileID: "b"),
            attachment(3, .user, "text/plain", fileID: "c"),
            attachment(4, .user, "image/png", fileID: "d"),
        ]
        let sections = SummaryAttachmentSections(
            attachments: attachments,
            evictedFileIDs: ["d"],
            isComplete: true,
            isDeletedTextFile: { $0.fileID == "c" }
        )
        #expect(sections.fromAgent.map(\.messageID) == [1, 2])
        #expect(sections.fromUser.map(\.messageID) == [3])
        #expect(sections.expired.map(\.messageID) == [4])
        #expect(sections.count == 2)
        #expect(!sections.isEmpty)
    }

    @Test("Has no count or empty state until the list is complete")
    func incomplete() {
        let loading = SummaryAttachmentSections(attachments: [], evictedFileIDs: [], isComplete: false) { _ in false }
        #expect(loading.count == nil)
        #expect(!loading.isEmpty)
        let done = SummaryAttachmentSections(attachments: [], evictedFileIDs: [], isComplete: true) { _ in false }
        #expect(done.count == 0)
        #expect(done.isEmpty)
    }

    @Test("Only text preview files have a stored text file ID")
    func storedTextFile() {
        #expect(storedTextFileID(ChatFilePart(mediaType: "text/plain", fileID: "t")) == "t")
        #expect(storedTextFileID(ChatFilePart(mediaType: "image/png", fileID: "i")) == nil)
        #expect(storedTextFileID(ChatFilePart(mediaType: "text/plain", fileID: "")) == nil)
    }

    @Test("An earlier file the chat record lacks has been evicted")
    func earlierEvicted() async throws {
        let earlierFileID = "6f1c2a0e-0000-4000-8000-000000000005"
        let earlier = try WireJSON.decoder.decode(ChatAttachmentsResponse.self, from: Data(#"""
        {"attachments": [{"message_id": 5, "part_index": 0, "role": "user",
          "file": {"type": "file", "media_type": "image/png", "name": "past.png", "file_id": "6f1c2a0e-0000-4000-8000-000000000005"}}]}
        """#.utf8))
        for (files, evicted) in [([String](), Set([earlierFileID])), ([earlierFileID], Set<String>())] {
            let (conversation, run) = try await openConversation(try History(count: 120), chat: try chat(files: files)) { _ in earlier }
            defer { run.cancel() }
            let browser = AttachmentsBrowserModel(conversation: conversation)
            await browser.loadEarlier()
            #expect(browser.summaryEvictedFileIDs == evicted)
            #expect(browser.overviewFiles.kept.compactMap(\.file.fileID) == files)
            #expect(browser.overviewFiles.hasRemoved == !evicted.isEmpty)
        }
    }

    @Test("Without the chat's files nothing earlier counts as evicted")
    func noChatFiles() async throws {
        let (conversation, run) = try await openConversation(try History(count: 120))
        defer { run.cancel() }
        let browser = AttachmentsBrowserModel(conversation: conversation)
        await browser.loadEarlier()
        #expect(browser.summaryEvictedFileIDs.isEmpty)
    }

    private func chat(files: [String]) throws -> Chat {
        var object = try #require(JSONSerialization.jsonObject(with: Fixture.data("chat", "no-children")) as? [String: Any])
        object["files"] = files.map { id in
            [
                "id": id, "owner_id": object["owner_id"] ?? "", "organization_id": object["organization_id"] ?? "",
                "name": "past.png", "mime_type": "image/png", "size_bytes": 10, "created_at": "2026-11-20T10:00:00Z",
            ]
        }
        return try WireJSON.decoder.decode(Chat.self, from: JSONSerialization.data(withJSONObject: object))
    }
}
