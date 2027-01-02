@testable import AgentsFeature
import CoderAPI
import CoderModels
import Foundation
import QueryCache
import Testing

/// Records the requests the actions send.
private final class ActionsRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _updates: [UpdateChatRequest] = []
    private var _acl: [UpdateChatACL] = []
    var failUpdate = false
    var updates: [UpdateChatRequest] { lock.withLock { _updates } }
    var acl: [UpdateChatACL] { lock.withLock { _acl } }
    func record(_ request: UpdateChatRequest) { lock.withLock { _updates.append(request) } }
    func record(_ request: UpdateChatACL) { lock.withLock { _acl.append(request) } }
}

private struct Failure: Error {}

@MainActor
@Suite("Chat actions: rename and sharing (docs/06 sections 5.3 and 6)")
struct ChatActionsModelTests {
    private func makeActions(
        _ recorder: ActionsRecorder,
        proposed: String = "Better title",
        deleteBuild: WorkspaceBuild? = nil,
        workspace: @escaping @Sendable (String) async throws -> Workspace = { _ in throw Failure() }
    ) -> ChatActionsModel {
        let service = ChatActionsService(
            mutations: ChatMutations.Service(
                updateChat: { _, request in
                    if recorder.failUpdate { throw Failure() }
                    recorder.record(request)
                },
                deleteWorkspace: { _ in deleteBuild }
            ),
            proposeTitle: { _ in proposed },
            workspace: workspace,
            workspaceBuilds: { _ in [] },
            canShare: { _, _ in true },
            chatACL: { _ in ChatACL(users: [], groups: []) },
            updateChatACL: { _, request in recorder.record(request) },
            members: { _ in [] },
            groups: { _ in [] }
        )
        return ChatActionsModel(cache: QueryCache(), service: service, currentUserID: "me", deploymentURL: URL(string: "https://coder.example.com")!)
    }

    private var chat: Chat {
        decodeFixture(Chat.self, chatObject(id: "c1", updatedAt: "2026-06-15T12:00:00Z", extra: ["title": "Old title"]))
    }

    private func waitFor(_ condition: () -> Bool) async {
        for _ in 0..<300 where !condition() {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("Save is enabled only for a changed, non-blank title")
    func canSave() {
        let actions = makeActions(ActionsRecorder())
        actions.startRename(chat)
        let rename = actions.renaming!
        #expect(rename.title == "Old title")
        #expect(!rename.canSave)
        rename.userEdited("   ")
        #expect(!rename.canSave)
        rename.userEdited(" Old title ")
        #expect(!rename.canSave)
        rename.userEdited("New title")
        #expect(rename.canSave)
    }

    @Test("Offline the open rename sheet sends nothing")
    func offlineTheOpenRenameSheetSendsNothing() async {
        let recorder = ActionsRecorder()
        let actions = makeActions(recorder)
        actions.startRename(chat)
        let rename = actions.renaming!
        rename.userEdited("New title")
        #expect(rename.canSave)
        #expect(rename.canGenerate)
        actions.isOffline = { true }
        #expect(!rename.canSave)
        #expect(!rename.canGenerate)
        let closes = await rename.save()
        #expect(!closes)
        #expect(recorder.updates.isEmpty)
        #expect(rename.title == "New title")
    }

    @Test("Titles are cut at 200 characters")
    func maxLength() {
        let actions = makeActions(ActionsRecorder())
        actions.startRename(chat)
        actions.renaming!.userEdited(String(repeating: "a", count: 250))
        #expect(actions.renaming!.title.count == 200)
    }

    @Test("Save sends the trimmed title and closes")
    func save() async {
        let recorder = ActionsRecorder()
        let actions = makeActions(recorder)
        actions.startRename(chat)
        actions.renaming!.userEdited("  New title ")
        let closes = await actions.renaming!.save()
        #expect(closes)
        #expect(recorder.updates.map(\.title) == ["New title"])
    }

    @Test("A failed save stays open and shows the fallback toast")
    func saveFailure() async {
        let recorder = ActionsRecorder()
        recorder.failUpdate = true
        let actions = makeActions(recorder)
        actions.startRename(chat)
        actions.renaming!.userEdited("New title")
        let closes = await actions.renaming!.save()
        #expect(!closes)
        #expect(actions.toast?.text == "Failed to rename chat.")
        #expect(actions.toast?.style == .error)
    }

    @Test("Generate types the proposed title without saving it")
    func generate() async {
        let recorder = ActionsRecorder()
        let actions = makeActions(recorder, proposed: "Generated")
        actions.startRename(chat)
        let rename = actions.renaming!
        rename.generate()
        await waitFor { rename.selectAllRequest == 1 }
        #expect(rename.title == "Generated")
        #expect(!rename.isTyping)
        #expect(rename.canSave)
        #expect(recorder.updates.isEmpty)
    }

    @Test("Adding a user grants read and clears the picker")
    func shareAddUser() async throws {
        let recorder = ActionsRecorder()
        let actions = makeActions(recorder)
        actions.startShare(chat)
        let sharing = actions.sharing!
        await sharing.load()
        let member = decodeFixture(OrganizationMemberWithUserData.self, memberObject(id: "u2"))
        sharing.selection = .user(member)
        sharing.addSelection()
        await waitFor { sharing.selection == nil }
        let request = try #require(recorder.acl.first)
        #expect(request.userRoles == ["u2": .read])
        #expect(request.groupRoles == nil)
        #expect(actions.toast?.text == "Member added to chat.")
    }

    @Test("The link is the deployment's /agents/{id} page")
    func shareLink() {
        let actions = makeActions(ActionsRecorder())
        actions.startShare(chat)
        #expect(actions.sharing!.chatLink.absoluteString == "https://coder.example.com/agents/c1")
    }

    @Test("Only a successful archive clears the panel")
    func archivePanelCleanup() async {
        let recorder = ActionsRecorder()
        let actions = makeActions(recorder)
        var cleared: [String] = []
        actions.onArchived = { cleared.append($0) }
        recorder.failUpdate = true
        actions.archive(chat)
        await waitFor { actions.toast != nil }
        #expect(actions.toast?.style == .error)
        #expect(cleared.isEmpty)
        recorder.failUpdate = false
        actions.archive(chat)
        await waitFor { !cleared.isEmpty }
        #expect(cleared == [chat.id])
    }

    @Test("Archive and delete publishes the archived chat so the shell can leave it")
    func archiveAndDeletePublishesChat() async {
        let recorder = ActionsRecorder()
        let actions = makeActions(recorder) { _ in throw APIError.http(status: 404, response: nil, body: nil) }
        let chat = decodeFixture(Chat.self, chatObject(id: "c1", updatedAt: "2026-06-15T12:00:00Z", extra: ["workspace_id": "ws-1"]))
        #expect(actions.archivedAndDeletedChatID == nil)
        var cleared: [String] = []
        actions.onArchived = { cleared.append($0) }
        actions.requestArchiveAndDelete(chat)
        await waitFor { actions.archivedAndDeletedChatID != nil }
        #expect(actions.archivedAndDeletedChatID == "c1")
        #expect(cleared == [chat.id])
        #expect(recorder.updates.map(\.archived) == [true])
    }

    @Test("A notice says that the workspace of an archived chat goes too")
    func archiveAndDeleteNotice() async {
        let fixtures = ArchiveAndDeleteActionTests()
        let builds = [(number: 2, initiatorID: "me", createdAt: fixtures.after)]
        let actions = makeActions(ActionsRecorder(), deleteBuild: fixtures.makeBuilds(builds)[0])
        actions.confirmArchiveAndDelete(.init(chat: chat, workspace: fixtures.makeWorkspace(createdAt: fixtures.after, builds: builds)))
        await waitFor { actions.archivedAndDeletedChatID != nil }
        #expect(actions.toast?.text == "Chat archived")
        #expect(actions.toast?.description == "ws is being deleted.")
    }

    @Test("Moving a pinned chat sends the place of the chat it moves to")
    func movePinned() async {
        let recorder = ActionsRecorder()
        let actions = makeActions(recorder)
        let pins = (1...3).map { n in
            decodeFixture(Chat.self, chatObject(id: "c\(n)", updatedAt: "2026-06-15T12:00:00Z", extra: ["pin_order": n]))
        }
        actions.cache.observe(InfiniteQueryDefinition<[Chat]>(
            key: .chatList(ChatListParams(sources: [.createdByMe])),
            initialPageParam: 0,
            nextPageParam: { _, _ in nil },
            fetchPage: { _ in pins }
        ))
        await waitFor { actions.cache.findChatInListCaches("c1") != nil }
        actions.movePinned(pins[2], to: "c1")
        await waitFor { recorder.updates.count == 1 }
        #expect(recorder.updates.map(\.pinOrder) == [1])
    }

    private func memberObject(id: String) -> [String: Any] {
        [
            "user_id": id, "organization_id": "6f1c2a0e-0000-4000-8000-0000000000a0",
            "created_at": "2026-06-01T00:00:00Z", "updated_at": "2026-06-01T00:00:00Z",
            "roles": [], "global_roles": [], "username": "pat", "name": "Pat", "email": "pat@example.com",
            "avatar_url": "", "status": "active", "login_type": "password", "last_seen_at": "2026-06-01T00:00:00Z",
            "is_service_account": false, "user_created_at": "2026-06-01T00:00:00Z",
            "user_updated_at": "2026-06-01T00:00:00Z", "has_ai_seat": true,
        ]
    }
}
