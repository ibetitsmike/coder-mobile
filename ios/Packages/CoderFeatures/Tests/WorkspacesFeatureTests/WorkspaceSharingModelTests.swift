import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import PortsFeature
import Testing
@testable import WorkspacesFeature

/// The server's ACL: each update applies its role maps, `.none` removing.
final class ServerACL: @unchecked Sendable {
    private let lock = NSLock()
    private var value: WorkspaceACL
    private var updates: [UpdateWorkspaceACL] = []
    var failure: (any Error)?

    init(_ acl: WorkspaceACL) { value = acl }

    var acl: WorkspaceACL { lock.withLock { value } }
    var requests: [UpdateWorkspaceACL] { lock.withLock { updates } }

    func apply(_ request: UpdateWorkspaceACL) throws {
        try lock.withLock {
            updates.append(request)
            if let failure { throw failure }
            for (id, role) in request.userRoles ?? [:] {
                value.users.removeAll { $0.id == id }
                if role != .none { value.users.append(WorkspaceUser(id: id, username: id, role: role)) }
            }
            for (id, role) in request.groupRoles ?? [:] {
                value.groups.removeAll { $0.id == id }
                if role != .none { value.groups.append(sharingGroup(id, role: role)) }
            }
        }
    }
}

func sharingGroup(_ id: String, role: WorkspaceRole = .use) -> WorkspaceGroup {
    WorkspaceGroup(
        id: id, name: id, displayName: "", organizationID: "o", members: [], totalMemberCount: 3,
        avatarURL: "", quotaAllowance: 0, source: .user, organizationName: "coder", organizationDisplayName: "Coder", role: role
    )
}

func orgGroup(_ id: String, displayName: String = "") -> Group {
    Group(
        id: id, name: id, displayName: displayName, organizationID: "o", members: [], totalMemberCount: 3,
        avatarURL: "", quotaAllowance: 0, source: .user, organizationName: "coder", organizationDisplayName: "Coder"
    )
}

func orgMember(_ id: String, username: String) throws -> OrganizationMemberWithUserData {
    try decodeJSON(OrganizationMemberWithUserData.self, [
        "user_id": id, "organization_id": "o", "created_at": "2026-11-18T08:02:14Z", "updated_at": "2026-11-18T08:02:14Z",
        "roles": [], "username": username, "email": "\(username)@example.com", "status": "active", "login_type": "password",
        "user_created_at": "2026-11-18T08:02:14Z", "user_updated_at": "2026-11-18T08:02:14Z", "global_roles": [], "has_ai_seat": false,
    ])
}

@MainActor
@Suite("Workspace sharing")
struct WorkspaceSharingModelTests {
    let ada = WorkspaceUser(id: "u-ada", username: "ada", role: .use)

    func sharing(
        _ server: ServerACL,
        access: WorkspaceSharingAccess = .manage,
        log: CallLog = CallLog(),
        gate: AsyncStream<Void>? = nil,
        settings: @escaping @Sendable () throws -> WorkspaceSharingSettings = { WorkspaceSharingSettings(sharingDisabled: false) }
    ) throws -> WorkspaceSharingModel {
        var service = WorkspacesService(workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) }, workspace: { _, _ in throw URLError(.badURL) })
        service.acl = { _ in
            log.append("acl")
            return server.acl
        }
        service.updateACL = { _, request in
            log.append("update")
            if let gate { for await _ in gate { break } }
            try server.apply(request)
        }
        service.sharingSettings = { _ in
            log.append("settings")
            return try settings()
        }
        service.members = { _ in [try orgMember("u-ada", username: "ada"), try orgMember("u-bob", username: "bob")] }
        service.groups = { _ in [orgGroup("g-eng", displayName: "Engineering"), orgGroup("g-ops")] }
        let model = WorkspaceSharingModel(workspace: try Fixture.workspace(), access: access, service: service, cache: QueryCache())
        model.start()
        return model
    }

    @Test("Removing a member warns about the restart and announces the web's wording")
    func removeWarns() async throws {
        let server = ServerACL(WorkspaceACL(users: [ada], groups: []))
        let model = try sharing(server)
        await until { model.acl != nil }

        await model.remove(ada)

        #expect(server.requests == [UpdateWorkspaceACL(userRoles: ["u-ada": WorkspaceRole.none])])
        #expect(model.acl?.users.isEmpty == true)
        #expect(model.isEmpty)
        #expect(model.hasRemovedMember)
        #expect(model.announcement?.text == "\"ada\" removed successfully.")
    }

    @Test("Any later add clears the restart warning and resets the picker")
    func addClearsWarning() async throws {
        let server = ServerACL(WorkspaceACL(users: [ada], groups: [sharingGroup("g-ops")]))
        let model = try sharing(server)
        await until { model.acl != nil }
        await model.remove(sharingGroup("g-ops"))
        #expect(model.hasRemovedMember)
        #expect(model.announcement?.text == "Group \"g-ops\" removed successfully.")

        await model.options.load()
        let eng = try #require(model.options.matching("", excluding: model.excludedTargetIDs).first { $0.id == "g-eng" })
        model.selection = eng
        model.newRole = .admin
        await model.add()

        #expect(server.requests.last == UpdateWorkspaceACL(groupRoles: ["g-eng": .admin]))
        #expect(!model.hasRemovedMember)
        #expect(model.selection == nil)
        #expect(model.newRole == .use)
        #expect(model.announcement?.text == "Group \"g-eng\" added to workspace successfully.")
        #expect(model.acl?.groups.map(\.id) == ["g-eng"])
    }

    @Test("Options list groups before members and leave out everyone already shared with")
    func optionsExcludeACL() async throws {
        let server = ServerACL(WorkspaceACL(users: [ada], groups: [sharingGroup("g-ops")]))
        let model = try sharing(server)
        await until { model.acl != nil }
        await model.options.load()

        #expect(model.options.matching("", excluding: model.excludedTargetIDs).map(\.id) == ["g-eng", "u-bob"])
        #expect(model.options.matching(" ENGIN ", excluding: model.excludedTargetIDs).map(\.id) == ["g-eng"])
        #expect(model.options.matching("bob@example", excluding: model.excludedTargetIDs).map(\.id) == ["u-bob"])
    }

    @Test("A role change announces the member, a group's names the role")
    func roleChange() async throws {
        let server = ServerACL(WorkspaceACL(users: [ada], groups: [sharingGroup("g-ops")]))
        let model = try sharing(server)
        await until { model.acl != nil }

        await model.setRole(.use, for: ada)
        #expect(server.requests.isEmpty)

        await model.setRole(.admin, for: ada)
        #expect(model.announcement?.text == "\"ada\" role updated successfully.")
        await model.setRole(.admin, for: sharingGroup("g-ops"))
        #expect(model.announcement?.text == "Group role \"admin\" updated successfully.")
        #expect(model.acl?.users.first?.role == .admin)
        #expect(!model.hasRemovedMember)
    }

    @Test("A failed change shows its error, keeps the list and announces nothing")
    func failure() async throws {
        let server = ServerACL(WorkspaceACL(users: [ada], groups: []))
        server.failure = APIError.http(status: 403, response: APIErrorResponse(message: "Workspace sharing is disabled for this organization."), body: nil)
        let model = try sharing(server)
        await until { model.acl != nil }

        await model.remove(ada)

        #expect(model.mutationErrorText?.title == "Workspace sharing is disabled for this organization.")
        #expect(model.announcement == nil)
        #expect(!model.hasRemovedMember)
        #expect(!model.isChangePending)
        #expect(model.acl?.users == [ada])
    }

    @Test("Sharing turned off for the organization loads as disabled")
    func disabled() async throws {
        let model = try sharing(ServerACL(WorkspaceACL(users: [ada], groups: [])), settings: { WorkspaceSharingSettings(sharingDisabled: true) })
        await until { model.settings != nil }
        #expect(model.settings?.sharingDisabled == true)
    }

    @Test("A failed settings fetch shows its error until Retry loads it")
    func settingsRetry() async throws {
        let log = CallLog()
        let model = try sharing(ServerACL(WorkspaceACL(users: [], groups: [])), log: log, settings: {
            if log.calls.filter({ $0 == "settings" }).count == 1 { throw APIError.http(status: 500, response: nil, body: nil) }
            return WorkspaceSharingSettings(sharingDisabled: false)
        })
        await until { model.settingsState.error != nil }
        #expect(model.settings == nil)

        await model.retrySettings()

        #expect(model.settings?.sharingDisabled == false)
        #expect(model.settingsState.error == nil)
    }

    @Test("An ACL with no users or groups is empty")
    func empty() async throws {
        let model = try sharing(ServerACL(WorkspaceACL(users: [], groups: [])))
        await until { model.acl != nil }
        #expect(model.isEmpty)
    }

    @Test("Adding a user sends its user role and refetches the list")
    func addUser() async throws {
        let log = CallLog()
        let server = ServerACL(WorkspaceACL(users: [], groups: []))
        let model = try sharing(server, log: log)
        await until { model.acl != nil }
        await model.options.load()
        model.selection = model.options.matching("bob", excluding: model.excludedTargetIDs).first
        model.newRole = .admin

        await model.add()

        #expect(server.requests == [UpdateWorkspaceACL(userRoles: ["u-bob": .admin])])
        #expect(log.calls.filter { $0 != "settings" }.suffix(2) == ["update", "acl"])
        #expect(model.acl?.users.map(\.id) == ["u-bob"])
        #expect(model.announcement?.text == "\"bob\" added to workspace successfully.")
    }

    @Test("A second change while one saves sends nothing")
    func oneAtATime() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        let log = CallLog()
        let server = ServerACL(WorkspaceACL(users: [ada], groups: [sharingGroup("g-ops")]))
        let model = try sharing(server, log: log, gate: gate)
        await until { model.acl != nil }

        let first = Task { await model.remove(ada) }
        await until { model.pendingPrincipalID == "u-ada" && log.calls.contains("update") }
        #expect(!model.canAdd)
        await model.remove(sharingGroup("g-ops"))
        await model.setRole(.admin, for: sharingGroup("g-ops"))
        #expect(log.calls.filter { $0 == "update" }.count == 1)

        open.yield()
        await first.value
        #expect(server.requests == [UpdateWorkspaceACL(userRoles: ["u-ada": WorkspaceRole.none])])
        #expect(!model.isChangePending)
    }

    @Test("Changing your own role shows the server's message inline")
    func ownRole() async throws {
        let server = ServerACL(WorkspaceACL(users: [ada], groups: []))
        server.failure = APIError.http(status: 400, response: APIErrorResponse(message: "You cannot change your own workspace sharing role."), body: nil)
        let model = try sharing(server)
        await until { model.acl != nil }

        await model.setRole(.admin, for: ada)

        #expect(model.mutationErrorText?.title == "You cannot change your own workspace sharing role.")
        #expect(model.acl?.users.first?.role == .use)
        #expect(model.announcement == nil)

        server.failure = nil
        await model.setRole(.admin, for: ada)
        #expect(model.mutationErrorText == nil)
    }

    @Test("View access sends no changes")
    func viewOnly() async throws {
        let server = ServerACL(WorkspaceACL(users: [ada], groups: []))
        let model = try sharing(server, access: .view)
        await until { model.acl != nil }
        await model.options.load()
        model.selection = model.options.matching("", excluding: model.excludedTargetIDs).first

        #expect(!model.canAdd)
        await model.add()
        await model.remove(ada)
        await model.setRole(.admin, for: ada)
        #expect(server.requests.isEmpty)
    }
}

/// Who sees the share entry (DECISIONS P23).
@MainActor
@Suite("Workspace sharing access")
struct WorkspaceSharingAccessTests {
    func detail(permissions: AuthorizationResponse, settings: @escaping @Sendable () throws -> WorkspaceSharingSettings, log: CallLog) throws -> WorkspaceDetailModel {
        let workspace = try Fixture.workspace()
        var service = WorkspacesService(workspaces: { _, _, _ in WorkspacesResponse(workspaces: [workspace], count: 1) }, workspace: { _, _ in workspace })
        service.permissions = { _ in permissions }
        service.sharingSettings = { _ in
            log.append("settings")
            return try settings()
        }
        let actions = WorkspaceActionsModel(cache: QueryCache(), service: service, deploymentURL: URL(string: "https://coder.example.com")!, isOwner: false, sleep: { _ in })
        return WorkspaceDetailModel(
            ownerName: workspace.ownerName, workspaceName: workspace.name, actions: actions, service: service, canUseAgents: false, portPreferences: .inMemory(),
            sleep: { duration in if duration > .seconds(1) { try await Task.sleep(for: .seconds(3600)) } }
        )
    }

    @Test("A sharer manages without the detail loading the setting")
    func sharer() async throws {
        let log = CallLog()
        let model = try detail(permissions: ["readWorkspace": true, "shareWorkspace": true], settings: { WorkspaceSharingSettings(sharingDisabled: true) }, log: log)
        model.start()
        defer { model.stop() }
        await until { model.sharingAccess == .manage }
        try await Task.sleep(for: .milliseconds(20))
        #expect(log.calls.isEmpty)

        model.showSharing()
        #expect(model.sharing?.canManage == true)
    }

    @Test("A reader gets View access once the setting allows sharing")
    func readerEnabled() async throws {
        let model = try detail(permissions: ["readWorkspace": true], settings: { WorkspaceSharingSettings(sharingDisabled: false) }, log: CallLog())
        model.start()
        defer { model.stop() }
        await until { model.sharingAccess == .view }

        model.showSharing()
        #expect(model.sharing?.canManage == false)
    }

    @Test("A reader gets no entry when sharing is off or the setting fails to load", arguments: [true, false])
    func readerHidden(disabled: Bool) async throws {
        let log = CallLog()
        let model = try detail(
            permissions: ["readWorkspace": true],
            settings: {
                if disabled { return WorkspaceSharingSettings(sharingDisabled: true) }
                throw APIError.http(status: 404, response: APIErrorResponse(message: "Route not found."), body: nil)
            },
            log: log
        )
        model.start()
        defer { model.stop() }
        await until { !log.calls.isEmpty && model.permissions != nil }
        try await Task.sleep(for: .milliseconds(20))
        #expect(model.sharingAccess == nil)

        model.showSharing()
        #expect(model.sharing == nil)
    }
}
