import AgentsFeature
import CoderAPI
import CoderModels
import Foundation
import Testing

@testable import AgentsFeature

@Suite("Archive and delete resolution (agentWorkspaceUtils.ts)")
struct ArchiveAndDeleteActionTests {
    let chatCreatedAt = "2026-06-15T11:00:00Z"
    let before = "2026-06-14T00:00:00Z"
    let after = "2026-06-16T00:00:00Z"
    let prebuildsUserID = ArchiveAndDeleteAction.prebuildsSystemUserID

    private func ts(_ string: String) -> Timestamp {
        Timestamp(rfc3339: string)!
    }

    // MARK: Fixtures

    /// One `WorkspaceBuild` with only the fields the resolution reads plus
    /// the required envelope.
    private func buildObject(number: Int, initiatorID: String, createdAt: String) -> [String: Any] {
        [
            "id": "build-\(number)",
            "created_at": createdAt,
            "updated_at": createdAt,
            "workspace_id": "ws-1",
            "workspace_name": "ws",
            "workspace_owner_id": "me",
            "workspace_owner_name": "Me",
            "template_version_id": "tv-1",
            "template_version_name": "v1",
            "build_number": number,
            "transition": "start",
            "initiator_id": initiatorID,
            "initiator_name": "Initiator",
            "job": [
                "id": "job-\(number)",
                "created_at": createdAt,
                "status": "succeeded",
                "file_id": "file-1",
                "tags": [String: String](),
                "queue_position": 0,
                "queue_size": 0,
                "organization_id": "6f1c2a0e-0000-4000-8000-0000000000a0",
                "initiator_id": initiatorID,
                "input": [String: Any](),
                "type": "workspace_build",
                "metadata": [
                    "template_version_name": "",
                    "template_id": "",
                    "template_name": "",
                    "template_display_name": "",
                    "template_icon": "",
                ],
                "logs_overflowed": false,
            ],
            "reason": "initiator",
            "resources": [
                [
                    "id": "resource-1",
                    "created_at": createdAt,
                    "job_id": "job-\(number)",
                    "workspace_transition": "start",
                    "type": "compute",
                    "name": "main",
                    "hide": false,
                    "icon": "",
                    "daily_cost": 0,
                ],
            ],
            "status": "succeeded",
            "daily_cost": 0,
        ]
    }

    private func workspaceObject(createdAt: String, builds: [[String: Any]]) -> [String: Any] {
        [
            "id": "ws-1",
            "created_at": createdAt,
            "updated_at": createdAt,
            "owner_id": "me",
            "owner_name": "Me",
            "owner_avatar_url": "",
            "organization_id": "6f1c2a0e-0000-4000-8000-0000000000a0",
            "organization_name": "Coder",
            "template_id": "t-1",
            "template_name": "template",
            "template_display_name": "Template",
            "template_icon": "",
            "template_allow_user_cancel_workspace_jobs": true,
            "template_active_version_id": "tv-1",
            "template_require_active_version": false,
            "template_use_classic_parameter_flow": false,
            "latest_build": builds.first ?? buildObject(number: 1, initiatorID: "me", createdAt: createdAt),
            "outdated": false,
            "name": "ws",
            "last_used_at": createdAt,
            "health": ["healthy": true, "failing_agents": [String]()],
            "automatic_updates": "never",
            "allow_renames": true,
            "favorite": false,
            "is_prebuild": false,
        ]
    }

    private func makeBuilds(_ builds: [(number: Int, initiatorID: String, createdAt: String)]) -> [WorkspaceBuild] {
        builds.map { decodeFixture(WorkspaceBuild.self, buildObject(number: $0.number, initiatorID: $0.initiatorID, createdAt: $0.createdAt)) }
    }

    private func makeWorkspace(createdAt: String, builds: [(number: Int, initiatorID: String, createdAt: String)]) -> Workspace {
        let objects = builds.map { buildObject(number: $0.number, initiatorID: $0.initiatorID, createdAt: $0.createdAt) }
        return decodeFixture(Workspace.self, workspaceObject(createdAt: createdAt, builds: objects))
    }

    // MARK: Workspace lookup

    @Test("A missing workspace archives only, for 404 and 410")
    func lookupNotFound() async throws {
        for status in [404, 410] {
            let result = try await ArchiveAndDeleteAction.resolve(
                workspace: { throw APIError.http(status: status, response: nil, body: nil) },
                builds: { fatalError("builds must not run when the lookup fails") },
                chatCreatedAt: ts(chatCreatedAt)
            )
            #expect(result.action == .archiveOnly)
            #expect(result.workspace == nil)
        }
    }

    @Test("A lookup error other than 404 or 410 rethrows")
    func lookupRethrows() async {
        do {
            _ = try await ArchiveAndDeleteAction.resolve(
                workspace: { throw APIError.http(status: 500, response: nil, body: nil) },
                builds: { [] },
                chatCreatedAt: ts(chatCreatedAt)
            )
            Issue.record("resolve should rethrow the lookup error")
        } catch {
            #expect((error as? APIError)?.status == 500)
        }
    }

    @Test("isWorkspaceNotFound matches only 404 and 410")
    func notFoundStatuses() {
        #expect(isWorkspaceNotFound(APIError.http(status: 404, response: nil, body: nil)))
        #expect(isWorkspaceNotFound(APIError.http(status: 410, response: nil, body: nil)))
        #expect(!isWorkspaceNotFound(APIError.http(status: 500, response: nil, body: nil)))
        #expect(!isWorkspaceNotFound(APIError.transport(code: 404, description: "offline")))
    }

    // MARK: Pre-existing workspace

    @Test("A workspace acquired at or after the chat proceeds, before it confirms")
    func workspaceAcquisition() async throws {
        let equal = makeWorkspace(createdAt: chatCreatedAt, builds: [(1, "me", chatCreatedAt)])
        let acquired = try await ArchiveAndDeleteAction.resolve(
            workspace: { equal },
            builds: { self.makeBuilds([(1, "me", self.chatCreatedAt)]) },
            chatCreatedAt: ts(chatCreatedAt)
        )
        #expect(acquired.action == .proceed)

        let later = makeWorkspace(createdAt: after, builds: [(1, "me", after)])
        let laterResult = try await ArchiveAndDeleteAction.resolve(
            workspace: { later },
            builds: { self.makeBuilds([(1, "me", self.after)]) },
            chatCreatedAt: ts(chatCreatedAt)
        )
        #expect(laterResult.action == .proceed)

        let earlier = makeWorkspace(createdAt: before, builds: [(1, "me", before)])
        let earlierResult = try await ArchiveAndDeleteAction.resolve(
            workspace: { earlier },
            builds: { self.makeBuilds([(1, "me", self.before)]) },
            chatCreatedAt: ts(chatCreatedAt)
        )
        #expect(earlierResult.action == .confirm)
    }

    // MARK: Prebuilds

    @Test("A claimed prebuild proceeds when build 2 lands after the chat")
    func claimedPrebuild() async throws {
        let workspace = makeWorkspace(
            createdAt: before,
            builds: [(1, prebuildsUserID, before), (2, "me", after)]
        )
        let result = try await ArchiveAndDeleteAction.resolve(
            workspace: { workspace },
            builds: { self.makeBuilds([(1, self.prebuildsUserID, self.before), (2, "me", self.after)]) },
            chatCreatedAt: ts(chatCreatedAt)
        )
        #expect(result.action == .proceed)
    }

    @Test("A claimed prebuild confirms when build 2 still predates the chat")
    func claimedPrebuildBeforeChat() async throws {
        let workspace = makeWorkspace(
            createdAt: before,
            builds: [(1, prebuildsUserID, before), (2, "me", "2026-06-15T10:00:00Z")]
        )
        let result = try await ArchiveAndDeleteAction.resolve(
            workspace: { workspace },
            builds: { self.makeBuilds([(1, self.prebuildsUserID, self.before), (2, "me", "2026-06-15T10:00:00Z")]) },
            chatCreatedAt: ts(chatCreatedAt)
        )
        #expect(result.action == .confirm)
    }

    @Test("An unclaimed prebuild confirms")
    func unclaimedPrebuild() async throws {
        let workspace = makeWorkspace(createdAt: before, builds: [(1, "me", before), (2, prebuildsUserID, after)])
        let noBuildOne = try await ArchiveAndDeleteAction.resolve(
            workspace: { workspace },
            builds: { self.makeBuilds([(2, self.prebuildsUserID, self.after)]) },
            chatCreatedAt: ts(chatCreatedAt)
        )
        #expect(noBuildOne.action == .confirm)

        let otherInitiator = try await ArchiveAndDeleteAction.resolve(
            workspace: { workspace },
            builds: { self.makeBuilds([(1, "me", self.before), (2, self.prebuildsUserID, self.after)]) },
            chatCreatedAt: ts(chatCreatedAt)
        )
        #expect(otherInitiator.action == .confirm)
    }

    // MARK: Edge cases

    @Test("A chat without a created timestamp confirms without reading builds")
    func missingChatTimestamp() async throws {
        let workspace = makeWorkspace(createdAt: chatCreatedAt, builds: [(1, "me", chatCreatedAt)])
        let result = try await ArchiveAndDeleteAction.resolve(
            workspace: { workspace },
            builds: { fatalError("builds must not run without a chat timestamp") },
            chatCreatedAt: nil
        )
        #expect(result.action == .confirm)
        #expect(result.workspace?.id == "ws-1")
    }
}