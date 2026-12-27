#if DEBUG
import CoderAPI
import CoderModels
import Foundation
import SwiftUI
import WorkspacesFeature
@MainActor struct HarnessSchedule {
    enum Fixture {
        /// Editable with the standard weekday schedule.
        case editable
        /// Read-only because update permission is denied.
        case readOnly
        /// The template blocks user autostart and autostop.
        case blocked
        /// The workspace starts at two times on Monday.
        case twiceADay
        /// Autostop fails with a validation error.
        case failing
    }
    var fixture: Fixture
    var opens = true
    func apply(to service: inout WorkspacesService) {
        let fixture = fixture
        service.permissions = { _ in
            ["updateWorkspace": fixture != .readOnly, "readWorkspace": true]
        }
        let baseTemplate = service.template
        service.template = { id in
            var value = try await baseTemplate(id)
            value.allowUserAutostart = fixture != .blocked
            value.allowUserAutostop = fixture != .blocked
            value.autostartRequirement = TemplateAutostartRequirement(daysOfWeek: ["monday", "tuesday", "wednesday", "thursday", "friday"])
            value.defaultTTLMs = 28_800_000
            value.activityBumpMs = 3_600_000
            return value
        }
        let baseWorkspace = service.workspace
        service.workspace = { owner, name in
            var value = try await baseWorkspace(owner, name)
            value.autostartSchedule = fixture == .twiceADay ? "CRON_TZ=UTC 0 9,17 * * 1" : "CRON_TZ=Europe/Berlin 30 9 * * 1-5"
            value.ttlMs = 5_400_000
            value.latestBuild.deadlineChange = Self.change(fixture == .readOnly)
            return value
        }
        service.setAutostart = { _, _ in try await Task.sleep(for: .milliseconds(400)) }
        service.extend = { _, _ in try await Task.sleep(for: .milliseconds(400)) }
        service.setAutostop = { _, _ in
            try await Task.sleep(for: .milliseconds(400))
            if fixture == .failing {
                throw APIError.http(status: 400, response: APIErrorResponse(message: "Validation failed.", detail: "Time until shutdown must be below the template's limit."), body: nil)
            }
        }
    }
    private nonisolated static func change(_ readOnly: Bool) -> WorkspaceDeadlineChange {
        let sources: [Any] = readOnly ? [] : [
            ["type": "app", "display_name": "VS Code Desktop"],
            ["type": "app", "display_name": "Cursor"],
            ["type": "app", "display_name": "SSH"],
            ["type": "connection", "display_name": "Open connection"],
        ]
        let object: [String: Any] = [
            "reason": readOnly ? "user_changed" : "activity",
            "changed_at": Date().addingTimeInterval(-120).formatted(.iso8601),
            "changed_by": readOnly ? (["username": "ada"] as Any) : (NSNull() as Any),
            "sources": sources,
        ]
        return try! WireJSON.decoder.decode(WorkspaceDeadlineChange.self, from: JSONSerialization.data(withJSONObject: object))
    }
    nonisolated static let screenIDs = [
        "Debug-WorkspaceSchedule", "Debug-WorkspaceSchedule-ReadOnly", "Debug-WorkspaceSchedule-Blocked",
        "Debug-WorkspaceSchedule-TwiceADay", "Debug-WorkspaceSchedule-Failing", "Debug-WorkspaceSchedule-Entry",
        "Debug-WorkspaceSchedule-Reason",
    ]
    static func screen(_ id: String) -> AnyView {
        let fixtures: [String: Fixture] = [
            "Debug-WorkspaceSchedule": .editable, "Debug-WorkspaceSchedule-ReadOnly": .readOnly,
            "Debug-WorkspaceSchedule-Blocked": .blocked, "Debug-WorkspaceSchedule-TwiceADay": .twiceADay,
            "Debug-WorkspaceSchedule-Failing": .failing, "Debug-WorkspaceSchedule-Entry": .editable,
            "Debug-WorkspaceSchedule-Reason": .readOnly,
        ]
        return AnyView(HarnessWorkspaces(
            variant: .detail("coder-dev-jordan"),
            schedule: HarnessSchedule(fixture: fixtures[id]!, opens: !["Debug-WorkspaceSchedule-Entry", "Debug-WorkspaceSchedule-Reason"].contains(id))
        ))
    }
}
#endif
