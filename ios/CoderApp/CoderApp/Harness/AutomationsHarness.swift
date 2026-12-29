#if DEBUG
import AutomationsFeature
import CoderAPI
import CoderModels
import Foundation
import SwiftUI

@MainActor
enum AutomationsHarness {
    nonisolated static let screenIDs = [
        "Debug-Automations-Row", "Debug-Automations", "Debug-Automations-Empty",
        "Debug-Automations-Failed", "Debug-Automations-Unavailable", "Debug-Automations-Offline",
        "Debug-Automations-Page", "Debug-Automations-PageEvent", "Debug-Automations-PageGone",
    ]

    private enum Fixture { case row, list, empty, failed, unavailable, offline, page, pageEvent, pageGone }
    private nonisolated static let fixtures: [String: Fixture] = [
        "Debug-Automations-Row": .row, "Debug-Automations": .list,
        "Debug-Automations-Empty": .empty, "Debug-Automations-Failed": .failed,
        "Debug-Automations-Unavailable": .unavailable, "Debug-Automations-Offline": .offline,
        "Debug-Automations-Page": .page, "Debug-Automations-PageEvent": .pageEvent,
        "Debug-Automations-PageGone": .pageGone,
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

    private static func row(
        _ id: String, _ organizationID: String, _ name: String,
        ownerID: String = userID, kind: String = "schedule", enabled: Bool = true,
        targetMode: String = "new_chat", cron: String? = nil, timeZone: String? = nil,
        event: [String: Any]? = nil, nextRuns: [Date] = [], lastRun: [String: Any]? = nil,
        prompt: String = "Summarize what changed."
    ) -> Automation {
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
        return AgentsHarness.decode(Automation.self, [
            "id": id, "organization_id": organizationID, "owner_id": ownerID,
            "owner": ["id": ownerID, "username": ownerID == userID ? "jordan" : "sam",
                      "name": ownerID == userID ? "Jordan Lee" : "Sam Ortiz"],
            "name": name, "prompt": prompt, "kind": kind, "enabled": enabled,
            "target_mode": targetMode, "new_chat_model_config_id": model, "project_id": project,
            "target_chat_id": targetChatID, "target_chat": targetChat,
            "schedule_cron": cronValue, "schedule_time_zone": zoneValue, "event": eventValue,
            "schedule_next_run_at": nextRun, "next_run_times": nextRuns.map { AgentsHarness.stamp($0) },
            "last_run": lastRunValue,
        ])
    }

    private static func rows(now: Date) -> [Automation] {
        let morningRuns = (0..<5).map { now.addingTimeInterval(TimeInterval($0 + 1) * 86_400) }
        return [
            row("0f000000-0000-4000-8000-000000000001", coderID, "Morning summary",
                cron: "0 9 * * 1-5", timeZone: "Europe/Berlin", nextRuns: morningRuns,
                lastRun: ["at": AgentsHarness.stamp(now.addingTimeInterval(-3600)),
                          "outcome": "accepted", "reason": "", "chat_id": chatID],
                prompt: "Summarize what changed.\nList the open pull requests.\nKeep the summary short."),
            row("0f000000-0000-4000-8000-000000000002", coderID, "Nightly build",
                ownerID: otherUserID, cron: "0 2 * * *", timeZone: "UTC",
                nextRuns: [now.addingTimeInterval(7200)],
                lastRun: ["at": AgentsHarness.stamp(now.addingTimeInterval(-7200)),
                          "outcome": "refused", "reason": "model_unavailable", "chat_id": NSNull()]),
            row("0f000000-0000-4000-8000-000000000003", coderID, "Check the queue",
                targetMode: "existing_chat", cron: "*/30 * * * *", timeZone: "UTC",
                nextRuns: [now.addingTimeInterval(1800)],
                lastRun: ["at": AgentsHarness.stamp(now.addingTimeInterval(-1800)),
                          "outcome": "skipped", "reason": "chat_busy", "chat_id": chatID]),
            row("0f000000-0000-4000-8000-000000000004", coderID, "Release notes",
                enabled: false, cron: "0 9 1 * *", timeZone: "Europe/Berlin"),
            row("0f000000-0000-4000-8000-000000000005", coderID, "New issues",
                kind: "mcp_event", targetMode: "existing_chat",
                event: ["event_name": "issue.created", "state": "active"]),
            row("0f000000-0000-4000-8000-000000000006", platformID, "Old hook",
                kind: "mcp_event", targetMode: "existing_chat",
                event: ["event_name": "issue.created", "state": "terminated"]),
        ]
    }

    static func screen(_ id: String) -> AnyView {
        let fixture = fixtures[id]!
        let now = Date()
        let rows = Self.rows(now: now)
        let acceptedRun = AgentsHarness.decode(AutomationRun.self, [
            "at": AgentsHarness.stamp(now), "outcome": "accepted", "reason": "", "chat_id": chatID,
        ])
        let organizations = Self.organizations(now: now)
        let isPage = fixture == .page || fixture == .pageEvent || fixture == .pageGone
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
                return rows.filter { $0.organizationID == organizationID }
            },
            authorize: { request in request.checks.mapValues { _ in true } },
            automation: { ref in
                if fixture == .pageGone { throw APIError.http(status: 404, response: nil, body: nil) }
                guard let row = rows.first(where: { $0.ref == ref }) else {
                    throw APIError.http(status: 404, response: nil, body: nil)
                }
                return row
            },
            setEnabled: { ref, _ in
                guard let row = rows.first(where: { $0.ref == ref }) else {
                    throw URLError(.badServerResponse)
                }
                return row
            },
            run: { _ in acceptedRun },
            delete: { _ in },
            modelName: { _, _ in "Sonnet 5.5" },
            projectName: { _ in "Mobile" }
        )
        let feed = AutomationFeed(service: service)
        let makePage = { (ref: AutomationRef, known: Automation?) -> AutomationPageView in
            AutomationPageView(
                feed: feed, ref: ref, known: known, userID: userID,
                isOffline: fixture == .offline, onOpenChat: { _ in }
            )
        }
        let automations: (() -> AnyView)? = {
            if isPage {
                return AnyView(makePage(pageRow.ref, fixture == .pageGone ? nil : pageRow))
            }
            return AnyView(AutomationsListView(
                feed: feed, userID: userID, isOffline: fixture == .offline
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
