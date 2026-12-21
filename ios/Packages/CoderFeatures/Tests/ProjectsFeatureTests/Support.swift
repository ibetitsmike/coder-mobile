import CoderAPI
import CoderModels
import Foundation
import SkillsKit
import Testing
@testable import ProjectsFeature

func decodeJSON<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
    try WireJSON.decoder.decode(T.self, from: JSONSerialization.data(withJSONObject: object))
}

func timestamp(_ date: Date) -> Timestamp {
    Timestamp(date: date)
}

let referenceNow = Date(timeIntervalSince1970: 1_795_000_000)

/// Records the requests a stub service received.
final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []

    func append(_ entry: String) { lock.withLock { entries.append(entry) } }
    var calls: [String] { lock.withLock { entries } }
}/// A mutable chat list the known-chats closure reads.
final class ChatList: @unchecked Sendable {
    var chats: [Chat] = []
}

/// Waits for a condition the model reaches through its own tasks.
@MainActor
func until(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    for _ in 0..<400 {
        if condition() { return }
        await Task.yield()
    }
    Issue.record("condition not reached", sourceLocation: sourceLocation)
}

// MARK: Wire builders

func project(
    _ id: String,
    ownerID: String = "user-me",
    organizationID: String = "org-a",
    name: String? = nil,
    description: String = "",
    canUpdate: Bool = true,
    canDelete: Bool = true,
    members: (count: Int, groups: Int, everyone: Bool)? = nil
) throws -> ChatProject {
    var object: [String: Any] = [
        "id": id,
        "organization_id": organizationID,
        "owner_id": ownerID,
        "name": name ?? id,
        "description": description,
        "icon": "",
        "limit_templates": false,
        "templates": [[String: Any]](),
        "hidden_template_count": 0,
        "created_at": timestamp(referenceNow).rawValue,
        "updated_at": timestamp(referenceNow).rawValue,
        "permissions": ["update": canUpdate, "delete": canDelete, "share": true],
    ]
    if let members {
        object["member_count"] = members.count
        object["group_count"] = members.groups
        object["shared_with_everyone"] = members.everyone
    }
    return try decodeJSON(ChatProject.self, object)
}

func organization(_ id: String, name: String, isDefault: Bool = false) throws -> Organization {
    try decodeJSON(Organization.self, [
        "id": id,
        "name": name,
        "display_name": "",
        "icon": "",
        "description": "",
        "created_at": timestamp(referenceNow).rawValue,
        "updated_at": timestamp(referenceNow).rawValue,
        "is_default": isDefault,
        "default_org_member_roles": [String](),
    ])
}

func chat(
    _ id: String,
    ownerID: String = "user-me",
    projectID: String? = nil,
    status: String = "waiting",
    archived: Bool = false,
    pinOrder: Int = 0,
    parentChatID: String? = nil,
    hasUnread: Bool = false
) throws -> Chat {
    var object: [String: Any] = [
        "id": id,
        "organization_id": "org-a",
        "owner_id": ownerID,
        "last_model_config_id": "cfg-1",
        "title": "Chat \(id)",
        "title_source": "user",
        "title_updated_at": timestamp(referenceNow).rawValue,
        "status": status,
        "created_at": timestamp(referenceNow).rawValue,
        "updated_at": timestamp(referenceNow).rawValue,
        "archived": archived,
        "shared": false,
        "pin_order": pinOrder,
        "mcp_server_ids": [String](),
        "labels": [String: String](),
        "has_unread": hasUnread,
        "client_type": "ui",
        "children": [[String: Any]](),
    ]
    if let projectID { object["project_id"] = projectID }
    if let parentChatID { object["parent_chat_id"] = parentChatID }
    return try decodeJSON(Chat.self, object)
}

func aclUser(_ id: String, username: String, name: String? = nil, role: String = "use") throws -> ChatProjectUser {
    var object: [String: Any] = ["id": id, "username": username, "role": role]
    if let name { object["name"] = name }
    return try decodeJSON(ChatProjectUser.self, object)
}

func aclGroup(_ id: String, name: String, displayName: String = "", role: String = "use", organizationID: String = "org-a") throws -> ChatProjectGroup {
    try decodeJSON(ChatProjectGroup.self, [
        "id": id,
        "name": name,
        "display_name": displayName,
        "organization_id": organizationID,
        "members": [[String: Any]](),
        "total_member_count": 5,
        "avatar_url": "",
        "quota_allowance": 0,
        "source": "user",
        "organization_name": "org-a",
        "organization_display_name": "Alpha",
        "role": role,
    ])
}

func acl(owner: MinimalUser, users: [ChatProjectUser], groups: [ChatProjectGroup]) -> ChatProjectACL {
    ChatProjectACL(owner: owner, users: users, groups: groups)
}

func minimalUser(_ id: String, username: String, name: String? = nil) -> MinimalUser {
    MinimalUser(id: id, username: username, name: name)
}

/// A stub service whose closures return canned values and record calls.
@MainActor
func makeService(
    log: CallLog? = nil,
    projects: [ChatProject] = [],
    organizations: [Organization] = [],
    chats: [Chat] = [],
    createdProject: ChatProject? = nil,
    aclResult: Result<ChatProjectACL, any Error>? = nil,
    skills: SkillsScope? = nil
) -> ProjectsService {
    var service = ProjectsService(
        projects: {
            log?.append("projects")
            return projects
        },
        organizations: {
            log?.append("organizations")
            return organizations
        },
        chats: { projectID, q, offset in
            log?.append("chats \(projectID) \(q) \(offset)")
            return offset == 0 ? chats : []
        }
    )
    if let createdProject {
        service.create = { organizationID, request in
            log?.append("create \(organizationID) \(request.name) \(request.description) \(request.icon ?? "")")
            return createdProject
        }
    }
    if let aclResult {
        service.acl = { _ in try aclResult.get() }
    }
    if let skills {
        service.skills = { _ in skills }
    }
    return service
}

func isNotFound(_ content: ProjectPageModel.Content) -> Bool {
    if case .notFound = content { return true }
    return false
}