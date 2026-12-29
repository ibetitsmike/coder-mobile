#if DEBUG
import AutomationsFeature
import CoderAPI
import CoderModels
import Foundation
import SwiftUI

private actor AutomationHarnessRows {
    private var rows: [[String: Any]]

    init(data: [Data]) {
        self.rows = data.map {
            try! JSONSerialization.jsonObject(with: $0) as! [String: Any]
        }
    }

    func list(_ organizationID: String) -> [Automation] {
        rows.filter { $0["organization_id"] as? String == organizationID }.map(decode)
    }

    func automation(_ ref: AutomationRef) throws -> Automation {
        guard let row = rows.first(where: { matches($0, ref) }) else {
            throw APIError.http(status: 404, response: nil, body: nil)
        }
        return decode(row)
    }

    func setEnabled(_ ref: AutomationRef, _ enabled: Bool) throws -> Automation {
        guard let index = rows.firstIndex(where: { matches($0, ref) }) else {
            throw APIError.http(status: 404, response: nil, body: nil)
        }
        rows[index]["enabled"] = enabled
        return decode(rows[index])
    }

    func delete(_ ref: AutomationRef) {
        rows.removeAll { matches($0, ref) }
    }

    private func matches(_ row: [String: Any], _ ref: AutomationRef) -> Bool {
        row["id"] as? String == ref.id && row["organization_id"] as? String == ref.organizationID
    }

    private func decode(_ row: [String: Any]) -> Automation {
        let data = try! JSONSerialization.data(withJSONObject: row)
        return try! WireJSON.decoder.decode(Automation.self, from: data)
    }
}

@MainActor
enum AutomationsHarness {
    nonisolated static let screenIDs = [
        "Debug-Automations-Row", "Debug-Automations", "Debug-Automations-Empty",
        "Debug-Automations-Failed", "Debug-Automations-Unavailable", "Debug-Automations-Offline",
        "Debug-Automations-Page", "Debug-Automations-PageEvent", "Debug-Automations-PageGone",
        "Debug-Automations-Actions", "Debug-Automations-RunLost", "Debug-Automations-NoAccess",
    ]

    private enum Fixture {
        case row, list, empty, failed, unavailable, offline, page, pageEvent, pageGone
        case actions, runLost, noAccess
    }
    private nonisolated static let fixtures: [String: Fixture] = [
        "Debug-Automations-Row": .row, "Debug-Automations": .list,
        "Debug-Automations-Empty": .empty, "Debug-Automations-Failed": .failed,
        "Debug-Automations-Unavailable": .unavailable, "Debug-Automations-Offline": .offline,
        "Debug-Automations-Page": .page, "Debug-Automations-PageEvent": .pageEvent,
        "Debug-Automations-PageGone": .pageGone, "Debug-Automations-Actions": .actions,
        "Debug-Automations-RunLost": .runLost, "Debug-Automations-NoAccess": .noAccess,
    ]

    private static let rowID = "Debug-Automations-Row"
    private static let coderID = "0a000000-0000-4000-8000-000000000001"
    private static let platformID = "0a000000-0000-4000-8000-000000000002"
    private static let userID = "00000000-0000-0000-0000-000000000001"
    private static let otherUserID = "00000000-0000-0000-0000-000000000002"
    private static let modelID = "0d000000-0000-4000-8000-000000000001"
    private static let projectID = "0e000000-0000-4000-8000-000000000001"
    private static let chatID = "0c000000-0000-4000-8000-000000000001"

    private static func organizations(now: Date) -> [Organization] {
        [(coderID, "coder", "Coder", true), (platformID, "platform", "Platform", false)].map {
            id, name, displayName, isDefault in
            AgentsHarness.decode(Organization.self, [
                "id": id, "name": name, "display_name": displayName, "icon": "", "description": "",
                "created_at": AgentsHarness.stamp(now), "updated_at": AgentsHarness.stamp(now),
                "is_default": isDefault, "default_org_member_roles": [String](),
            ])
        }
    }

    private static func rowObject(
        _ id: String, _ organizationID: String, _ name: String,
        ownerID: String = userID, kind: String = "schedule", enabled: Bool = true,
        targetMode: String = "new_chat", cron: String? = nil, timeZone: String? = nil,
        event: [String: Any]? = nil, nextRuns: [Date] = [], lastRun: [String: Any]? = nil,
        prompt: String = "Summarize what changed."
    ) -> [String: Any] {
        let existing = targetMode == "existing_chat"
        let model: Any = existing ? NSNull() : modelID
        let project: Any = existing ? NSNull() : projectID
        let targetChatID: Any = existing ? chatID : NSNull()
        let targetChat: Any = existing ? ["title": "Release notes", "archived": false] : NSNull()
        let cronValue: Any = cron.map { $0 as Any } ?? NSNull()
        let zoneValue: Any = timeZone.map { $0 as Any } ?? NSNull()
        let eventValue: Any = event.map { $0 as Any } ?? NSNull()
        let lastRunValue: Any = lastRun.map { $0 as Any } ?? NSNull()
        let nextRun: Any = nextRuns.first.map { AgentsHarness.stamp($0) as Any } ?? NSNull()
        return [
            "id": id, "organization_id": organizationID, "owner_id": ownerID,
            "owner": ["id": ownerID, "username": ownerID == userID ? "jordan" : "sam",
                      "name": ownerID == userID ? "Jordan Lee" : "Sam Ortiz"],
            "name": name, "prompt": prompt, "kind": kind, "enabled": enabled,
            "target_mode": targetMode, "new_chat_model_config_id": model, "project_id": project,
            "target_chat_id": targetChatID, "target_chat": targetChat,
            "schedule_cron": cronValue, "schedule_time_zone": zoneValue, "event": eventValue,
            "schedule_next_run_at": nextRun, "next_run_times": nextRuns.map { AgentsHarness.stamp($0) },
            "last_run": lastRunValue,
        ]
    }

    private static func rowObjects(now: Date) -> [[String: Any]] {
        let morningRuns = (0..<5).map { now.addingTimeInterval(TimeInterval($0 + 1) * 86_400) }
        return [
            rowObject("0f000000-0000-4000-8000-000000000001", coderID, "Morning summary",
                cron: "0 9 * * 1-5", timeZone: "Europe/Berlin", nextRuns: morningRuns,
                lastRun: ["at": AgentsHarness.stamp(now.addingTimeInterval(-3600)),
                          "outcome": "accepted", "reason": "", "chat_id": chatID],
                prompt: "Summarize what changed.\nList the open pull requests.\nKeep the summary short."),
            rowObject("0f000000-0000-4000-8000-000000000002", coderID, "Nightly build",
                ownerID: otherUserID, cron: "0 2 * * *", timeZone: "UTC",
                nextRuns: [now.addingTimeInterval(7200)],
                lastRun: ["at": AgentsHarness.stamp(now.addingTimeInterval(-7200)),
                          "outcome": "refused", "reason": "model_unavailable", "chat_id": NSNull()]),
            rowObject("0f000000-0000-4000-8000-000000000003", coderID, "Check the queue",
                targetMode: "existing_chat", cron: "*/30 * * * *", timeZone: "UTC",
                nextRuns: [now.addingTimeInterval(1800)],
                lastRun: ["at": AgentsHarness.stamp(now.addingTimeInterval(-1800)),
                          "outcome": "skipped", "reason": "chat_busy", "chat_id": chatID]),
            rowObject("0f000000-0000-4000-8000-000000000004", coderID, "Release notes",
                enabled: false, cron: "0 9 1 * *", timeZone: "Europe/Berlin"),
            rowObject("0f000000-0000-4000-8000-000000000005", coderID, "New issues",
                kind: "mcp_event", targetMode: "existing_chat",
                event: ["event_name": "issue.created", "state": "active"]),
            rowObject("0f000000-0000-4000-8000-000000000006", platformID, "Old hook",
                kind: "mcp_event", targetMode: "existing_chat",
                event: ["event_name": "issue.created", "state": "terminated"]),
        ]
    }

    static func screen(_ id: String) -> AnyView {
        let fixture = fixtures[id]!
        let now = Date()
        let rowObjects = Self.rowObjects(now: now)
        let rows = rowObjects.map { AgentsHarness.decode(Automation.self, $0) }
        let rowData = rowObjects.map { try! JSONSerialization.data(withJSONObject: $0) }
        let changedRows = AutomationHarnessRows(data: rowData)
        let acceptedRun = AgentsHarness.decode(AutomationRun.self, [
            "at": AgentsHarness.stamp(now), "outcome": "accepted", "reason": "", "chat_id": chatID,
        ])
        let organizations = Self.organizations(now: now)
        let isPage = fixture == .page || fixture == .pageEvent || fixture == .pageGone
            || fixture == .runLost || fixture == .noAccess
        let pageRow = fixture == .pageEvent ? rows[4] : rows[0]
        let platformOrganizationID = platformID
        let service = AutomationsService(
            organizations: { organizations },
            list: { organizationID, _ in
                if fixture == .unavailable { throw APIError.http(status: 404, response: nil, body: nil) }
                if fixture == .failed, organizationID == platformOrganizationID {
                    throw APIError.http(status: 500, response: nil, body: nil)
                }
                if fixture == .empty || fixture == .pageGone { return [] }
                return await changedRows.list(organizationID)
            },
            authorize: { request in
                let allowed = fixture != .noAccess
                return request.checks.mapValues { _ in allowed }
            },
            automation: { ref in
                if fixture == .pageGone { throw APIError.http(status: 404, response: nil, body: nil) }
                return try await changedRows.automation(ref)
            },
            setEnabled: { ref, enabled in
                if fixture == .actions { return try await changedRows.setEnabled(ref, enabled) }
                guard let row = rows.first(where: { $0.ref == ref }) else {
                    throw URLError(.badServerResponse)
                }
                return row
            },
            run: { _ in
                if fixture == .runLost {
                    throw APIError.transport(code: NSURLErrorNetworkConnectionLost, description: "")
                }
                if fixture == .actions { try await Task.sleep(for: .seconds(1)) }
                return acceptedRun
            },
            delete: { ref in
                if fixture == .actions { await changedRows.delete(ref) }
            },
            create: { _, _ in throw URLError(.badServerResponse) },
            edit: { _, _ in throw URLError(.badServerResponse) },
            modelName: { _, _ in "Sonnet 5.5" },
            projectName: { _ in "Mobile" },
            canCreate: { _ in [] },
            models: { _ in [] },
            projects: { [] },
            chats: { _, _ in [] }
        )
        let feed = AutomationFeed(service: service)
        let acts = AutomationActs(feed: feed)
        let makePage = { (ref: AutomationRef, known: Automation?) -> AutomationPageView in
            AutomationPageView(
                feed: feed, acts: acts, ref: ref, known: known, userID: userID,
                isOffline: fixture == .offline, onOpenChat: { _ in }
            )
        }
        let automations: (() -> AnyView)? = {
            if isPage {
                return AnyView(makePage(pageRow.ref, fixture == .pageGone ? nil : pageRow))
            }
            return AnyView(AutomationsListView(
                feed: feed, acts: acts, userID: userID, isOffline: fixture == .offline,
                onOpenChat: { _ in }
            ) { ref, known in makePage(ref, known) })
        }
        return AnyView(HarnessSettings(
            route: id == rowID ? nil : .automations,
            automations: automations
        ).task {
            if id == rowID || isPage { await feed.refresh() }
        })
    }
}
#endif
