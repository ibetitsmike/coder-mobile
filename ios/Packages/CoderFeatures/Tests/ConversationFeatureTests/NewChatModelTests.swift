import CoderAPI
import CoderModels
import CoderTestSupport
import CoderVoice
import Foundation
import QueryCache
import Synchronization
import Testing
@testable import ConversationFeature

private let orgA = "10000035-0000-4000-8000-000000000053"
private let orgB = "5b7c1d2e-0000-4000-8000-0000000000b2"
private let runningWorkspace = "10000065-0000-4000-8000-000000000101"
private let stoppedWorkspace = "1000007d-0000-4000-8000-000000000125"

/// The new chat page's requests, recorded as wire bodies.
final class NewChatServer: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    private var failures: [String: any Error] = [:]
    private var uploadedFiles: [(name: String, mediaType: String, data: Data)] = []

    var calls: [String] { lock.withLock { recorded } }
    var uploads: [(name: String, mediaType: String, data: Data)] { lock.withLock { uploadedFiles } }

    func recordUpload(name: String, mediaType: String, data: Data) {
        lock.withLock { uploadedFiles.append((name, mediaType, data)) }
    }

    func fail(_ name: String, with error: any Error) { lock.withLock { failures[name] = error } }

    func handle(_ call: String, _ name: String) throws {
        try lock.withLock {
            recorded.append(call)
            if let error = failures[name] { throw error }
        }
    }
}

final class StorageAccessLog: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []

    var entries: [String] { lock.withLock { recorded } }

    func record(_ entry: String) { lock.withLock { recorded.append(entry) } }
}

@MainActor
final class NewChatFixture {
    let server = NewChatServer()
    let storage = DraftStorage.inMemory()
    /// Every key the model read or wrote.
    let storageAccess = StorageAccessLog()
    let cache = QueryCache()
    let service: NewChatService
    let model: NewChatModel
    private var runs: [Task<Void, Never>] = []
    private var organizationRun: Task<Void, Never>?

    init(
        organizations extra: [[String: Any]] = [],
        permitted: Set<String>? = nil,
        servers: [[String: Any]] = [],
        root: [String: Any] = ["mode": "chat_default", "model_config_id": "", "is_set": false],
        storage seed: [String: String] = [:],
        projects withProjects: Bool = false,
        dictation: (any DictationEngine)? = nil,
        skills: ComposerSlashService = ComposerSlashService(),
        entryProject: ChatProject? = nil,
        entitlements: Entitlements = .unlicensed,
        organizationsWait: (@Sendable () async -> Void)? = nil,
        entitlementsWait: (@Sendable () async -> Void)? = nil,
        preferences: @escaping @Sendable () async throws -> UserPreferenceSettings = { throw CancellationError() },
        createDelay: Duration? = nil,
        workspaces fetchWorkspaces: (@Sendable () async throws -> WorkspacesResponse)? = nil,
        mcpServers fetchServers: (@Sendable (String) async throws -> [MCPServerConfig])? = nil,
        modelOverrides fetchOverrides: (@Sendable (String) async throws -> UserChatPersonalModelOverridesResponse)? = nil,
        permittedOrganizations fetchPermitted: (@Sendable (AuthorizationCheck) async throws -> [Organization])? = nil,
        debugBuildID: String? = nil,
        linkPrompt: String? = nil,
        workspaceBuild: @escaping @Sendable (String) async throws -> WorkspaceBuild = { _ in throw CancellationError() },
        workspaceBuildLogs: @escaping @Sendable (String) async throws -> [ProvisionerJobLog] = { _ in throw CancellationError() },
        startWorkspace: @escaping @Sendable (String, String) async throws -> WorkspaceBuild = { _, _ in throw CancellationError() }
    ) throws {
        var organizations = try JSONSerialization.jsonObject(with: Fixture.data("organizations", "captured-local")) as! [[String: Any]]
        for org in extra {
            organizations.append(organizations[0].merging(["is_default": false]) { $1 }.merging(org) { $1 })
        }
        let orgs = try WireJSON.decoder.decode([Organization].self, from: JSONSerialization.data(withJSONObject: organizations))
        let workspaces = try Self.capturedWorkspaces()
        let catalog = try JSONSerialization.jsonObject(with: Fixture.data("chat-models", "captured-local")) as! [String: Any]
        let models = try WireJSON.decoder.decode(OrganizationChatModelsResponse.self, from: JSONSerialization.data(withJSONObject: catalog["body"]!))
        let mcp = try Self.mcpServers(servers)
        let overrides = try Self.overrides(root: root)
        let chat = try WireJSON.decoder.decode(Chat.self, from: Fixture.data("chat", "no-children"))
        let projectsBody = try JSONSerialization.jsonObject(with: Fixture.data("chat-projects", "captured-local")) as! [String: Any]
        let projects = withProjects ? try WireJSON.decoder.decode([ChatProject].self, from: JSONSerialization.data(withJSONObject: projectsBody["body"]!)) : []
        let workspaceUpload = try WireJSON.decoder.decode(UploadChatWorkspaceFileResponse.self, from: JSONSerialization.data(withJSONObject: [
            "path": "/home/coder/notes.zip", "name": "notes.zip", "size": 3, "media_type": "application/zip",
            "workspace_id": runningWorkspace,
        ]))
        let server = server
        let permitted = permitted ?? Set(orgs.map(\.id))
        for (key, value) in seed { storage.write(key, value) }
        service = NewChatService(
            organizations: {
                await organizationsWait?()
                return orgs
            },
            permittedOrganizations: { check in
                try server.handle("authcheck \(orgs.count)", "authcheck")
                if let fetchPermitted { return try await fetchPermitted(check) }
                return orgs.filter { permitted.contains($0.id) }
            },
            projects: { projects },
            workspaces: fetchWorkspaces ?? { workspaces },
            mcpServers: fetchServers ?? { _ in mcp },
            models: { organizationID in
                var catalog = models
                for index in catalog.models.indices { catalog.models[index].organizationID = organizationID }
                return catalog
            },
            modelOverrides: fetchOverrides ?? { _ in overrides },
            uploadFile: { _, name, mediaType, data in
                server.recordUpload(name: name, mediaType: mediaType, data: data)
                try server.handle("upload \(name)", "upload")
                return try WireJSON.decoder.decode(UploadChatFileResponse.self, from: Data(#"{"id":"file-1"}"#.utf8))
            },
            createChat: { request in
                if let createDelay { try await Task.sleep(for: createDelay) }
                try server.handle("create \(wireBody(request))", "create")
                return chat
            },
            uploadWorkspaceFile: { chatID, name, _, _, _ in
                try server.handle("workspaceUpload \(chatID) \(name)", "workspaceUpload")
                return workspaceUpload
            },
            sendMessage: { chatID, request in try server.handle("send \(chatID) \(wireBody(request))", "send") },
            archiveChat: { chatID in try server.handle("archive \(chatID)", "archive") },
            skills: skills,
            entitlements: {
                await entitlementsWait?()
                return entitlements
            },
            preferences: preferences,
            workspaceBuild: workspaceBuild,
            workspaceBuildLogs: workspaceBuildLogs,
            startWorkspace: startWorkspace
        )
        let inner = storage
        let access = storageAccess
        let spied = DraftStorage(
            read: { access.record("read \($0)"); return inner.read($0) },
            write: { access.record("write \($0)"); inner.write($0, $1) }
        )
        model = NewChatModel(
            service: service,
            cache: cache,
            storage: spied,
            entryProject: entryProject,
            debugBuildID: debugBuildID,
            linkPrompt: linkPrompt,
            dictationEngine: dictation,
            heldFilesInterval: .milliseconds(5)
        )
    }

    static func mcpServers(_ servers: [[String: Any]]) throws -> [MCPServerConfig] {
        try WireJSON.decoder.decode([MCPServerConfig].self, from: JSONSerialization.data(withJSONObject: servers.map(mcpServerJSON)))
    }

    static func overrides(root: [String: Any], enabled: Bool = true) throws -> UserChatPersonalModelOverridesResponse {
        try WireJSON.decoder.decode(UserChatPersonalModelOverridesResponse.self, from: JSONSerialization.data(withJSONObject: [
            "enabled": enabled,
            "root": ["context": "root"].merging(root) { $1 },
            "general": ["context": "general", "mode": "chat_default", "model_config_id": "", "is_set": false],
            "explore": ["context": "explore", "mode": "chat_default", "model_config_id": "", "is_set": false],
            "deployment_defaults": [
                "general": ["context": "general", "model_config_id": ""],
                "explore": ["context": "explore", "model_config_id": ""],
            ],
        ]))
    }

    static func capturedWorkspaces() throws -> WorkspacesResponse {
        try WireJSON.decoder.decode(WorkspacesResponse.self, from: Fixture.data("workspaces-owner-me", "captured-local"))
    }

    /// Runs the page's loads without waiting for the workspace list, and
    /// with `waitsForLists` false, for the organization's lists either.
    func startLoading(waitsForLists: Bool = true) async throws {
        let model = model
        runs.append(Task { await model.load() })
        try await until { model.isOrganizationSettled }
        organizationRun = Task { await model.loadOrganization() }
        if waitsForLists {
            try await until { !model.isOverridesUnresolved && !model.isMCPSelectionUnresolved }
        }
    }

    /// Runs the page's loads, as the view's tasks do, until the form is ready.
    func start() async throws {
        let model = model
        runs.append(Task { await model.load() })
        try await until { model.isOrganizationSettled }
        organizationRun = Task { await model.loadOrganization() }
        try await until { !model.isOverridesUnresolved && !model.isMCPSelectionUnresolved && !model.isWorkspacesLoading }
    }

    func stop() {
        runs.forEach { $0.cancel() }
        organizationRun?.cancel()
    }

    /// Restarts the organization's loads, as the view's `.task(id:)` does
    /// when the effective organization changes.
    func reloadOrganization() {
        organizationRun?.cancel()
        let model = model
        organizationRun = Task { await model.loadOrganization() }
    }

    func until(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<400 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("condition not met")
    }

    var createBody: String? {
        server.calls.first { $0.hasPrefix("create ") }.map { String($0.dropFirst("create ".count)) }
    }
}

private func mcpServerJSON(_ overrides: [String: Any]) -> [String: Any] {
    [
        "id": "s", "organization_id": orgA, "display_name": "Server", "slug": "server", "description": "", "icon_url": "",
        "transport": "streamable_http", "url": "https://mcp.example.com", "auth_type": "none", "availability": "default_off",
        "enabled": true, "model_intent": false, "allow_in_plan_mode": true, "auth_connected": false,
        "created_at": "2026-11-20T10:00:00Z", "updated_at": "2026-11-20T10:00:00Z",
    ].merging(overrides) { $1 }
}

@MainActor
@Suite("New chat page (docs/06 section 8)")
struct NewChatModelTests {
    @Test("A plain create sends the organization, text, default model, default-on servers and client type")
    func plainCreate() async throws {
        let fixture = try NewChatFixture(servers: [
            ["id": "forced", "availability": "force_on"],
            ["id": "on", "availability": "default_on"],
            ["id": "off", "availability": "default_off"],
            ["id": "disabled", "availability": "default_on", "enabled": false],
        ])
        try await fixture.start()
        defer { fixture.stop() }
        fixture.model.text = "Fix the quota endpoint"
        #expect(fixture.storage.read(NewChatModel.draftKey) == "Fix the quota endpoint")
        let chat = await fixture.model.send()
        #expect(chat != nil)
        #expect(fixture.createBody == #"{"client_type":"ui","content":[{"text":"Fix the quota endpoint","type":"text"}],"mcp_server_ids":["forced","on"],"model_config_id":"\#(glmID)","organization_id":"\#(orgA)","reasoning_effort":"high"}"#)
        #expect(!fixture.server.calls.contains { $0.hasPrefix("authcheck") })
        #expect(fixture.storage.read(NewChatModel.draftKey) == nil)
    }

    @Test("A create keeps the prompt on the closing page, with Send off and the draft not written again")
    func createKeepsThePrompt() async throws {
        let fixture = try NewChatFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        model.isPlanFirst = true
        model.attach(name: "log.txt", mediaType: "text/plain", size: 3) { _ in AttachmentBytes(data: Data("abc".utf8)) }
        try await fixture.until { model.attachments.first?.isUploaded == true }
        model.text = "Fix the quota endpoint"
        #expect(await model.send() != nil)
        #expect(model.text == "Fix the quota endpoint")
        #expect(model.attachments.count == 1)
        #expect(model.isPlanFirst)
        #expect(model.isSubmitting)
        #expect(!model.canSend)
        #expect(fixture.storage.read(NewChatModel.draftKey) == nil)
        model.text = "Fix the quota endpoint again"
        #expect(fixture.storage.read(NewChatModel.draftKey) == nil)
        #expect(await model.send() == nil)
        #expect(fixture.server.calls.filter { $0.hasPrefix("create ") }.count == 1)
    }

    @Test("A workspace whose template is unavailable is not offered, even when it was the stored choice")
    func templateUnavailable() async throws {
        var list = try NewChatFixture.capturedWorkspaces()
        let index = try #require(list.workspaces.firstIndex { $0.id == runningWorkspace })
        list.workspaces[index].templateLoaded = false
        let fixture = try NewChatFixture(storage: [NewChatModel.workspaceKey: runningWorkspace], workspaces: { [list] in list })
        try await fixture.start()
        defer { fixture.stop() }
        #expect(fixture.model.pickerWorkspaces.count == list.workspaces.count - 1)
        #expect(!fixture.model.workspaceOptions.contains { $0.id == runningWorkspace })
        #expect(fixture.model.selectedWorkspace == nil)
    }

    @Test("Plan first, a project, a workspace and an uploaded file all reach the body")
    func fullCreate() async throws {
        let fixture = try NewChatFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        model.isPlanFirst = true
        let workspace = try #require(model.workspaceOptions.first { $0.id == runningWorkspace })
        model.toggleWorkspace(workspace)
        #expect(fixture.storage.read(NewChatModel.workspaceKey) == runningWorkspace)
        model.attach(name: "log.txt", mediaType: "text/plain", size: 3) { _ in AttachmentBytes(data: Data("abc".utf8)) }
        try await fixture.until { model.attachments.first?.isUploaded == true }
        model.text = "Go"
        _ = await model.send()
        let body = try #require(fixture.createBody)
        #expect(body.contains(#""content":[{"text":"Go","type":"text"},{"file_id":"file-1","type":"file"}]"#))
        #expect(body.contains(#""plan_mode":"plan""#))
        #expect(body.contains(#""workspace_id":"\#(runningWorkspace)""#))
    }

    @Test("A workspace created from the picker is attached to the draft once the list has it")
    func attachesCreatedWorkspace() async throws {
        let full = try NewChatFixture.capturedWorkspaces()
        let created = try #require(full.workspaces.first { $0.id == runningWorkspace })
        let list = Mutex(WorkspacesResponse(workspaces: full.workspaces.filter { $0.id != created.id }, count: full.count - 1))
        let fixture = try NewChatFixture(workspaces: { list.withLock { $0 } })
        try await fixture.start()
        defer { fixture.stop() }
        fixture.model.text = "Fix the login"
        list.withLock { $0 = full }
        await fixture.model.attachCreatedWorkspace(created)
        #expect(fixture.model.selectedWorkspaceID == created.id)
        #expect(fixture.model.text == "Fix the login")
    }

    @Test("Choosing the selected workspace again clears it")
    func workspaceToggle() async throws {
        let fixture = try NewChatFixture(storage: [NewChatModel.workspaceKey: stoppedWorkspace])
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        #expect(model.selectedWorkspaceID == stoppedWorkspace)
        model.toggleWorkspace(try #require(model.selectedWorkspace))
        #expect(model.selectedWorkspaceID == nil)
        #expect(fixture.storage.read(NewChatModel.workspaceKey) == nil)
    }

    @Test("Attaching, changing and removing the workspace keeps the typed draft, and the send carries the last choice")
    func workspaceAttachChangeRemove() async throws {
        let fixture = try NewChatFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        model.text = "Keep this draft"
        let running = try #require(model.workspaceOptions.first { $0.id == runningWorkspace })
        let stopped = try #require(model.workspaceOptions.first { $0.id == stoppedWorkspace })

        model.toggleWorkspace(running)
        #expect(model.selectedWorkspace?.id == runningWorkspace)
        model.toggleWorkspace(stopped)
        #expect(model.selectedWorkspace?.id == stoppedWorkspace)
        #expect(fixture.storage.read(NewChatModel.workspaceKey) == stoppedWorkspace)
        model.toggleWorkspace(stopped)
        #expect(model.selectedWorkspace == nil)
        #expect(fixture.storage.read(NewChatModel.workspaceKey) == nil)
        #expect(model.text == "Keep this draft")

        model.toggleWorkspace(running)
        _ = await model.send()
        #expect(try #require(fixture.createBody).contains(#""workspace_id":"\#(runningWorkspace)""#))
    }

    @Test("A project page's New chat preselects its project, and another pick or none is what it sends", arguments: [1, nil])
    func entryProjectChanges(pick: Int?) async throws {
        let entry = try entryProject(organizationID: orgA)
        let fixture = try NewChatFixture(organizations: [["id": orgB, "name": "b"]], projects: true, entryProject: entry)
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        let projects = model.projectOptions
        #expect(projects.map(\.id).first == entry.id && projects.count == 2)
        #expect(model.showsProjectPicker && model.showsOrganizationPicker)
        #expect(model.selectedProject?.id == entry.id)
        #expect(model.effectiveOrganization?.id == orgA)
        model.selectProject(pick.map { projects[$0] })
        #expect(model.effectiveOrganization?.id == orgA)
        model.text = "Go"
        _ = await model.send()
        let body = try #require(fixture.createBody)
        if let pick {
            #expect(body.contains(#""project_id":"\#(projects[pick].id)""#))
        } else {
            #expect(!body.contains("project_id"))
        }
    }

    @Test("Changing organization from a project page drops its project and saves no default")
    func entryProjectOrganizationChange() async throws {
        let fixture = try NewChatFixture(organizations: [["id": orgB, "name": "b"]], projects: true, entryProject: try entryProject(organizationID: orgA))
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        model.requestOrganization(try #require(model.permittedOrganizations.first { $0.id == orgB }))
        #expect(model.effectiveOrganization?.id == orgB)
        #expect(model.selectedProject == nil)
        #expect(fixture.storage.read(NewChatModel.organizationKey) == nil)
    }

    @Test("A cached list shows at once and keeps the stored workspace while the stale list refetches")
    func cachedWorkspaces() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        let fixture = try NewChatFixture(storage: [NewChatModel.workspaceKey: runningWorkspace], workspaces: {
            for await _ in gate { break }
            throw CancellationError()
        })
        let captured = try NewChatFixture.capturedWorkspaces()
        fixture.cache.setData(.workspacesAll(q: "owner:me"), as: WorkspacesResponse.self) { _ in captured }
        fixture.cache.invalidate(.workspaceLists)
        try await fixture.startLoading()
        defer { fixture.stop() }
        let model = fixture.model
        #expect(fixture.cache.state(.workspacesAll(q: "owner:me")).isFetching)
        #expect(!model.isWorkspacesLoading)
        #expect(model.selectedWorkspaceID == runningWorkspace)
        #expect(!model.isInputDisabled)
    }

    @Test("A stored workspace is kept while the first load runs and dropped once a list without it arrives")
    func storedWorkspaceValidation() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        var captured = try NewChatFixture.capturedWorkspaces()
        captured.workspaces.removeAll { $0.id == runningWorkspace }
        let list = captured
        let fixture = try NewChatFixture(storage: [NewChatModel.workspaceKey: runningWorkspace], workspaces: {
            for await _ in gate { break }
            return list
        })
        try await fixture.startLoading()
        defer { fixture.stop() }
        let model = fixture.model
        #expect(model.isWorkspacesLoading)
        #expect(model.selectedWorkspaceID == runningWorkspace)
        #expect(model.isInputDisabled)
        open.yield()
        try await fixture.until { !model.isWorkspacesLoading }
        #expect(model.selectedWorkspaceID == nil)
        #expect(!model.isInputDisabled)
        #expect(fixture.storage.read(NewChatModel.workspaceKey) == runningWorkspace)

        let cached = try NewChatFixture(storage: [NewChatModel.workspaceKey: runningWorkspace])
        cached.cache.setData(.workspacesAll(q: "owner:me"), as: WorkspacesResponse.self) { _ in list }
        #expect(!cached.model.isWorkspacesLoading)
        #expect(cached.model.selectedWorkspaceID == nil)
    }

    @Test("Invalidating the workspace lists refetches the page's list")
    func workspacesInvalidation() async throws {
        let full = try NewChatFixture.capturedWorkspaces()
        var fewer = full
        fewer.workspaces.removeAll { $0.id == runningWorkspace }
        let attempts = FetchCount()
        let fixture = try NewChatFixture(workspaces: { [fewer] in
            await attempts.next() == 1 ? full : fewer
        })
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        #expect(model.workspaces?.count == full.workspaces.count)
        fixture.cache.invalidateWorkspaceListQueries()
        try await fixture.until { model.workspaces?.count == fewer.workspaces.count }
    }

    @Test("A failed load shows its error; a failed refetch keeps the list beside the error")
    func workspacesError() async throws {
        let failing = try NewChatFixture(workspaces: { throw URLError(.notConnectedToInternet) })
        try await failing.startLoading()
        defer { failing.stop() }
        try await failing.until { failing.model.workspacesError != nil }
        #expect(!failing.model.isWorkspacesLoading)
        #expect(failing.model.workspaces == nil)

        let stale = try NewChatFixture(workspaces: { throw URLError(.notConnectedToInternet) })
        let captured = try NewChatFixture.capturedWorkspaces()
        stale.cache.setData(.workspacesAll(q: "owner:me"), as: WorkspacesResponse.self) { _ in captured }
        stale.cache.invalidate(.workspaceLists)
        try await stale.startLoading()
        defer { stale.stop() }
        try await stale.until { stale.model.workspacesError != nil }
        #expect(stale.model.workspaces?.count == captured.workspaces.count)
    }

    @Test("Cached MCP servers and overrides show at once and do not hold Send")
    func cachedOrganizationLists() async throws {
        let (serversGate, openServers) = AsyncStream<Void>.makeStream()
        let (overridesGate, openOverrides) = AsyncStream<Void>.makeStream()
        defer {
            openServers.finish()
            openOverrides.finish()
        }
        let fixture = try NewChatFixture(
            mcpServers: { _ in
                for await _ in serversGate { break }
                throw CancellationError()
            },
            modelOverrides: { _ in
                for await _ in overridesGate { break }
                throw CancellationError()
            }
        )
        let servers = try NewChatFixture.mcpServers([["id": "on", "availability": "default_on"]])
        let overrides = try NewChatFixture.overrides(root: ["mode": "model", "model_config_id": opusID, "is_set": true])
        fixture.cache.setData(.mcpServerConfigs(organizationID: orgA), as: [MCPServerConfig].self) { _ in servers }
        fixture.cache.setData(.userChatPersonalModelOverrides(organizationID: orgA), as: UserChatPersonalModelOverridesResponse.self) { _ in overrides }
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        try await fixture.until { !model.modelOptions.isEmpty }
        #expect(fixture.cache.state(.mcpServerConfigs(organizationID: orgA)).isFetching)
        #expect(model.mcpServerIDs == ["on"])
        #expect(model.selectedModelID == opusID)
        #expect(!model.isInputDisabled)
    }

    @Test("A write to the shared MCP entry from elsewhere changes the open page's servers")
    func sharedMCPWrite() async throws {
        let fixture = try NewChatFixture(servers: [["id": "off", "availability": "default_off"]])
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        #expect(model.mcpServerIDs.isEmpty)
        let signedIn = try NewChatFixture.mcpServers([
            ["id": "off", "availability": "default_off"],
            ["id": "on", "availability": "default_on", "auth_connected": true],
        ])
        fixture.cache.setData(.mcpServerConfigs(organizationID: orgA), as: [MCPServerConfig].self) { _ in signedIn }
        #expect(model.mcpServers?.map(\.id) == ["off", "on"])
        #expect(model.mcpServerIDs == ["on"])
    }

    @Test("A refetched override moves the derived default, never a model picked on the page; disabled overrides are ignored")
    func sharedOverridesWrite() async throws {
        let fixture = try NewChatFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        let key = QueryKey.userChatPersonalModelOverrides(organizationID: orgA)
        #expect(model.selectedModelID == glmID)
        let opus = try NewChatFixture.overrides(root: ["mode": "model", "model_config_id": opusID, "is_set": true])
        fixture.cache.setData(key, as: UserChatPersonalModelOverridesResponse.self) { _ in opus }
        #expect(model.selectedModelID == opusID)

        let disabled = try NewChatFixture.overrides(root: ["mode": "model", "model_config_id": opusID, "is_set": true], enabled: false)
        fixture.cache.setData(key, as: UserChatPersonalModelOverridesResponse.self) { _ in disabled }
        #expect(model.selectedModelID == glmID)

        fixture.cache.setData(key, as: UserChatPersonalModelOverridesResponse.self) { _ in opus }
        model.selectModel(glmID)
        let opusAgain = try NewChatFixture.overrides(root: ["mode": "model", "model_config_id": opusID, "reasoning_effort": "low", "is_set": true])
        fixture.cache.setData(key, as: UserChatPersonalModelOverridesResponse.self) { _ in opusAgain }
        #expect(model.selectedModelID == glmID)
        #expect(model.submittedModelID == glmID)
    }

    @Test("The MCP error shows only without a list; the overrides error shows beside cached overrides")
    func organizationListErrors() async throws {
        let failing = try NewChatFixture(mcpServers: { _ in throw URLError(.notConnectedToInternet) })
        try await failing.startLoading(waitsForLists: false)
        defer { failing.stop() }
        try await failing.until { failing.model.mcpServersError != nil }
        #expect(failing.model.isMCPSelectionUnresolved)

        let stale = try NewChatFixture(
            mcpServers: { _ in throw URLError(.notConnectedToInternet) },
            modelOverrides: { _ in throw URLError(.notConnectedToInternet) }
        )
        let servers = try NewChatFixture.mcpServers([["id": "on", "availability": "default_on"]])
        let overrides = try NewChatFixture.overrides(root: ["mode": "chat_default", "model_config_id": "", "is_set": false])
        stale.cache.setData(.mcpServerConfigs(organizationID: orgA), as: [MCPServerConfig].self) { _ in servers }
        stale.cache.setData(.userChatPersonalModelOverrides(organizationID: orgA), as: UserChatPersonalModelOverridesResponse.self) { _ in overrides }
        try await stale.startLoading()
        defer { stale.stop() }
        try await stale.until { stale.model.overridesError != nil }
        try await stale.until { stale.cache.state(.mcpServerConfigs(organizationID: orgA)).status == .error }
        #expect(stale.model.mcpServersError == nil)
        #expect(stale.model.mcpServerIDs == ["on"])
        #expect(!stale.model.isOverridesUnresolved)
    }

    @Test("Switching organization reads the new organization's entries; the old ones never gate or fill its form")
    func organizationSwitchUsesItsOwnEntries() async throws {
        let (serversGate, openServers) = AsyncStream<Void>.makeStream()
        let (overridesGate, openOverrides) = AsyncStream<Void>.makeStream()
        defer {
            openServers.finish()
            openOverrides.finish()
        }
        let serversA = try NewChatFixture.mcpServers([["id": "a-on", "availability": "default_on"]])
        let serversB = try NewChatFixture.mcpServers([["id": "b-on", "availability": "default_on", "organization_id": orgB]])
        let overridesA = try NewChatFixture.overrides(root: ["mode": "model", "model_config_id": opusID, "is_set": true])
        let overridesB = try NewChatFixture.overrides(root: ["mode": "chat_default", "model_config_id": "", "is_set": false])
        let fixture = try NewChatFixture(
            organizations: [["id": orgB, "name": "b"]],
            mcpServers: { id in
                guard id == orgB else { return serversA }
                for await _ in serversGate { break }
                return serversB
            },
            modelOverrides: { id in
                guard id == orgB else { return overridesA }
                for await _ in overridesGate { break }
                return overridesB
            }
        )
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        #expect(model.mcpServerIDs == ["a-on"])
        let orgBRecord = try #require(model.permittedOrganizations.first { $0.id == orgB })
        model.requestOrganization(orgBRecord)
        fixture.reloadOrganization()
        try await fixture.until { fixture.cache.state(.mcpServerConfigs(organizationID: orgB)).isFetching }
        #expect(model.effectiveOrganization?.id == orgB)
        #expect(model.mcpServers == nil)
        #expect(model.isMCPSelectionUnresolved)
        #expect(model.isOverridesUnresolved)
        #expect(model.isInputDisabled)
        openServers.yield()
        openOverrides.yield()
        try await fixture.until { !model.isMCPSelectionUnresolved && !model.isOverridesUnresolved }
        #expect(model.mcpServers?.map(\.id) == ["b-on"])
        #expect(fixture.cache.data(.mcpServerConfigs(organizationID: orgA), as: [MCPServerConfig].self)?.map(\.id) == ["a-on"])
    }

    @Test("A stored workspace that is not in the list is ignored, not deleted")
    func staleWorkspace() async throws {
        let fixture = try NewChatFixture(storage: [NewChatModel.workspaceKey: "gone"])
        try await fixture.start()
        defer { fixture.stop() }
        #expect(fixture.model.selectedWorkspaceID == nil)
        #expect(fixture.storage.read(NewChatModel.workspaceKey) == "gone")
    }

    @Test("A root override in model mode is displayed and sent; a pick beats it")
    func rootOverrideModel() async throws {
        let fixture = try NewChatFixture(root: ["mode": "model", "model_config_id": opusID, "reasoning_effort": "low", "is_set": true])
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        #expect(model.selectedModelID == opusID)
        #expect(model.reasoningEffort == "low")
        model.selectModel(glmID)
        #expect(model.selectedModelID == glmID)
        #expect(model.submittedModelID == glmID)
    }

    @Test("A root override in chat_default mode shows the organization default")
    func rootOverrideChatDefault() async throws {
        let fixture = try NewChatFixture(root: ["mode": "chat_default", "model_config_id": opusID, "is_set": true])
        try await fixture.start()
        defer { fixture.stop() }
        #expect(fixture.model.selectedModelID == glmID)
        #expect(fixture.model.submittedModelID == glmID)
    }

    @Test("A picked effort is stored per model and wins next time")
    func effortPersistence() async throws {
        let fixture = try NewChatFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.model.selectReasoningEffort("medium")
        #expect(fixture.storage.read(NewChatModel.reasoningEffortKey(glmID)) == "medium")
        let next = try NewChatFixture(storage: [NewChatModel.reasoningEffortKey(glmID): "minimal"])
        try await next.start()
        defer { next.stop() }
        #expect(next.model.reasoningEffort == "minimal")
    }

    @Test("A persisted effort in a gap rounds up before sending, ahead of the root override")
    func persistedEffortGap() async throws {
        let fixture = try NewChatFixture(
            root: ["mode": "model", "model_config_id": glmID, "reasoning_effort": "low", "is_set": true],
            storage: [NewChatModel.reasoningEffortKey(glmID): "medium"]
        )
        try await fixture.start()
        defer { fixture.stop() }
        try await fixture.until { fixture.model.modelCatalog != nil }
        var catalog = try #require(fixture.model.modelCatalog)
        let index = try #require(catalog.models.firstIndex { $0.id == glmID })
        catalog.models[index].reasoningEfforts = ["low", "xhigh"]
        catalog.models[index].defaultReasoningEffort = "low"
        fixture.cache.setData(.organizationChatModels(organizationID: orgA), as: OrganizationChatModelsResponse.self) { _ in catalog }
        fixture.model.text = "Review the changes"
        #expect(await fixture.model.send() != nil)
        #expect(fixture.createBody?.contains(#""reasoning_effort":"xhigh""#) == true)
    }

    @Test("A saved MCP selection drops disabled servers and keeps forced ones")
    func savedMCPSelection() async throws {
        let fixture = try NewChatFixture(
            servers: [
                ["id": "forced", "availability": "force_on"],
                ["id": "on", "availability": "default_on"],
                ["id": "off", "availability": "default_off"],
                ["id": "disabled", "enabled": false],
            ],
            storage: [NewChatModel.mcpSelectionKey(orgA): #"["off","disabled"]"#]
        )
        try await fixture.start()
        defer { fixture.stop() }
        #expect(fixture.model.mcpServerIDs == ["off", "forced"])
        fixture.model.setMCPServer("on", enabled: true)
        #expect(fixture.storage.read(NewChatModel.mcpSelectionKey(orgA)) == #"["off","forced","on"]"#)
    }

    @Test("An OAuth server without a connection is listed only when selected")
    func disconnectedServers() async throws {
        let fixture = try NewChatFixture(servers: [
            ["id": "a", "auth_type": "oauth2", "availability": "default_off"],
            ["id": "b", "auth_type": "oauth2", "availability": "default_on"],
            ["id": "c", "auth_type": "oauth2", "auth_connected": true, "availability": "default_on"],
        ])
        try await fixture.start()
        defer { fixture.stop() }
        #expect(fixture.model.mcpMenuRows.map(\.id) == ["b", "c"])
        #expect(activeMCPServers(fixture.model.mcpMenuRows).count == 1)
        #expect(fixture.model.disconnectedMCPServerCount == 2)
    }

    @Test("A new workspace uses the draft organization only when organizations show")
    func newWorkspaceOrganization() async throws {
        let plain = try NewChatFixture()
        try await plain.start()
        defer { plain.stop() }
        #expect(plain.model.newWorkspaceOrganizationID == nil)

        let orgC = "5b7c1d2e-0000-4000-8000-0000000000c3"
        let several = try NewChatFixture(
            organizations: [["id": orgB, "name": "b"], ["id": orgC, "name": "c"]],
            permitted: [orgA, orgB],
            storage: [NewChatModel.organizationKey: orgB]
        )
        try await several.start()
        defer { several.stop() }
        #expect(several.model.newWorkspaceOrganizationID == orgB)
        let organization = try #require(several.model.permittedOrganizations.first { $0.id == orgA })
        several.model.requestOrganization(organization)
        #expect(several.model.newWorkspaceOrganizationID == orgA)
    }

    @Test("With several organizations the permission check picks them, and the stored one wins")
    func organizations() async throws {
        let orgC = "5b7c1d2e-0000-4000-8000-0000000000c3"
        let fixture = try NewChatFixture(
            organizations: [["id": orgB, "name": "b"], ["id": orgC, "name": "c"]],
            permitted: [orgA, orgB],
            storage: [NewChatModel.organizationKey: orgB]
        )
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        #expect(fixture.server.calls.contains("authcheck 3"))
        #expect(model.permittedOrganizations.map(\.id) == [orgA, orgB])
        #expect(model.effectiveOrganization?.id == orgB)
        #expect(model.showsOrganizationPicker)
        // The workspaces all belong to orgA.
        #expect(model.workspaceOptions.isEmpty)
        let first = try #require(model.workspaces?.first)
        #expect(!model.isWorkspaceSelectable(first))
    }

    @Test("One organization skips the permission check unless multiple_organizations is visible (DashboardProvider.tsx:72-76)")
    func multipleOrganizationsEntitlement() async throws {
        let plain = try NewChatFixture()
        try await plain.start()
        defer { plain.stop() }
        #expect(!plain.model.showsOrganizations)
        #expect(plain.model.showsOrganizationPicker)
        #expect(!plain.server.calls.contains { $0.hasPrefix("authcheck") })

        let entitled = try NewChatFixture(
            permitted: [],
            entitlements: Entitlements(
                features: ["multiple_organizations": Feature(entitlement: .entitled, enabled: true)],
                hasLicense: true
            )
        )
        let model = entitled.model
        let run = Task { await model.load() }
        defer { run.cancel() }
        try await entitled.until { model.isOrganizationSettled }
        #expect(model.showsOrganizations)
        #expect(entitled.server.calls.contains("authcheck 1"))
        #expect(!model.showsOrganizationPicker)
        #expect(model.isDenied)
    }

    @Test("The permission check starts when the organization list lands after the page loads")
    func organizationsLandLate() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        let fixture = try NewChatFixture(
            organizations: [["id": orgB, "name": "b"]],
            organizationsWait: { for await _ in gate { break } }
        )
        let model = fixture.model
        let run = Task { await model.load() }
        defer { run.cancel() }
        try await fixture.until { fixture.cache.areEntitlementsSettled }
        #expect(model.organizations == nil)
        #expect(!fixture.server.calls.contains { $0.hasPrefix("authcheck") })
        open.yield()
        try await fixture.until { fixture.server.calls.contains("authcheck 2") }
    }

    @Test("The permission check starts when the entitlements land after the organization list")
    func entitlementsLandLate() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        let fixture = try NewChatFixture(
            organizations: [["id": orgB, "name": "b"]],
            entitlementsWait: { for await _ in gate { break } }
        )
        let model = fixture.model
        let run = Task { await model.load() }
        defer { run.cancel() }
        try await fixture.until { model.organizations != nil }
        #expect(!fixture.cache.areEntitlementsSettled)
        #expect(!fixture.server.calls.contains { $0.hasPrefix("authcheck") })
        open.yield()
        try await fixture.until { fixture.server.calls.contains("authcheck 2") }
    }

    @Test("Changing organization with attachments asks first, then drops them")
    func organizationChange() async throws {
        let fixture = try NewChatFixture(organizations: [["id": orgB, "name": "b"]])
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        model.attach(name: "log.txt", mediaType: "text/plain", size: 3) { _ in AttachmentBytes(data: Data("abc".utf8)) }
        let orgBRecord = try #require(model.permittedOrganizations.first { $0.id == orgB })
        model.requestOrganization(orgBRecord)
        #expect(model.pendingOrganizationChange?.id == orgB)
        #expect(model.effectiveOrganization?.id == orgA)
        model.confirmOrganizationChange()
        #expect(model.effectiveOrganization?.id == orgB)
        #expect(model.attachments.isEmpty)
        #expect(fixture.storage.read(NewChatModel.organizationKey) == orgB)
    }

    @Test("Switching organization sends the new organization ID without the previous project")
    func permittedOrganizationSelectionScope() async throws {
        let fixture = try NewChatFixture(
            organizations: [["id": orgB, "name": "b", "icon": "/emojis/1f338.png"]],
            projects: true
        )
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        let orgBRecord = try #require(model.permittedOrganizations.first { $0.id == orgB })
        let project = try #require(model.projectOptions.first)
        model.selectProject(project)
        #expect(model.showsOrganizationPicker)
        model.requestOrganization(orgBRecord)
        #expect(model.pendingOrganizationChange == nil)
        #expect(model.effectiveOrganization?.icon == "/emojis/1f338.png")
        #expect(model.selectedProject == nil)
        #expect(model.projectOptions.isEmpty)
        fixture.reloadOrganization()
        model.text = "Go"
        try await fixture.until { model.canSend }
        _ = await model.send()
        let body = try #require(fixture.createBody)
        #expect(body.contains(#""organization_id":"\#(orgB)""#))
        #expect(!body.contains("project_id"))
    }

    @Test("No permitted organization denies the page")
    func denied() async throws {
        let fixture = try NewChatFixture(organizations: [["id": orgB, "name": "b"]], permitted: [])
        let model = fixture.model
        let run = Task { await model.load() }
        defer { run.cancel() }
        try await fixture.until { model.isOrganizationSettled }
        #expect(model.isDenied)
        #expect(model.isInputDisabled)
    }

    @Test("The denial (AgentCreateForm.tsx:255-260): none permitted first, then the project's organization by name")
    func denialKinds() async throws {
        let project = try entryProject(organizationID: orgA)
        let cases: [(permitted: Set<String>, orgB: [String: Any], project: ChatProject?, denial: NewChatDenial?)] = [
            ([], [:], nil, .product),
            ([], [:], project, .product),
            ([orgB], [:], project, .lockedOrganization(name: "Coder")),
            ([orgA], [:], project, nil),
            ([orgB], [:], nil, nil),
            ([orgA], ["display_name": ""], try entryProject(organizationID: orgB), .lockedOrganization(name: "b")),
            ([orgA, orgB], [:], try entryProject(organizationID: "0d3b6f6e-0000-4000-8000-00000000dead"), .lockedOrganization(name: nil)),
        ]
        for entry in cases {
            let fixture = try NewChatFixture(
                organizations: [["id": orgB, "name": "b"].merging(entry.orgB) { $1 }],
                permitted: entry.permitted,
                entryProject: entry.project
            )
            let model = fixture.model
            let run = Task { await model.load() }
            defer { run.cancel() }
            try await fixture.until { model.isOrganizationSettled }
            #expect(model.denial == entry.denial)
            #expect(model.isDenied == (entry.denial != nil))
            if entry.denial != nil { #expect(!model.isModelCatalogLoading) }
            // Picking no project lifts a project's denial.
            if case .lockedOrganization = entry.denial {
                #expect(model.showsProjectPicker)
                model.selectProject(nil)
                #expect(model.denial == nil)
            }
        }
    }

    @Test("The denial's text names the organization or falls back (AgentCreateForm.tsx:280-287)")
    func denialMessages() {
        #expect(NewChatDenial.product.message == "You don't have permission to use Coder Agents. Your existing chats are kept and reappear when your access is restored. Contact your Coder administrator, then refresh this page.")
        #expect(NewChatDenial.lockedOrganization(name: "Coder").message == "You don't have permission to create chats in the Coder organization, which this project belongs to. Ask your Coder administrator for access, then refresh this page.")
        #expect(NewChatDenial.lockedOrganization(name: nil).message == "You don't have permission to create chats in the organization, which this project belongs to. Ask your Coder administrator for access, then refresh this page.")
    }

    @Test("Refresh refetches only the permission queries, and the denial follows the data without a tap")
    func refreshAccess() async throws {
        let granted = PermittedList()
        let (gate, open) = AsyncStream<Void>.makeStream()
        defer { open.finish() }
        let workspaces = try NewChatFixture.capturedWorkspaces()
        let recorder = NewChatServer()
        let fixture = try NewChatFixture(
            organizations: [["id": orgB, "name": "b"]],
            workspaces: {
                try recorder.handle("workspaces", "workspaces")
                return workspaces
            },
            permittedOrganizations: { _ in
                guard let list = granted.list else { return [] }
                for await _ in gate { break }
                return list
            }
        )
        let model = fixture.model
        let run = Task { await model.load() }
        defer { run.cancel() }
        try await fixture.until { model.denial == .product && recorder.calls == ["workspaces"] }

        let organizations = try await fixture.service.organizations()
        granted.list = organizations
        let refresh = Task { await model.refreshAccess() }
        try await fixture.until { model.isRefreshingAccess && fixture.server.calls.count == 2 }
        #expect(model.denial == .product)
        open.yield()
        await refresh.value
        #expect(!model.isRefreshingAccess)
        #expect(model.denial == nil)
        #expect(fixture.server.calls == ["authcheck 2", "authcheck 2"])
        #expect(recorder.calls == ["workspaces"])

        fixture.cache.setData(NewChatModel.permittedOrganizationsKey, as: [Organization].self) { _ in [] }
        #expect(model.denial == .product)
        fixture.cache.setData(NewChatModel.permittedOrganizationsKey, as: [Organization].self) { _ in organizations }
        #expect(model.denial == nil)
    }

    @Test("A cached permitted list settles the organization at once; the refetched list replaces it")
    func cachedPermittedOrganizations() async throws {
        let (gate, open) = AsyncStream<[Organization]>.makeStream()
        defer { open.finish() }
        let fixture = try NewChatFixture(
            organizations: [["id": orgB, "name": "b"]],
            storage: [NewChatModel.organizationKey: orgB],
            permittedOrganizations: { _ in
                for await list in gate { return list }
                throw CancellationError()
            }
        )
        let organizations = try await fixture.service.organizations()
        fixture.cache.setData(NewChatModel.permittedOrganizationsKey, as: [Organization].self) { _ in organizations }
        let model = fixture.model
        let run = Task { await model.load() }
        defer { run.cancel() }
        try await fixture.until { model.isOrganizationSettled && fixture.server.calls.contains("authcheck 2") }
        #expect(model.permittedOrganizations.map(\.id) == [orgA, orgB])
        #expect(model.effectiveOrganization?.id == orgB)
        #expect(model.showsOrganizationPicker)

        open.yield(organizations.filter { $0.id == orgA })
        try await fixture.until { model.permittedOrganizations.map(\.id) == [orgA] }
        #expect(model.effectiveOrganization?.id == orgA)
        #expect(model.showsOrganizationPicker)
    }

    @Test("A cached empty permitted list is denied; no data yet is pending (AgentCreateForm.tsx:390-394)")
    func emptyPermittedListIsDenied() async throws {
        let (gate, open) = AsyncStream<[Organization]>.makeStream()
        defer { open.finish() }
        let pending = try NewChatFixture(
            organizations: [["id": orgB, "name": "b"]],
            permittedOrganizations: { _ in
                for await list in gate { return list }
                throw CancellationError()
            }
        )
        let model = pending.model
        let run = Task { await model.load() }
        defer { run.cancel() }
        try await pending.until { pending.server.calls.contains("authcheck 2") }
        #expect(!model.isOrganizationSettled)
        #expect(!model.isDenied)

        pending.cache.setData(NewChatModel.permittedOrganizationsKey, as: [Organization].self) { _ in [] }
        #expect(model.isOrganizationSettled)
        #expect(model.isDenied)
        #expect(model.isInputDisabled)
    }

    @Test("With the selector hidden, the organization list wins over a cached permitted entry (AgentCreateForm.tsx:382-387)")
    func hiddenSelectorIgnoresCachedPermittedList() async throws {
        let fixture = try NewChatFixture()
        fixture.cache.setData(NewChatModel.permittedOrganizationsKey, as: [Organization].self) { _ in [] }
        fixture.cache.observe(QueryDefinition(key: NewChatModel.permittedOrganizationsKey) { () async throws -> [Organization] in throw URLError(.notConnectedToInternet) })
        try await fixture.until { fixture.cache.state(NewChatModel.permittedOrganizationsKey).status == .error }
        fixture.cache.release(NewChatModel.permittedOrganizationsKey)
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        #expect(!model.showsOrganizations)
        #expect(model.permittedOrganizations.map(\.id) == [orgA])
        #expect(!model.isDenied)
        #expect(model.permissionsError == nil)
        #expect(!fixture.server.calls.contains { $0.hasPrefix("authcheck") })
    }

    @Test("A failed permission refetch beside a cached list keeps the choice and shows the error")
    func failedPermittedRefetchKeepsList() async throws {
        let fixture = try NewChatFixture(
            organizations: [["id": orgB, "name": "b"]],
            storage: [NewChatModel.organizationKey: orgB]
        )
        let organizations = try await fixture.service.organizations()
        fixture.cache.setData(NewChatModel.permittedOrganizationsKey, as: [Organization].self) { _ in organizations }
        fixture.server.fail("authcheck", with: URLError(.notConnectedToInternet))
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        try await fixture.until { model.permissionsError != nil }
        #expect(model.isOrganizationSettled)
        #expect(model.effectiveOrganization?.id == orgB)
        #expect(model.permittedOrganizations.map(\.id) == [orgA, orgB])
    }

    @Test("A failed create keeps the prompt and the draft and shows the server message")
    func createFailure() async throws {
        let fixture = try NewChatFixture()
        try await fixture.start()
        defer { fixture.stop() }
        fixture.server.fail("create", with: APIError.http(status: 403, response: APIErrorResponse(message: "Blocked by policy", kind: "hook_denied"), body: nil))
        fixture.model.text = "Go"
        let chat = await fixture.model.send()
        #expect(chat == nil)
        #expect(fixture.model.text == "Go")
        #expect(fixture.storage.read(NewChatModel.draftKey) == "Go")
        #expect(fixture.model.createError?.message == "Blocked by policy")
        #expect(fixture.model.createError?.kind == .hookDenied)
        #expect(fixture.model.recentModelIDs.isEmpty)
        #expect(fixture.storage.read(RecentModels.key(userID: nil)) == nil)
    }

    @Test("Workspace files queue until the chat exists, then upload and send the first message")
    func workspaceFiles() async throws {
        let fixture = try NewChatFixture(storage: [NewChatModel.workspaceKey: runningWorkspace])
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        model.attach(name: "notes.zip", mediaType: "application/zip", size: 3) { _ in AttachmentBytes(data: Data("abc".utf8)) }
        try await fixture.until { model.attachments.first?.isUploaded == true }
        model.text = "Read it"
        let chat = await model.send()
        let chatID = try #require(chat?.id)
        let calls = fixture.server.calls
        try #require(calls.count == 3)
        #expect(calls[0].contains(#""content":[]"#))
        #expect(calls[1] == "workspaceUpload \(chatID) notes.zip")
        #expect(calls[2].hasPrefix("send \(chatID) "))
        #expect(fixture.storage.read(NewChatModel.draftKey) == nil)
        #expect(calls[2].contains(#"{"text":"Read it","type":"text"},{"type":"workspace-file-reference""#))
    }

    @Test("A prompt whose upload ended with the app comes back in the next New chat, but not in a linked one")
    func interruptedUpload() async throws {
        let fixture = try NewChatFixture()
        let storage = DraftStorage.inMemory()
        let prompt = EditorContent(text: "Read it", chips: []).storedDraft
        _ = BackgroundUploads(storage: storage).hold([("notes.zip", 3)], scope: NewChatModel.draftKey, prompt: prompt)
        let uploads = BackgroundUploads(storage: storage)

        let linked = NewChatModel(
            service: fixture.model.service, cache: fixture.model.cache, storage: fixture.storage, linkPrompt: "Linked", uploads: uploads
        )
        linked.showInterruptedUploads()
        #expect(linked.text == "Linked")
        #expect(linked.notice == nil)

        let model = NewChatModel(service: fixture.model.service, cache: fixture.model.cache, storage: fixture.storage, uploads: uploads)
        #expect(model.text.isEmpty)
        model.showInterruptedUploads()
        #expect(model.text == "Read it")
        #expect(model.notice?.text == L10n.format("upload.interrupted", "notes.zip"))
    }

    @Test("A failed workspace upload archives the empty chat and stays")
    func workspaceUploadFailure() async throws {
        let fixture = try NewChatFixture(storage: [NewChatModel.workspaceKey: runningWorkspace])
        try await fixture.start()
        defer { fixture.stop() }
        fixture.server.fail("workspaceUpload", with: APIError.http(status: 500, response: nil, body: nil))
        let model = fixture.model
        model.attach(name: "notes.zip", mediaType: "application/zip", size: 3) { _ in AttachmentBytes(data: Data("abc".utf8)) }
        try await fixture.until { model.attachments.first?.isUploaded == true }
        model.text = "Read it"
        let chat = await model.send()
        #expect(chat == nil)
        #expect(fixture.server.calls.last?.hasPrefix("archive ") == true)
        #expect(model.text == "Read it")
        #expect(model.notice?.text.contains("1 file failed to upload") == true)

        // Retry queues the file for the next send.
        let failed = try #require(model.attachments.first)
        #expect(failed.isFailed)
        #expect(model.canRetryAttachment(failed))
        model.retryAttachment(failed.id)
        #expect(model.attachments.first?.isUploaded == true)
        #expect(await model.send() == nil)
        #expect(fixture.server.calls.filter { $0.hasPrefix("workspaceUpload ") }.count == 2)
    }

    @Test("A shared workspace file waits for the user to pick a workspace")
    func sharedWorkspaceFileWaits() async throws {
        let fixture = try NewChatFixture()
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).zip")
        try Data("abc".utf8).write(to: file)
        model.addShared(text: "Read it", files: [file])
        try FileManager.default.removeItem(at: file)
        try await fixture.until { model.attachments.first?.failure != nil }
        #expect(model.attachments.first?.failure == L10n.string("newChat.workspaceFile.unavailable"))
        #expect(model.notice?.text == L10n.string("newChat.workspaceFile.unavailable"))

        model.toggleWorkspace(try #require(model.workspaceOptions.first { $0.id == runningWorkspace }))
        #expect(model.attachments.first?.isUploaded == true)
        #expect(await model.send() != nil)
        #expect(fixture.server.calls.contains { $0.hasPrefix("workspaceUpload ") && $0.hasSuffix(file.lastPathComponent) })
    }

    @Test("A workspace file needs a workspace with a connected agent")
    func workspaceFileNeedsAgent() async throws {
        var listed = try NewChatFixture.capturedWorkspaces()
        let index = try #require(listed.workspaces.firstIndex { $0.id == runningWorkspace })
        listed.workspaces[index].setAgents(.disconnected)
        let workspaces = listed
        let fixture = try NewChatFixture(storage: [NewChatModel.workspaceKey: runningWorkspace], workspaces: { workspaces })
        try await fixture.start()
        defer { fixture.stop() }
        fixture.model.attach(name: "notes.zip", mediaType: "application/zip", size: 3) { _ in AttachmentBytes(data: Data("abc".utf8)) }
        #expect(fixture.model.attachments.isEmpty)
        #expect(fixture.model.notice?.text == L10n.string("newChat.workspaceFile.unavailable"))
    }

    @Test("A file for a stopped workspace waits for its start, then uploads with the chat")
    func workspaceFileStartsWorkspace() async throws {
        let list = LockedValue(try NewChatFixture.capturedWorkspaces())
        let index = try #require(list.value.workspaces.firstIndex { $0.id == stoppedWorkspace })
        let running = try #require(list.value.workspaces.first { $0.id == runningWorkspace }).latestBuild
        let number = list.value.workspaces[index].latestBuild.buildNumber + 1
        let fixture = try NewChatFixture(
            storage: [NewChatModel.workspaceKey: stoppedWorkspace],
            workspaces: { list.value },
            startWorkspace: { _, _ in
                list.withLock {
                    var build = $0.workspaces[index].latestBuild
                    build.id = "started"
                    build.buildNumber = number
                    build.transition = .start
                    build.status = .starting
                    $0.workspaces[index].latestBuild = build
                    return build
                }
            }
        )
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        model.attach(name: "notes.zip", mediaType: "application/zip", size: 3) { _ in AttachmentBytes(data: Data("abc".utf8)) }
        try await fixture.until { model.attachments.first?.needsWorkspaceStart == true }
        #expect(!model.hasActiveUploads)

        model.startWorkspace()
        #expect(model.attachments.first?.status == .waitingForWorkspace)
        model.text = "Read it"
        #expect(!model.canSend)
        try await fixture.until { list.value.workspaces[index].latestBuild.id == "started" }

        list.withLock {
            var build = running
            build.id = "started"
            build.buildNumber = number
            build.workspaceID = stoppedWorkspace
            $0.workspaces[index].latestBuild = build
            $0.workspaces[index].setAgents(.connected)
        }
        try await fixture.until { model.attachments.first?.isUploaded == true }
        #expect(await model.send() != nil)
        #expect(fixture.server.calls.contains { $0.hasPrefix("workspaceUpload ") })
    }

    @Test("A send leaves out a file whose workspace is stopped, and says so")
    func stoppedWorkspaceFileSkipped() async throws {
        let fixture = try NewChatFixture(storage: [NewChatModel.workspaceKey: stoppedWorkspace])
        try await fixture.start()
        defer { fixture.stop() }
        let model = fixture.model
        model.attach(name: "notes.zip", mediaType: "application/zip", size: 3) { _ in AttachmentBytes(data: Data("abc".utf8)) }
        try await fixture.until { model.attachments.first?.needsWorkspaceStart == true }
        #expect(!model.canRetryAttachment(try #require(model.attachments.first)))
        model.text = "Read it"
        #expect(await model.send() != nil)
        #expect(!fixture.server.calls.contains { $0.hasPrefix("workspaceUpload ") })
        #expect(model.notice?.text == L10n.format("composer.workspaceFilesSkipped.one", 1))
    }
}

actor FetchCount {
    private var count = 0
    func next() -> Int {
        count += 1
        return count
    }
}

/// The permitted list a test grants mid-run; nil denies.
private final class PermittedList: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Organization]?

    var list: [Organization]? {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

/// The first captured project, moved to `organizationID`.
private func entryProject(organizationID: String) throws -> ChatProject {
    let capture = try JSONSerialization.jsonObject(with: Fixture.data("chat-projects", "captured-local")) as! [String: Any]
    var project = (capture["body"] as! [[String: Any]])[0]
    project["organization_id"] = organizationID
    return try WireJSON.decoder.decode(ChatProject.self, from: JSONSerialization.data(withJSONObject: project))
}
