import CoderAuth
import CoderModels
import CoderTestSupport
import Foundation
import Synchronization
import Testing
@testable import WorkspacesFeature

struct PlainCopyKeyStore: CopyKeyStore {
    func wrap(_ dataKey: Data, folder: String) throws -> Data { dataKey }
    func unwrap(_ wrapped: Data, folder: String) throws -> Data { wrapped }
    func delete(folder: String) throws {}
    func folders() throws -> [String] { [] }
}

func makeCopies() throws -> (SavedCopies, URL) {
    let folder = FileManager.default.temporaryDirectory
        .appendingPathComponent("saved-workspaces-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let copies = SavedCopies(
        directory: folder, keyStore: PlainCopyKeyStore(), build: "1", isLocked: { false }
    )
    copies.open()
    return (copies, folder)
}

private func secretResponse() throws -> (WorkspacesResponse, [String]) {
    let data = try Data(contentsOf: Fixture.root.appending(path: "contracts/saved-chat.json"))
    let fixture = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let fields = try #require(fixture["workspace_fields"] as? [String: Any])
    let values = try #require(fields["never_saved_values"] as? [String])
    var workspace = try Fixture.workspace()
    var resource = try #require(workspace.latestBuild.resources.first)
    var agent = try #require(resource.agents?.first)
    agent.environmentVariables = ["TOKEN": values[0]]
    agent.scripts[0].script = values[1]
    agent.apps = [try decodeJSON(WorkspaceApp.self, [
        "id": "app-1", "url": values[3], "command": values[4], "external": false,
        "slug": "app", "subdomain": false, "sharing_level": "owner", "health": "healthy",
        "hidden": false, "open_in": "tab", "statuses": [],
    ])]
    resource.metadata = [try decodeJSON(WorkspaceResourceMetadata.self, [
        "key": "secret", "value": values[2], "sensitive": true,
    ])]
    resource.agents = [agent]
    workspace.latestBuild.resources[0] = resource
    return (WorkspacesResponse(workspaces: [workspace], count: 1), values)
}

private func isEmpty(_ value: Any) -> Bool {
    if value is NSNull { return true }
    if let string = value as? String { return string.isEmpty }
    if let number = value as? NSNumber { return number.doubleValue == 0 }
    if let array = value as? [Any] { return array.isEmpty }
    if let object = value as? [String: Any] { return object.isEmpty }
    return false
}

private func collectKeys(_ value: Any, into keys: inout Set<String>) {
    if let object = value as? [String: Any] {
        for (key, value) in object {
            if !isEmpty(value) { keys.insert(key) }
            collectKeys(value, into: &keys)
        }
    } else if let array = value as? [Any] {
        for value in array { collectKeys(value, into: &keys) }
    }
}

@Suite struct SavedWorkspaceListTests {
    @Test func savedWorkspacesHaveNoSecrets() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (response, values) = try secretResponse()
        let list = SavedWorkspaceList(copies: copies)
        await list.save(response)
        let copy = try #require(await copies.read("workspaces"))
        let text = String(decoding: copy.data, as: UTF8.self)
        for value in values { #expect(!text.contains(value)) }
    }

    @Test func onlyKnownFieldsHaveValues() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let (response, _) = try secretResponse()
        await SavedWorkspaceList(copies: copies).save(response)
        let copy = try #require(await copies.read("workspaces"))
        var keys: Set<String> = []
        collectKeys(try JSONSerialization.jsonObject(with: copy.data), into: &keys)
        // A new field of the server's answer fails here until somebody decides if it may be saved.
        let allowed: Set<String> = [
            "agents", "allow_renames", "api_version", "architecture", "automatic_updates", "autostart_schedule", "build_number",
            "canceled_at", "changed_at", "changed_by", "completed_at", "connection_timeout_seconds", "count", "created_at",
            "daily_cost", "deadline", "deadline_change", "deleting_at", "disconnected_at", "dormant_at", "error", "error_code",
            "failing_agents", "favorite", "first_connected_at", "has_external_agent", "health", "healthy", "hide", "icon",
            "id", "initiator_id", "initiator_name", "input", "is_prebuild", "job", "job_id", "last_connected_at", "last_used_at",
            "latest_build", "lifecycle_state", "logs_length", "logs_overflowed", "max_deadline", "metadata", "name",
            "next_start_at", "operating_system", "organization_id", "organization_name", "outdated", "owner_avatar_url", "owner_id",
            "owner_name", "parent_id", "queue_position", "queue_size", "ready_at", "reason", "resource_id", "resources", "sources",
            "started_at", "startup_script_behavior", "status", "subsystems", "template_active_version_id",
            "template_allow_user_cancel_workspace_jobs", "template_display_name", "template_icon", "template_id", "template_loaded",
            "template_name", "template_require_active_version", "template_use_classic_parameter_flow", "template_version_id",
            "template_version_name", "template_version_preset_id", "transition", "ttl_ms", "type", "updated_at", "version",
            "workspace_build_id", "workspace_build_transition", "workspace_id", "workspace_name", "workspace_owner_avatar_url",
            "workspace_owner_id", "workspace_owner_name", "workspace_transition", "workspaces",
        ]
        #expect(keys.isSubset(of: allowed))
    }

    @Test func aSavedPageComesBack() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let response = WorkspacesResponse(workspaces: [try Fixture.workspace()], count: 1)
        let list = SavedWorkspaceList(copies: copies)
        let before = Date().timeIntervalSince1970.rounded(.down) - 1
        await list.save(response)
        let after = Date().timeIntervalSince1970.rounded(.down) + 1
        let page = try #require(await list.load())
        #expect(page.response.workspaces.map(\.id) == response.workspaces.map(\.id))
        #expect(page.response.workspaces.map(\.name) == response.workspaces.map(\.name))
        #expect(page.response.workspaces.map(\.latestBuild.status) == response.workspaces.map(\.latestBuild.status))
        #expect(page.response.count == response.count)
        let savedAgents = response.workspaces.flatMap { $0.latestBuild.resources }.flatMap { $0.agents ?? [] }.map(\.name)
        let loadedAgents = page.response.workspaces.flatMap { $0.latestBuild.resources }.flatMap { $0.agents ?? [] }.map(\.name)
        #expect(loadedAgents == savedAgents)
        // Allow the store's millisecond rounding at a second boundary.
        let confirmed = page.confirmedAt.timeIntervalSince1970.rounded(.down)
        #expect(confirmed >= before && confirmed <= after)
    }

    @Test func loadWaitsForTheStore() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let response = WorkspacesResponse(workspaces: [try Fixture.workspace()], count: 1)
        await SavedWorkspaceList(copies: copies).save(response)
        await copies.close().value
        let second = SavedCopies(
            directory: folder, keyStore: PlainCopyKeyStore(), build: "1", isLocked: { false }
        )
        let task = Task { await SavedWorkspaceList(copies: second).load() }
        try await Task.sleep(for: .milliseconds(50))
        second.open()
        let page = try #require(await task.value)
        #expect(page.response.workspaces.map(\.id) == response.workspaces.map(\.id))
    }

    @Test func savesOnceAMinute() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        let date = Date(timeIntervalSince1970: (Date.now.timeIntervalSince1970 - 3600).rounded(.down))
        let clock = Mutex(date)
        let list = SavedWorkspaceList(copies: copies, now: { clock.withLock { $0 } })
        let first = WorkspacesResponse(workspaces: [try Fixture.workspace { $0.name = "first" }], count: 1)
        let second = WorkspacesResponse(workspaces: [try Fixture.workspace { $0.name = "second" }], count: 1)
        await list.save(first)
        clock.withLock { $0 += 59 }
        await list.save(second)
        var page = try #require(await list.load())
        #expect(page.response.workspaces.map(\.name) == ["first"])
        clock.withLock { $0 += 1 }
        await list.save(second)
        page = try #require(await list.load())
        #expect(page.response.workspaces.map(\.name) == ["second"])
    }

    @Test func aBrokenFileIsDeleted() async throws {
        let (copies, folder) = try makeCopies()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(await copies.write("workspaces", Data("no json".utf8)))
        let page = await SavedWorkspaceList(copies: copies).load()
        #expect(page == nil)
        let copy = await copies.read("workspaces")
        #expect(copy == nil)
    }
}
