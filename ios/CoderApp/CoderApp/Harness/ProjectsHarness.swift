#if DEBUG
import AgentsFeature
import CoderAPI
import CoderModels
import DesignKit
import Foundation
import ProjectsFeature
import QueryCache
import SkillsKit
import SwiftUI

/// Screens 15 and 16 with the design's sample projects
/// (`handoff/design/html/Agents-Projects.html`, `Agents-Project.html`).
@MainActor
enum ProjectsHarness {
    static let userID = AgentsHarness.userID
    static let organizationID = AgentsHarness.organizationID
    static let priyaID = "6f1c2a0e-0000-4000-8000-0000000000e1"
    static let platformID = "6f1c2a0e-0000-4000-8000-0000000000c1"
    static let docsID = "6f1c2a0e-0000-4000-8000-0000000000c4"

    /// Noon today, as in the Agents harness.
    static let now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()

    static let billingID = "6f1c2a0e-0000-4000-8000-0000000000c5"
    static let designID = "6f1c2a0e-0000-4000-8000-0000000000c6"

    /// Mine, then Priya's, with the counts the list's member part shows.
    /// `icons` maps a project name to its icon.
    static func projects(icons: [String: String] = [:]) -> [ChatProject] {
        let rows: [(id: String, name: String, description: String, owner: String, members: Int, groups: Int, everyone: Bool)] = [
            (platformID, "Platform API", "coderd endpoints and database.", userID, 3, 0, false),
            ("6f1c2a0e-0000-4000-8000-0000000000c2", "Dashboard", "Frontend work under site/", userID, 1, 1, true),
            ("6f1c2a0e-0000-4000-8000-0000000000c3", "Reliability", "Flaky tests and CI", userID, 1, 0, false),
            (billingID, "Billing", "Invoices and usage metering.", userID, 1, 0, false),
            (docsID, "Docs", "", priyaID, 2, 1, false),
            (designID, "Design system", "Shared components and tokens.", priyaID, 4, 0, false),
        ]
        return rows.map { row in
            let isMine = row.owner == userID
            return AgentsHarness.decode(ChatProject.self, [
                "id": row.id, "organization_id": organizationID, "owner_id": row.owner, "name": row.name,
                "description": row.description, "icon": icons[row.name] ?? "", "limit_templates": false, "templates": [],
                "hidden_template_count": 0,
                "member_count": row.members, "group_count": row.groups, "shared_with_everyone": row.everyone,
                "created_at": AgentsHarness.stamp(now.addingTimeInterval(-86_400 * 40)),
                "updated_at": AgentsHarness.stamp(now),
                "permissions": ["update": isMine, "delete": isMine, "share": isMine],
            ])
        }
    }

    /// The summaries behind the list: Platform API and Docs (shared)
    /// pinned; Dashboard needs attention, Reliability has unread chats and
    /// Billing none. The times are before launch, not before `now`, so the
    /// rows read 1m, 30m and 2h.
    static func summaries() -> [ChatProjectSummary] {
        let launch = Date()
        func ago(_ seconds: TimeInterval) -> Timestamp { Timestamp(date: launch.addingTimeInterval(-seconds)) }
        return [
            ChatProjectSummary(projectID: platformID, pinned: true, pinOrder: 1, ownChatCount: 12, ownRunning: true, lastActivityAt: ago(60)),
            ChatProjectSummary(projectID: "6f1c2a0e-0000-4000-8000-0000000000c2", ownChatCount: 7, ownNeedsAttention: true, lastActivityAt: ago(1_800)),
            ChatProjectSummary(projectID: "6f1c2a0e-0000-4000-8000-0000000000c3", ownChatCount: 4, ownUnreadCount: 3, lastActivityAt: ago(7_200)),
            ChatProjectSummary(projectID: billingID),
            ChatProjectSummary(projectID: docsID, pinned: true, pinOrder: 2, ownChatCount: 2, lastActivityAt: ago(86_400 * 3)),
            ChatProjectSummary(projectID: designID, ownChatCount: 5, lastActivityAt: ago(86_400 * 9)),
        ]
    }

    /// Serves `summaries()`, which pin changes update.
    actor PinStore {
        var summaries: [ChatProjectSummary]

        init(_ summaries: [ChatProjectSummary]) {
            self.summaries = summaries
        }

        func setPinned(_ projectID: String, _ pinned: Bool) {
            guard let index = summaries.firstIndex(where: { $0.projectID == projectID }), summaries[index].pinned != pinned else { return }
            summaries[index].pinned = pinned
            summaries[index].pinOrder = pinned ? (summaries.map(\.pinOrder).max() ?? 0) + 1 : 0
        }

        func reorder(_ projectIDs: [String]) {
            for (position, id) in projectIDs.enumerated() {
                if let index = summaries.firstIndex(where: { $0.projectID == id && $0.pinned }) { summaries[index].pinOrder = position + 1 }
            }
        }
    }

    static func pins(cache: QueryCache) -> ProjectPins {
        let store = PinStore(summaries())
        return ProjectPins(cache: cache, service: ProjectPins.Service(
            summaries: { await store.summaries },
            pin: { await store.setPinned($1, true) },
            unpin: { await store.setPinned($1, false) },
            reorder: { await store.reorder($0) }
        ))
    }

    /// `-CoderManyOrgs` adds a second organization, which shows the
    /// organization pickers.
    static func organizations() -> [Organization] {
        let orgs: [(String, String, String)] = [(organizationID, "example-corp", "Example Corp")]
            + (ProcessInfo.processInfo.arguments.contains("-CoderManyOrgs")
                ? [("6f1c2a3b-4d5e-4f60-8a71-92b3c4d5e6f7", "platform-team", "Platform Team")] : [])
        return orgs.map { id, name, display in
            AgentsHarness.decode(Organization.self, [
                "id": id, "name": name, "display_name": display, "icon": "", "description": "",
                "created_at": AgentsHarness.stamp(now), "updated_at": AgentsHarness.stamp(now),
                "is_default": id == organizationID, "default_org_member_roles": [],
            ])
        }
    }

    /// The loaded chats the list falls back to without summaries: 12 (2
    /// working), 7 (1 needs input), 4, none, 2 and none.
    static func knownChats() -> [Chat] {
        let projects = projects()
        let counts = [12, 7, 4, 0, 2, 0]
        var chats: [Chat] = []
        var index = 200
        for (project, count) in zip(projects, counts) {
            for n in 0..<count {
                index += 1
                var status = "waiting"
                if project.name == "Platform API", n < 2 { status = "running" }
                if project.name == "Dashboard", n == 0 { status = "requires_action" }
                chats.append(AgentsHarness.chat(index, "Project chat \(index)", status: status, ago: 86_400, now: now,
                                                extra: ["project_id": project.id]))
            }
        }
        return chats
    }

    /// The Platform API page's chats, newest first.
    static func platformChats() -> [Chat] {
        let pullRequest: [String: Any] = [
            "chat_id": "", "url": "https://github.com/coder/coder/pull/18402",
            "pull_request_state": "open", "pull_request_title": "", "pull_request_draft": false,
            "changes_requested": false, "additions": 318, "deletions": 24, "changed_files": 3,
            "refreshed_at": AgentsHarness.stamp(now), "stale_at": AgentsHarness.stamp(now),
        ]
        return [
            AgentsHarness.chat(301, "Add workspace quota endpoint", status: "waiting", ago: 50, now: now,
                               extra: ["project_id": platformID, "owner_username": "jordan", "owner_name": "Jordan Lee", "diff_statuses": [pullRequest], "diff_status": pullRequest]),
            AgentsHarness.chat(302, "Migrate auth callbacks to OIDC", status: "waiting", ago: 120, now: now,
                               extra: ["project_id": platformID, "owner_username": "jordan", "owner_name": "Jordan Lee"]),
            AgentsHarness.chat(303, "Fix flaky provisioner test", status: "running", ago: 600, now: now,
                               extra: ["project_id": platformID, "owner_username": "jordan", "owner_name": "Jordan Lee"]),
            AgentsHarness.chat(304, "Paginate audit log queries", status: "waiting", ago: 86_400, now: now,
                               extra: ["project_id": platformID, "owner_username": "jordan", "owner_name": "Jordan Lee"]),
        ]
    }

    /// What the page's search shows in the debug screens.
    enum Search: String, CaseIterable { case results, none, loading, failed, offline }

    /// Two that start chats in Platform API, one paused, and one of no project.
    static func automations() -> [Automation] {
        let rows: [(name: String, kind: String, enabled: Bool, project: String?)] = [
            ("Morning API triage", "schedule", true, platformID),
            ("Review new pull requests", "mcp_event", true, platformID),
            ("Weekly migration report", "schedule", false, platformID),
            ("Team digest", "schedule", true, nil),
        ]
        return rows.enumerated().map { index, row in
            AgentsHarness.decode(Automation.self, [
                "id": "6f1c2a0e-0000-4000-8000-0000000000a\(index)", "organization_id": organizationID, "owner_id": userID,
                "name": row.name, "prompt": "", "kind": row.kind, "enabled": row.enabled,
                "target_mode": "new_chat", "project_id": row.project ?? NSNull(),
            ] as [String: Any])
        }
    }

    static func service(icons: [String: String] = [:], search: Search = .results) -> ProjectsService {
        let automations = automations()
        let projects = projects(icons: icons)
        let organizations = organizations()
        let chats = platformChats()
        let platformID = platformID
        let acl = AgentsHarness.decode(ChatProjectACL.self, [
            "owner": ["id": userID, "username": "jordan", "name": "Jordan Lee"],
            "users": [
                ["id": priyaID, "username": "priya", "name": "Priya Shah", "role": "use"],
                ["id": "6f1c2a0e-0000-4000-8000-0000000000e2", "username": "sam", "name": "Sam Ortiz", "role": "manage"],
            ],
            "groups": [],
        ])
        let skills = ["go-style", "migrations", "api-docs"].enumerated().map { index, name in
            AgentsHarness.decode(SkillMetadata.self, [
                "id": "6f1c2a0e-0000-4000-8000-0000000000f\(index)", "name": name, "description": "",
                "enabled": true, "display_name": "", "action": false, "model_invocable": true,
                "created_at": AgentsHarness.stamp(now), "updated_at": AgentsHarness.stamp(now),
            ])
        }
        let instructions = "Follow the Uber Go style guide. Run make gen after changing the database schema."
        return ProjectsService(
            projects: { projects },
            organizations: { organizations },
            entitlements: { Entitlements(features: ["aibridge": Feature(entitlement: .entitled, enabled: true)], hasLicense: true) },
            chats: { projectID, _, offset in projectID == platformID && offset == 0 ? chats : [] },
            search: { _, _ in
                switch search {
                case .results: return [chats[1], chats[2]]
                case .none: return []
                case .loading: try await Task.sleep(for: .seconds(3_600)); return []
                case .failed: throw APIError.http(status: 500, response: APIErrorResponse(message: "Failed to list chats."), body: nil)
                case .offline: throw URLError(.notConnectedToInternet)
                }
            },
            automations: { _ in automations },
            cost: { id in
                let micros: [Int64] = [1_284_500, 412_000, 86_300, 2_950_000]
                let index = chats.firstIndex { $0.id == id } ?? 0
                return ChatCost(chatID: id, totalCostMicros: micros[index], requestCount: 12, unpricedRequestCount: index == 2 ? 1 : 0)
            },
            instructions: { project in ChatProjectInstructions(projectID: project.id, instructions: instructions) },
            acl: { _ in acl },
            skills: { _ in
                SkillsScope(
                    list: { skills },
                    detail: { _ in throw URLError(.notConnectedToInternet) },
                    create: { _ in throw URLError(.notConnectedToInternet) },
                    update: { _, _ in throw URLError(.notConnectedToInternet) },
                    remove: { _ in throw URLError(.notConnectedToInternet) }
                )
            }
        )
    }
}

/// Screen 15 with the bar, or 16.
struct HarnessProjects: View {
    enum Variant { case list, page }

    let variant: Variant
    @State private var path: [Int] = [1]
    @State private var list: ProjectsListModel
    @State private var page: ProjectPageModel
    @State private var actions: ChatActionsModel

    private let offersAutomations: Bool
    private let isOffline: Bool

    init(variant: Variant, icons: [String: String] = [:], offersAutomations: Bool = false, search: ProjectsHarness.Search? = nil) {
        self.variant = variant
        self.offersAutomations = offersAutomations
        isOffline = search == .offline
        let cache = QueryCache()
        let service = ProjectsHarness.service(icons: icons, search: search ?? .results)
        let known = ProjectsHarness.knownChats()
        _list = State(initialValue: ProjectsListModel(
            cache: cache, service: service, currentUserID: ProjectsHarness.userID, knownChats: { known },
            pins: ProjectsHarness.pins(cache: cache)
        ))
        let page = ProjectPageModel(
            projectID: ProjectsHarness.platformID, cache: cache, service: service, currentUserID: ProjectsHarness.userID
        )
        if search != nil { page.search.setText("auth") }
        _page = State(initialValue: page)
        _actions = State(initialValue: AgentsHarness.actions(cache: cache))
    }

    var body: some View {
        switch variant {
        case .list:
            NavigationStack { ProjectsListView(model: list) { _ in } }
                .harnessBottomBar(.projects, create: "New project", icon: .newProject)
        case .page:
            NavigationStack(path: $path) {
                Color.clear.navigationDestination(for: Int.self) { _ in page(actions) }
            }
        }
    }

    private func page(_ actions: ChatActionsModel) -> some View {
        ProjectPageView(
            model: page,
            onOpenChat: { _ in },
            onNewChat: { _ in },
            chatRow: { chat, spoken in
                AnyView(ChatRowView(chat: chat, isActive: false, modelName: "Claude Sonnet", now: .now, spokenDetails: spoken))
            },
            chatMenu: { chat in AnyView(ChatActionsMenuContent(chat: chat, surface: .projectRow, actions: actions)) },
            onOpenAutomation: offersAutomations ? { _ in } : nil,
            isOffline: isOffline,
            onDeleted: {}
        )
        // `-CoderScrollCenter` shows what large text moves off the screen.
        .defaultScrollAnchor(ProcessInfo.processInfo.arguments.contains("-CoderScrollCenter") ? .center : nil)
        .chatActionsPresentations(actions)
    }
}
#endif
