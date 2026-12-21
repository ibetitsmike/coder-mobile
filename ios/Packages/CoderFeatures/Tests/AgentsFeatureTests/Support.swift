import CoderModels
import Foundation

// Fixture builders for the Agents list tests. The keys mirror
// CoderApp/CoderApp/Harness/AgentsHarness.swift.

func decodeFixture<T: Decodable>(_ type: T.Type, _ object: Any) -> T {
    let data = try! JSONSerialization.data(withJSONObject: object)
    do {
        return try WireJSON.decoder.decode(T.self, from: data)
    } catch {
        fatalError("Test fixture for \(T.self) does not decode: \(error)")
    }
}

func stamp(_ date: Date) -> String {
    Timestamp(date: date).rawValue
}

func parseStamp(_ string: String) -> Date {
    Timestamp(rfc3339: string)!.date
}

let testCalendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}()

func chatObject(
    id: String,
    ownerID: String = "me",
    status: String = "waiting",
    updatedAt: String,
    extra: [String: Any] = [:]
) -> [String: Any] {
    var object: [String: Any] = [
        "id": id,
        "organization_id": "6f1c2a0e-0000-4000-8000-0000000000a0",
        "owner_id": ownerID,
        "last_model_config_id": "",
        "title": "Chat \(id)",
        "title_source": "generated",
        "title_updated_at": updatedAt,
        "status": status,
        "created_at": updatedAt,
        "updated_at": updatedAt,
        "archived": false,
        "shared": false,
        "pin_order": 0,
        "mcp_server_ids": [],
        "labels": [:],
        "has_unread": false,
        "client_type": "ui",
        "children": [],
    ]
    object.merge(extra) { $1 }
    return object
}

func makeChat(
    id: String,
    ownerID: String = "me",
    status: String = "waiting",
    updatedAt: String,
    extra: [String: Any] = [:]
) -> Chat {
    decodeFixture(Chat.self, chatObject(id: id, ownerID: ownerID, status: status, updatedAt: updatedAt, extra: extra))
}

func makeProject(
    id: String,
    name: String,
    organizationID: String = "6f1c2a0e-0000-4000-8000-0000000000a0",
    description: String = ""
) -> ChatProject {
    decodeFixture(ChatProject.self, [
        "id": id,
        "organization_id": organizationID,
        "owner_id": "me",
        "name": name,
        "description": description,
        "icon": "",
        "limit_templates": false,
        "templates": [],
        "hidden_template_count": 0,
        "created_at": "2026-06-01T00:00:00Z",
        "updated_at": "2026-06-01T00:00:00Z",
        "permissions": ["update": true, "delete": true, "share": true],
    ])
}

func makeModel(id: String, displayName: String, model: String) -> ChatModel {
    decodeFixture(ChatModel.self, [
        "id": id,
        "organization_id": "6f1c2a0e-0000-4000-8000-0000000000a0",
        "ai_provider_id": "6f1c2a0e-0000-4000-8000-0000000000a0",
        "model": model,
        "display_name": displayName,
        "enabled": true,
        "is_default": true,
        "context_limit": 200_000,
        "compression_threshold": 75,
        "created_at": "2026-06-01T00:00:00Z",
        "updated_at": "2026-06-01T00:00:00Z",
    ])
}

func makeOrganization(
    id: String = "6f1c2a0e-0000-4000-8000-0000000000a0",
    name: String = "coder",
    displayName: String = "Coder"
) -> Organization {
    decodeFixture(Organization.self, [
        "id": id,
        "name": name,
        "display_name": displayName,
        "icon": "",
        "description": "",
        "created_at": "2026-06-01T00:00:00Z",
        "updated_at": "2026-06-01T00:00:00Z",
        "is_default": true,
        "default_org_member_roles": [],
    ])
}
