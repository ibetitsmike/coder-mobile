import CoderAPI
import CoderModels
import Foundation

/// Projects (docs/04 section 11): the demo user's own, with their
/// instructions, skills and pins, and one another user shares with them.
extension DemoServer {
    func projectRoutes(_ request: DemoRequest) -> DemoResponse? {
        if request.match("GET", "/api/experimental/chats/projects") != nil { return .json(state.value.projects) }
        if request.match("GET", "/api/experimental/chats/projects/summaries") != nil { return .json(state.value.projectSummaries) }
        if request.match("PUT", "/api/experimental/chats/projects/pins/order") != nil { return reorderPins(request) }
        if request.match("POST", "/api/experimental/organizations/*/chats/projects") != nil { return createProject(request) }
        let segments = request.segments
        guard segments.count >= 7, segments.starts(with: ["api", "experimental", "organizations"]),
              segments[4] == "chats", segments[5] == "projects"
        else { return nil }
        let projectID = segments[6], rest = Array(segments.dropFirst(7))
        let now = now()
        return state.withLock { state in
            guard let index = state.projectIndex(projectID) else { return .error(404, "Chat project not found.") }
            let isOwn = state.projects[index]["owner_id"]?.stringValue == state.user.id
            switch (request.method, rest.first, rest.count) {
            case ("PATCH", nil, _) where !isOwn, ("DELETE", nil, _) where !isOwn:
                // `permissions.update` and `delete` are false on a shared project.
                return .forbidden
            case ("PATCH", nil, _):
                guard let update = request.json?.objectValue else { return .invalidBody }
                for key in ["name", "description", "icon", "limit_templates", "default_template"] {
                    if let value = update[key] { state.projects[index].set(key, value) }
                }
                state.projects[index].set("updated_at", .string(Timestamp(date: now).rawValue))
                return .json(state.projects[index])
            case ("PUT", "pin", 1):
                // A pinned project keeps its place (`PinChatProject`).
                if state.projectPins[projectID] == nil {
                    state.projectPins[projectID] = (state.projectPins.values.max() ?? 0) + 1
                }
                return .noContent
            case ("DELETE", "pin", 1):
                state.projectPins[projectID] = nil
                return .noContent
            case ("DELETE", nil, _):
                state.projects.remove(at: index)
                state.projectPins[projectID] = nil
                state.projectInstructions[projectID] = nil
                state.projectSkills[projectID] = nil
                state.projectACLs[projectID] = nil
                // The project's chats stay, in no project.
                for chat in state.chats.indices where state.chats[chat].chat.projectID == projectID {
                    state.chats[chat].chat.projectID = nil
                }
                return .noContent
            case ("GET", "instructions", 1):
                return .json(state.projectInstructions[projectID] ?? ChatProjectInstructions(projectID: projectID, instructions: ""))
            case ("PUT", "instructions", 1):
                guard let update = request.decoded(UpdateChatProjectInstructionsRequest.self) else { return .invalidBody }
                let instructions = ChatProjectInstructions(
                    projectID: projectID, instructions: update.instructions,
                    updatedBy: MinimalUser(id: state.user.id, username: state.user.username, name: state.user.name, avatarURL: ""),
                    updatedAt: Timestamp(date: now)
                )
                state.projectInstructions[projectID] = instructions
                return .json(instructions)
            case ("DELETE", "instructions", 1):
                state.projectInstructions[projectID] = nil
                return .noContent
            case ("GET", "acl", 1):
                return .json(state.projectACLs[projectID] ?? ChatProjectACL(
                    owner: MinimalUser(id: state.user.id, username: state.user.username, name: state.user.name, avatarURL: ""),
                    users: [], groups: []
                ))
            case ("PATCH", "acl", 1):
                // `permissions.share` is false, so nothing sends this.
                return .forbidden
            case (_, "skills", 1), (_, "skills", 2):
                return DemoState.skillRoute(
                    request, name: rest.dropFirst().first, project: true, in: &state.projectSkills[projectID, default: []], now: now
                )
            default:
                return .routeNotFound
            }
        }
    }

    /// `ReorderChatProjectPins`: the listed pins in that order, then the
    /// others in their current order; unpinned IDs are ignored.
    private func reorderPins(_ request: DemoRequest) -> DemoResponse {
        guard let body = request.decoded(ReorderChatProjectPinsRequest.self) else { return .invalidBody }
        return state.withLock { state in
            let current = state.projectPins.sorted { ($0.value, $0.key) < ($1.value, $1.key) }.map(\.key)
            let listed = body.projectIDs.filter { state.projectPins[$0] != nil }
            var order: [String] = []
            for id in listed + current where !order.contains(id) {
                order.append(id)
            }
            for (position, id) in order.enumerated() {
                state.projectPins[id] = position + 1
            }
            return .noContent
        }
    }

    private func createProject(_ request: DemoRequest) -> DemoResponse {
        guard let body = request.json, let name = body["name"]?.stringValue else { return .invalidBody }
        let now = JSONValue.string(Timestamp(date: now()).rawValue)
        return state.withLock { state in
            // `ChatProject`, with the fields of the demo's other projects.
            let project = JSONValue.object([
                "id": .string(DemoState.newID()),
                "organization_id": .string(state.user.organizationIDs.first ?? ""),
                "owner_id": .string(state.user.id),
                "name": .string(name),
                "description": body["description"] ?? .string(""),
                "icon": body["icon"] ?? .string(""),
                "limit_templates": body["limit_templates"] ?? .bool(false),
                "templates": .array([]),
                "hidden_template_count": .number(0),
                "default_template": body["default_template"] ?? .null,
                "member_count": .number(0),
                "group_count": .number(0),
                "shared_with_everyone": .bool(false),
                "created_at": now,
                "updated_at": now,
                "permissions": .object(["update": .bool(true), "delete": .bool(true), "share": .bool(false)]),
            ])
            state.projects.append(project)
            return .json(project, status: 201)
        }
    }
}

extension DemoState {
    func projectIndex(_ id: String) -> Int? {
        projects.firstIndex { $0["id"]?.stringValue == id }
    }

    /// `GetChatProjectSummariesByUserID`: the pin and the user's own
    /// top-level, unarchived chats per project, in project order.
    var projectSummaries: [ChatProjectSummary] {
        let own = chats.map(\.chat).filter { $0.ownerID == user.id && $0.parentChatID == nil && !$0.archived }
        return projects.compactMap { $0["id"]?.stringValue }.map { projectID in
            let chats = own.filter { $0.projectID == projectID }
            return ChatProjectSummary(
                projectID: projectID,
                pinned: projectPins[projectID] != nil,
                pinOrder: projectPins[projectID] ?? 0,
                ownChatCount: chats.count,
                ownUnreadCount: chats.filter(\.hasUnread).count,
                ownRunning: chats.contains { $0.status == .running || $0.status == .interrupting },
                ownNeedsAttention: chats.contains { [.requiresAction, .error, .paused].contains($0.status) },
                lastActivityAt: chats.map(\.updatedAt).max()
            )
        }
    }
}
