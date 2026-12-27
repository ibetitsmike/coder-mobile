import CoderAPI
import CoderModels
import Foundation

/// The workspace routes (docs/08): the list, a workspace with its builds,
/// logs and templates, and the writes a member has. A start, a stop or a
/// delete plays a short build on the workspace's watch socket.
extension DemoServer {
    func workspaceRoutes(_ request: DemoRequest) -> DemoResponse? {
        if request.match("GET", "/api/v2/workspaces") != nil { return workspaceList(request) }
        if let path = request.match("GET", "/api/v2/workspaces/*") {
            let found = workspace { $0["id"]?.stringValue == path[0] }
            // `coderd/workspaces.go:95-100`; the lookup by name asks for
            // deleted workspaces.
            guard state.value.isDeleted(path[0]), request.query["include_deleted"] != "true" else { return found }
            return .error(
                410,
                "Workspace \"\(path[0])\" was deleted, you can view this workspace by specifying '?include_deleted=true' and trying again."
            )
        }
        if let path = request.match("GET", "/api/v2/users/*/workspace/*") {
            return workspace { [self] in owns(path[0]) && $0["name"]?.stringValue == path[1] }
        }
        if let path = request.match("GET", "/api/v2/users/*/workspace/*/builds/*") {
            let state = state.value
            guard owns(path[0]), let workspace = state.workspaces.first(where: { $0["name"]?.stringValue == path[1] }),
                  let build = state.builds(of: workspace["id"]?.stringValue ?? "").first(where: {
                      $0["build_number"]?.doubleValue == Double(path[2])
                  })
            else { return .resourceNotFound }
            return .json(build)
        }
        if let path = request.match("GET", "/api/v2/workspaces/*/builds") {
            let state = state.value
            guard state.workspaceIndex(path[0]) != nil else { return .resourceNotFound }
            let page = state.builds(of: path[0]).dropFirst(request.integer("offset") ?? 0)
            return .json(Array(request.integer("limit").map { page.prefix($0) } ?? page))
        }
        if let path = request.match("POST", "/api/v2/workspaces/*/builds") { return createBuild(path[0], request) }
        if let path = request.match("PUT", "/api/v2/workspaces/*/favorite") { return setFavorite(path[0], true) }
        if let path = request.match("DELETE", "/api/v2/workspaces/*/favorite") { return setFavorite(path[0], false) }
        if let path = request.match("PUT", "/api/v2/workspaces/*/extend") { return extend(path[0], request) }
        if let path = request.match("PUT", "/api/v2/workspaces/*/autostart") { return autostart(path[0], request) }
        if let path = request.match("PUT", "/api/v2/workspaces/*/ttl") { return ttl(path[0], request) }
        if let path = request.match("PUT", "/api/v2/workspaces/*/dormant") { return setDormant(path[0], request) }
        if let path = request.match("POST", "/api/v2/workspaces/*/usage") {
            return withWorkspace(path[0]) { _, _ in .noContent }
        }
        if let path = request.match("GET", "/api/v2/workspaces/*/resolve-autostart") {
            // The active version rejects a value of the latest build.
            return withWorkspace(path[0]) { state, index in
                let workspace = state.workspaces[index]
                let previous = state.buildParameters[workspace["latest_build"]?["id"]?.stringValue ?? ""] ?? []
                let active = workspace["template_active_version_id"]?.stringValue ?? ""
                let mismatch = !DemoParameters.resolve(active, previous: previous, requested: []).errors.isEmpty
                return .json(ResolveAutostartResponse(parameterMismatch: mismatch))
            }
        }
        if let path = request.match("GET", "/api/v2/workspaces/*/port-share") {
            // `WorkspaceAgentPortShares`: the demo shares no port.
            return withWorkspace(path[0]) { _, _ in .json(["shares": [String]()]) }
        }
        if let path = request.match("GET", "/api/v2/workspacebuilds/*") {
            return state.value.build(path[0]).map { .json($0) } ?? .resourceNotFound
        }
        if let path = request.match("GET", "/api/v2/workspacebuilds/*/logs") { return fixture("build-logs", key: path[0]) }
        if let path = request.match("GET", "/api/v2/workspacebuilds/*/parameters") {
            let state = state.value
            return state.build(path[0]) == nil ? .resourceNotFound : .json(state.buildParameters[path[0]] ?? [])
        }
        if let path = request.match("GET", "/api/v2/workspacebuilds/*/timings") {
            let state = state.value
            guard state.build(path[0]) != nil else { return .resourceNotFound }
            // `WorkspaceBuildTimings` of a build nothing was measured for.
            return state.json["build-timings"]?[path[0]].map { .json($0) } ?? .json([
                "provisioner_timings": [String](), "agent_script_timings": [], "agent_connection_timings": [],
            ])
        }
        if let path = request.match("PATCH", "/api/v2/workspacebuilds/*/cancel") {
            // A demo build is too short to cancel: the server's answer for
            // a job that is already over.
            return state.value.build(path[0]) == nil ? .resourceNotFound : .error(400, "Job has already completed!")
        }
        if let path = request.match("GET", "/api/v2/workspaceagents/*/logs") { return fixture("agent-logs", key: path[0]) }
        if let path = request.match("GET", "/api/v2/workspaceagents/*/listening-ports") {
            return fixture("listening-ports", key: path[0])
        }
        if request.match("GET", "/api/v2/templates") != nil { return fixture("templates") }
        if let path = request.match("GET", "/api/v2/templates/*") {
            let templates = state.value.json["templates"]?.arrayValue ?? []
            return templates.first { $0["id"]?.stringValue == path[0] }.map { .json($0) } ?? .resourceNotFound
        }
        if let path = request.match("GET", "/api/v2/templateversions/*") { return fixture("template-versions", key: path[0]) }
        if let path = request.match("POST", "/api/v2/templateversions/*/dynamic-parameters/evaluate") {
            guard state.value.json["template-versions"]?[path[0]] != nil else { return .resourceNotFound }
            let inputs = (request.json?["inputs"]?.objectValue ?? [:]).compactMapValues(\.stringValue)
            return .json(DemoParameters.evaluate(path[0], inputs) ?? DynamicParametersResponse(id: 0, parameters: []))
        }
        if let path = request.match("GET", "/api/v2/templateversions/*/presets") {
            guard state.value.json["template-versions"]?[path[0]] != nil else { return .resourceNotFound }
            return .json(DemoParameters.presets(path[0]))
        }
        if let path = request.match("GET", "/api/v2/templateversions/*/external-auth") {
            guard state.value.json["template-versions"]?[path[0]] != nil else { return .resourceNotFound }
            return .json([TemplateVersionExternalAuth]())
        }
        if let path = request.match("POST", "/api/v2/users/*/workspaces") {
            return owns(path[0]) ? createWorkspace(request) : .forbidden
        }
        if request.match("GET", "/api/v2/regions") != nil { return fixture("regions") }
        if request.match("GET", "/api/v2/deployment/ssh") != nil { return fixture("deployment-ssh") }
        if let path = request.match("GET", "/api/v2/organizations/*/members/*/workspace-quota") {
            return owns(path[1]) ? fixture("workspace-quota") : .resourceNotFound
        }
        if request.match("GET", "/api/v2/organizations/*/settings/workspace-sharing") != nil {
            // Nothing can be shared (see `authorization`), so the detail
            // offers no read-only "View access" either.
            return .json(WorkspaceSharingSettings(sharingDisabled: true, shareableWorkspaceOwners: .none))
        }
        return nil
    }

    /// Whether a `{user}` path segment names the demo user.
    func owns(_ user: String) -> Bool {
        ["me", self.user.username, self.user.id].contains(user)
    }

    private func withWorkspace(_ id: String, _ body: (inout DemoState, Int) -> DemoResponse) -> DemoResponse {
        state.withLock { state in
            guard let index = state.workspaceIndex(id) else { return .resourceNotFound }
            return body(&state, index)
        }
    }

    private func workspaceList(_ request: DemoRequest) -> DemoResponse {
        let state = state.value
        let q = request.query["q"] ?? ""
        return .json(WorkspaceList(
            workspaces: state.workspaceList(q: q, offset: request.integer("offset") ?? 0, limit: request.integer("limit") ?? 0),
            count: state.workspaceList(q: q, offset: 0, limit: 0).count
        ))
    }

    private func workspace(where matches: (JSONValue) -> Bool) -> DemoResponse {
        state.value.workspaces.first(where: matches).map { .json($0) } ?? .resourceNotFound
    }

    private func setFavorite(_ id: String, _ favorite: Bool) -> DemoResponse {
        withWorkspace(id) { state, index in
            state.workspaces[index].set("favorite", .bool(favorite))
            state.publishWorkspace(index)
            return .noContent
        }
    }

    private func deadlineChange(_ reason: String, _ workspace: JSONValue) -> JSONValue {
        .object([
            "reason": .string(reason),
            "changed_at": .string(Timestamp(date: now()).rawValue),
            "changed_by": .object(["username": workspace["owner_name"]!]),
            "sources": .array([]),
        ])
    }

    private func extend(_ id: String, _ request: DemoRequest) -> DemoResponse {
        guard let deadline = request.json?["deadline"]?.stringValue else { return .invalidBody }
        return withWorkspace(id) { state, index in
            guard var build = state.workspaces[index]["latest_build"] else { return .resourceNotFound }
            build.set("deadline", .string(deadline))
            build.set("deadline_change", deadlineChange("user_changed", state.workspaces[index]))
            state.setLatestBuild(index, build)
            // `codersdk.Response`, as `putExtendWorkspace` writes it.
            return .error(200, "Deadline updated to \(deadline).")
        }
    }

    private func autostart(_ id: String, _ request: DemoRequest) -> DemoResponse {
        guard let schedule = request.json?["schedule"]?.stringValue else { return .invalidBody }
        return withWorkspace(id) { state, index in
            state.workspaces[index].set("autostart_schedule", schedule.isEmpty ? .null : .string(schedule))
            state.publishWorkspace(index)
            return .noContent
        }
    }

    private func ttl(_ id: String, _ request: DemoRequest) -> DemoResponse {
        guard let ttl = request.json?["ttl_ms"], ttl == .null || ttl.doubleValue != nil else { return .invalidBody }
        return withWorkspace(id) { state, index in
            state.workspaces[index].set("ttl_ms", ttl)
            if ttl == .null, var build = state.workspaces[index]["latest_build"],
               build["transition"]?.stringValue == "start"
            {
                build.set("deadline", build["max_deadline"] ?? .null)
                build.set("deadline_change", deadlineChange("autostop_disabled", state.workspaces[index]))
                state.setLatestBuild(index, build)
            } else {
                state.publishWorkspace(index)
            }
            return .noContent
        }
    }

    private func setDormant(_ id: String, _ request: DemoRequest) -> DemoResponse {
        guard let dormant = request.json?["dormant"]?.boolValue else { return .invalidBody }
        let now = Timestamp(date: now())
        return withWorkspace(id) { state, index in
            state.workspaces[index].set("dormant_at", dormant ? .string(now.rawValue) : .null)
            state.publishWorkspace(index)
            return .json(state.workspaces[index])
        }
    }

    /// `POST /api/v2/workspaces/{workspace}/builds`: a start, a stop
    /// or a delete begins a build that ends by itself. A start the version's
    /// parameters reject is refused as `wsbuilder` refuses it.
    private func createBuild(_ id: String, _ request: DemoRequest) -> DemoResponse {
        guard let transition = request.json?["transition"]?.stringValue else { return .invalidBody }
        let now = now()
        return withWorkspace(id) { state, index in
            guard ["start", "stop", "delete"].contains(transition), !state.isDeleted(id) else { return .forbidden }
            guard state.runningBuilds[id] == nil else { return .error(409, "A workspace build is already active.") }
            let latest = state.workspaces[index]["latest_build"]
            let previous = state.buildParameters[latest?["id"]?.stringValue ?? ""] ?? []
            let versionID = request.json?["template_version_id"]?.stringValue
            var values = previous
            if transition == "start" {
                let requested = (request.json?["rich_parameter_values"]?.arrayValue ?? []).compactMap { item in
                    item["name"]?.stringValue.flatMap { name in item["value"]?.stringValue.map { WorkspaceBuildParameter(name: name, value: $0) } }
                }
                let resolved = DemoParameters.resolve(
                    versionID ?? latest?["template_version_id"]?.stringValue ?? "", previous: previous, requested: requested
                )
                guard resolved.errors.isEmpty else {
                    return .error(400, "Unable to validate parameters", validations: resolved.errors)
                }
                values = resolved.values
            }
            return .json(run(transition, index, versionID: versionID, values: values, now: now, state: &state), status: 201)
        }
    }

    /// Begins a build that ends by itself.
    private func run(
        _ transition: String, _ index: Int, versionID: String?, values: [WorkspaceBuildParameter], now: Date, state: inout DemoState
    ) -> JSONValue {
        let id = state.workspaces[index]["id"]?.stringValue ?? ""
        let build = state.beginBuild(index, transition: transition, versionID: versionID, now: now)
        let buildID = build["id"]?.stringValue ?? ""
        if !values.isEmpty { state.buildParameters[buildID] = values }
        state.runningBuilds[id] = Task { [weak self] in
            guard let self else { return }
            do { try await sleep(pacing.build) } catch { return }
            let now = self.now()
            self.state.withLock { $0.finishBuild(workspaceID: id, buildID: buildID, now: now) }
        }
        return build
    }

    /// `POST /api/v2/users/{user}/workspaces`: a workspace like the
    /// template's first one, with its first build running. The errors are
    /// the server's (`coderd/workspaces.go` `createWorkspace`).
    private func createWorkspace(_ request: DemoRequest) -> DemoResponse {
        guard let body = request.json, let name = body["name"]?.stringValue,
              let versionID = body["template_version_id"]?.stringValue else { return .invalidBody }
        let requested = (body["rich_parameter_values"]?.arrayValue ?? []).compactMap { item in
            item["name"]?.stringValue.flatMap { name in item["value"]?.stringValue.map { WorkspaceBuildParameter(name: name, value: $0) } }
        }
        let now = now()
        return state.withLock { state in
            let taken = state.workspaces.contains {
                $0["name"]?.stringValue?.lowercased() == name.lowercased() && $0["latest_build"]?["status"]?.stringValue != "deleted"
            }
            guard !taken else {
                return .error(409, "Workspace \"\(name)\" already exists.", validations: [
                    ValidationError(field: "name", detail: "This value is already in use and should be unique."),
                ])
            }
            let resolved = DemoParameters.resolve(versionID, previous: [], requested: requested)
            guard resolved.errors.isEmpty else {
                return .error(400, "Unable to validate parameters", validations: resolved.errors)
            }
            guard let index = state.addWorkspace(named: name, versionID: versionID, now: now) else { return .resourceNotFound }
            _ = run("start", index, versionID: versionID, values: resolved.values, now: now, state: &state)
            return .json(state.workspaces[index], status: 201)
        }
    }
}

extension DemoState {
    /// A workspace's builds, newest first.
    func builds(of workspaceID: String) -> [JSONValue] {
        json["workspace-builds"]?[workspaceID]?.arrayValue ?? []
    }

    func isDeleted(_ workspaceID: String) -> Bool {
        workspaceIndex(workspaceID).map { workspaces[$0]["latest_build"]?["status"]?.stringValue == "deleted" } ?? false
    }

    func build(_ id: String) -> JSONValue? {
        (json["workspace-builds"]?.objectValue ?? [:]).values
            .flatMap { $0.arrayValue ?? [] }
            .first { $0["id"]?.stringValue == id }
    }

    /// Writes a workspace's latest build, in the workspace and in its
    /// history, and tells the workspace's watchers.
    mutating func setLatestBuild(_ index: Int, _ build: JSONValue) {
        workspaces[index].set("latest_build", build)
        let workspaceID = workspaces[index]["id"]?.stringValue ?? ""
        var history = builds(of: workspaceID)
        if let position = history.firstIndex(where: { $0["id"] == build["id"] }) {
            history[position] = build
        } else {
            history.insert(build, at: 0)
        }
        json["workspace-builds"]?.set(workspaceID, .array(history))
        publishWorkspace(index)
    }

    /// Adds a workspace without a build, its agent waiting for the first
    /// one: a copy of the template's first workspace under new IDs.
    mutating func addWorkspace(named name: String, versionID: String, now: Date) -> Int? {
        guard let source = originalWorkspaces.first(where: { $0["template_active_version_id"]?.stringValue == versionID }),
              let sourceID = source["id"]?.stringValue, let sourceName = source["name"]?.stringValue else { return nil }
        let running = (source["latest_build"]?["resources"]?.arrayValue ?? []).flatMap { $0["agents"]?.arrayValue ?? [] }
        let agents = running.isEmpty ? parkedAgents[sourceID] ?? [] : running
        let id = Self.newID()
        var names = [sourceID: id, sourceName: name]
        for agentID in agents.compactMap({ $0["id"]?.stringValue }) { names[agentID] = Self.newID() }
        for (old, new) in names where old != sourceID && old != sourceName {
            for fixture in ["agent-logs", "listening-ports"] {
                if let value = json[fixture]?[old] { json[fixture]?.set(new, value.replacing(names)) }
            }
        }
        let stamp = JSONValue.string(Timestamp(date: now).rawValue)
        var workspace = source.replacing(names)
        for key in ["created_at", "updated_at", "last_used_at"] { workspace.set(key, stamp) }
        workspace.set("favorite", .bool(false))
        workspace.set("dormant_at", .null)
        var build = workspace["latest_build"] ?? .object([:])
        build.set("build_number", .number(0))
        build.set("resources", .array((build["resources"]?.arrayValue ?? []).map { resource in
            var resource = resource
            if resource["agents"] != nil { resource.set("agents", .array([])) }
            return resource
        }))
        workspace.set("latest_build", build)
        parkedAgents[id] = agents.map { $0.replacing(names) }
        workspaces.append(workspace)
        // `beginBuild` takes the logs of an earlier start.
        firstBuildSource[id] = sourceID
        return workspaces.count - 1
    }

    private func name(at index: Int) -> String { workspaces[index]["name"]?.stringValue ?? "" }

    /// The next build of a workspace, running. Its logs are those of the
    /// workspace's last build with the same transition. A build on another
    /// template version moves the workspace to it, so an update clears
    /// `outdated`.
    mutating func beginBuild(_ index: Int, transition: String, versionID: String? = nil, now: Date) -> JSONValue {
        let workspaceID = workspaces[index]["id"]?.stringValue ?? ""
        let stamp = JSONValue.string(Timestamp(date: now).rawValue)
        let buildID = DemoState.newID()
        let sourceID = firstBuildSource.removeValue(forKey: workspaceID)
        let history = builds(of: sourceID ?? workspaceID)
        let names = sourceID.flatMap(workspaceIndex).map { [name(at: $0): name(at: index)] } ?? [:]
        let model = history.first { $0["transition"]?.stringValue == transition } ?? history.first
        if let logs = model?["id"]?.stringValue.flatMap({ json["build-logs"]?[$0]?.arrayValue }) {
            // The same lines, starting now.
            let time = { (log: JSONValue) in log["created_at"]?.stringValue.flatMap { Timestamp(rfc3339: $0) }?.date }
            let offset = now.timeIntervalSince(logs.first.flatMap(time) ?? now)
            json["build-logs"]?.set(buildID, .array(logs.map { log in
                var log = log.replacing(names)
                if let at = time(log) { log.set("created_at", .string(Timestamp(date: at.addingTimeInterval(offset)).rawValue)) }
                return log
            }))
        }
        var build = workspaces[index]["latest_build"] ?? .object([:])
        build.set("id", .string(buildID))
        build.set("build_number", .number((build["build_number"]?.doubleValue ?? 0) + 1))
        build.set("transition", .string(transition))
        build.set("status", .string(["start": "starting", "delete": "deleting"][transition] ?? "stopping"))
        build.set("reason", .string("initiator"))
        if let versionID, let version = json["template-versions"]?[versionID] {
            build.set("template_version_id", .string(versionID))
            build.set("template_version_name", version["name"] ?? .string(""))
            let active = workspaces[index]["template_active_version_id"]?.stringValue
            workspaces[index].set("outdated", .bool(versionID != active))
        }
        build.set("created_at", stamp)
        build.set("updated_at", stamp)
        var job = build["job"] ?? .object([:])
        job.set("id", .string(DemoState.newID()))
        job.set("status", .string("running"))
        job.set("created_at", stamp)
        job.set("started_at", stamp)
        job.set("completed_at", .null)
        build.set("job", job)
        setLatestBuild(index, build)
        return build
    }

    /// The build is over: a stopped workspace has no agent, a deleted one
    /// has no resources and leaves the list, and a started one has the agent it had before, connected again.
    mutating func finishBuild(workspaceID: String, buildID: String, now: Date) {
        runningBuilds[workspaceID] = nil
        guard let index = workspaceIndex(workspaceID), var build = workspaces[index]["latest_build"],
              build["id"]?.stringValue == buildID
        else { return }
        let stamp = JSONValue.string(Timestamp(date: now).rawValue)
        let transition = build["transition"]?.stringValue
        let starting = transition == "start"
        build.set("status", .string(starting ? "running" : transition == "delete" ? "deleted" : "stopped"))
        build.set("updated_at", stamp)
        var job = build["job"] ?? .object([:])
        job.set("status", .string("succeeded"))
        job.set("completed_at", stamp)
        build.set("job", job)
        var resources = build["resources"]?.arrayValue ?? []
        if starting {
            if !resources.isEmpty, let agents = parkedAgents.removeValue(forKey: workspaceID) {
                resources[0].set("agents", .array(agents.map { agent in
                    var agent = agent
                    for key in ["first_connected_at", "last_connected_at", "started_at", "ready_at", "updated_at"] {
                        agent.set(key, stamp)
                    }
                    return agent
                }))
            }
        } else {
            let agents = resources.flatMap { $0["agents"]?.arrayValue ?? [] }
            if !agents.isEmpty { parkedAgents[workspaceID] = agents }
            for position in resources.indices {
                resources[position].set("agents", .array([]))
            }
        }
        build.set("resources", .array(transition == "delete" ? [] : resources))
        setLatestBuild(index, build)
        // The workspace's chats follow it to its new build and agent.
        for chat in chats.indices where chats[chat].chat.workspaceID == workspaceID {
            var bound = chats[chat].chat
            bind(&bound, toWorkspace: workspaceID)
            chats[chat].chat = bound
        }
    }
}

private extension JSONValue {
    /// The value with each of `names` in its strings and keys replaced.
    func replacing(_ names: [String: String]) -> JSONValue {
        func replaced(_ text: String) -> String {
            names.reduce(text) { $0.replacingOccurrences(of: $1.key, with: $1.value) }
        }
        return switch self {
        case .string(let text): .string(replaced(text))
        case .array(let values): .array(values.map { $0.replacing(names) })
        case .object(let values):
            .object(Dictionary(uniqueKeysWithValues: values.map { (replaced($0.key), $0.value.replacing(names)) }))
        default: self
        }
    }
}

/// `WorkspacesResponse`.
private struct WorkspaceList: Encodable {
    var workspaces: [JSONValue]
    var count: Int
}
