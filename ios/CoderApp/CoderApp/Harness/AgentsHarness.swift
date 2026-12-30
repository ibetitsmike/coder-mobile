#if DEBUG
import AgentsFeature
import CoderModels
import CoderRealtime
import DesignKit
import Foundation
import QueryCache
import SwiftUI
import UsageKit

/// Screen 07 with the design's sample chats (`handoff/design/html/Agents-Chats.html`).
@MainActor
enum AgentsHarness {
    static let userID = "6f1c2a0e-0000-4000-8000-000000000001"
    static let organizationID = "6f1c2a0e-0000-4000-8000-0000000000a0"
    static let sonnetID = "6f1c2a0e-0000-4000-8000-0000000000b0"
    static let workspaceID = "6f1c2a0e-0000-4000-8000-0000000000d0"
    static let projectIDs = (1...3).map { String(format: "6f1c2a0e-0000-4000-8000-0000000000c%d", $0) }
    /// `-CoderManyProjects` lists 14 projects, enough to cap the title menu.
    static var manyProjects: Bool { ProcessInfo.processInfo.arguments.contains("-CoderManyProjects") }
    /// `-CoderLongProject` names the first project with 40 characters.
    static var longProject: Bool { ProcessInfo.processInfo.arguments.contains("-CoderLongProject") }
    /// `-CoderScoped` opens scoped to the first project, `-CoderScopedEmpty`
    /// to one with no chats.
    static var scopedArgument: Bool { ProcessInfo.processInfo.arguments.contains("-CoderScoped") }
    static var scopedEmpty: Bool { ProcessInfo.processInfo.arguments.contains("-CoderScopedEmpty") }
    static let extraProjectNames = [
        "Provisioner", "Docs", "Terraform provider", "CLI", "Workspace proxy", "Billing", "Audit log",
        "Templates", "Notifications", "Observability", "Agents runtime",
    ]
    static func extraProjectID(_ index: Int) -> String { String(format: "6f1c2a0e-0000-4000-8000-0000000001%02d", index) }

    /// `connected: false` drops the watch after a second, so the offline
    /// banner shows, and holds every later chats fetch; `loads: false` never
    /// answers the first chats page, so the skeleton stays; `searchLoads:
    /// false` does the same for search. `paging` serves four pages whose
    /// middle two are in a project, and prints each fetch as
    /// `PAGING offset=<n>`. `unreadFiled` opens on the Unread filter with
    /// every unread chat in a project. `scoped` opens scoped to the first
    /// project.
    static func model(
        connected: Bool = true, loads: Bool = true, searchLoads: Bool = true, paging: Bool = false,
        unreadFiled: Bool = false, scoped: Bool = false, pinsThree: Bool = false
    ) -> AgentsListModel {
        // Noon today, so the design's "6h" row is still in Today at any hour.
        let now = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date()) ?? Date()
        var sample = unreadFiled ? unreadFiledChats(now: now) : sampleChats(now: now)
        if pinsThree {
            // Three pinned chats, for Move up and Move down.
            sample[3].pinOrder = 2
            sample[5].pinOrder = 3
        }
        if manyProjects, let index = sample.firstIndex(where: { $0.status == .running }) {
            // A working chat in another project, for the menu's spinner.
            sample[index].projectID = extraProjectID(0)
        }
        let chats = sample
        let projects = sampleProjects()
        let organizations = [decode(Organization.self, [
            "id": organizationID, "name": "coder", "display_name": "Coder", "icon": "", "description": "",
            "created_at": stamp(now), "updated_at": stamp(now), "is_default": true, "default_org_member_roles": [],
        ])]
        let models = decode(OrganizationChatModelsResponse.self, [
            "models": [[
                "id": sonnetID, "organization_id": organizationID, "ai_provider_id": organizationID,
                "model": "claude-sonnet", "display_name": "Sonnet", "enabled": true, "is_default": true,
                "context_limit": 200_000, "compression_threshold": 75,
                "created_at": stamp(now), "updated_at": stamp(now),
            ]],
            "providers": [], "unsupported_providers": [],
        ])
        let fetches = FetchCounter()
        let service = AgentsListService(
            chats: { _, offset in
                // Offline, a refresh waits as a request with no network does.
                if !loads || (!connected && fetches.next() > 0) { try await Task.sleep(for: .seconds(86_400)) }
                if paging { return try await pagedChats(offset: offset, now: now) }
                return offset == 0 ? chats : []
            },
            projectChats: { projectID, params, offset in
                guard offset == 0 else { return [] }
                return chats.filter { $0.projectID == projectID && (params.status != .unread || $0.hasUnread) }
            },
            projects: { projects },
            organizations: { organizations },
            models: { _ in models },
            // Stays connected and silent unless offline.
            watch: {
                AsyncStream { continuation in
                    guard !connected else { continuation.yield(.open); return }
                    // As on a device: the list is on screen before the
                    // first connect attempt fails.
                    Task {
                        try? await Task.sleep(for: .seconds(1))
                        continuation.yield(.disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 86_400_000, retryingAt: .distantFuture)))
                    }
                }
            },
            // Matches the free text against titles; filter pills match nothing.
            search: { q, _ in
                if !searchLoads { try await Task.sleep(for: .seconds(86_400)) }
                guard q.hasPrefix("search:") else { return [] }
                let term = q.dropFirst("search:".count).trimmingCharacters(in: CharacterSet(charactersIn: "\"")).lowercased()
                return chats.filter { $0.title.lowercased().contains(term) }
            }
        )
        let model = AgentsListModel(cache: QueryCache(), service: service, currentUserID: userID, clock: { now })
        if unreadFiled { model.selectQuickFilter(.unread) }
        if scoped || scopedArgument { model.selectScope(projectIDs[0]) }
        if scopedEmpty { model.selectScope(projectIDs[2]) }
        return model
    }

    private static func unreadFiledChats(now: Date) -> [Chat] {
        let filed: [String: Any] = ["project_id": projectIDs[0], "has_unread": true]
        return [
            chat(2001, "Add workspace quota endpoint", status: "waiting", ago: 3600, now: now, extra: filed),
            chat(2002, "Bump Terraform provider to 2.4", status: "waiting", ago: 3 * 3600, now: now, extra: filed),
            chat(2003, "Draft release notes for 2.35", status: "waiting", ago: 6 * 3600, now: now, extra: [:]),
        ]
    }

    /// Actions that succeed without a network. The workspace lookup fails,
    /// so archive and delete archives only.
    /// `updateDelay` holds each chat update, so its progress shows.
    static func actions(cache: QueryCache, updateDelay: Duration = .zero) -> ChatActionsModel {
        struct Offline: Error {}
        let service = ChatActionsService(
            mutations: ChatMutations.Service(
                updateChat: { _, _ in try await Task.sleep(for: updateDelay) },
                deleteWorkspace: { _ in nil }
            ),
            proposeTitle: { _ in "Add a workspace quota endpoint" },
            workspace: { _ in throw Offline() },
            workspaceBuilds: { _ in [] },
            canShare: { _, _ in true },
            chatACL: { _ in ChatACL(users: [], groups: []) },
            updateChatACL: { _, _ in },
            members: { _ in [] },
            groups: { _ in [] }
        )
        return ChatActionsModel(cache: cache, service: service, currentUserID: userID, deploymentURL: URL(string: "https://coder.example.com")!)
    }

    private static func pagedChats(offset: Int, now: Date) async throws -> [Chat] {
        print("PAGING offset=\(offset)")
        fflush(stdout)
        try await Task.sleep(for: .milliseconds(300))
        let filed = ["project_id": projectIDs[0]]
        let range: Range<Int>
        switch offset {
        case 0: range = 0..<50
        case 50, 100: range = offset..<(offset + 50)
        case 150: range = 150..<162
        default: return []
        }
        return range.map { n in
            let unfiled = n < 10 || n >= 150
            return chat(1000 + n, "Paged chat \(n + 1)", status: "waiting", ago: Double(n + 1) * 3600, now: now,
                        extra: unfiled ? [:] : filed)
        }
    }

    static func sampleProjects() -> [ChatProject] {
        let first = longProject ? "Platform API and provisioner daemon tools" : "Platform API"
        var named = zip(projectIDs, [first, "Dashboard", "Reliability"]).map { ($0, $1) }
        if manyProjects {
            named.insert((extraProjectID(0), extraProjectNames[0]), at: 1)
            named += extraProjectNames.dropFirst().enumerated().map { (extraProjectID($0.offset + 1), $0.element) }
        }
        return named.map { id, name in
            decode(ChatProject.self, [
                "id": id, "organization_id": organizationID, "owner_id": userID, "name": name,
                "description": id == projectIDs[0] ? "coderd endpoints and database" : "",
                "icon": "", "limit_templates": false, "templates": [],
                "hidden_template_count": 0, "created_at": stamp(.now), "updated_at": stamp(.now),
                "permissions": ["update": true, "delete": true, "share": true],
            ])
        }
    }

    private static func sampleChats(now: Date) -> [Chat] {
        var chats: [Chat] = [
            chat(1, "Migrate auth callbacks to OIDC", status: "waiting", ago: 2 * 60, now: now,
                 extra: ["last_turn_summary": "Asked: keep the legacy callback route?", "has_unread": true, "pin_order": 1]),
            chat(2, "Fix flaky provisioner test", status: "running", ago: 10, now: now,
                 extra: ["diff_statuses": [pullRequest(state: "open", additions: 42, deletions: 7, now: now)]]),
            chat(3, "Add workspace quota endpoint", status: "waiting", ago: 3_600, now: now,
                 extra: ["last_turn_summary": "Opened PR #18402 with tests", "workspace_id": workspaceID,
                         "project_id": projectIDs[0],
                         "diff_statuses": [pullRequest(state: "open", additions: 318, deletions: 24, now: now)],
                         "diff_status": pullRequest(state: "open", additions: 318, deletions: 24, now: now)
                             .merging(["head_branch": "workspace-quota-endpoint"]) { $1 }]),
            chat(4, "Bump Terraform provider to 2.4", status: "waiting", ago: 3 * 3_600, now: now,
                 extra: ["last_turn_summary": "Updated lockfiles and release notes",
                         "diff_statuses": [pullRequest(state: "merged", additions: 12, deletions: 12, now: now)]]),
            chat(5, "Investigate slow dashboard queries", status: "error", ago: 5 * 3_600, now: now,
                 extra: ["last_error": ["message": "Workspace startup failed", "retryable": false],
                         "project_id": projectIDs[1]]),
            chat(6, "Draft release notes for 2.35", status: "paused", ago: 6 * 3_600, now: now,
                 extra: ["last_turn_summary": "Paused"]),
        ]
        // Older chats in the first project, for the scoped list.
        chats.append(chat(101, "Rate limit the quota endpoint", status: "waiting", ago: 86_400 * 2, now: now,
                          extra: ["project_id": projectIDs[0]]))
        chats.append(chat(102, "Document quota errors", status: "paused", ago: 86_400 * 3, now: now,
                          extra: ["project_id": projectIDs[0]]))
        // `-CoderSubagents` gives a chat in the middle of a section two
        // sub-agents, for the rows under an expanded parent.
        if ProcessInfo.processInfo.arguments.contains("-CoderSubagents") {
            let parent = ["parent_chat_id": chats[3].id]
            chats.append(chat(41, "Update the provider lockfile", status: "waiting", ago: 3 * 3_600, now: now, extra: parent))
            chats.append(chat(42, "Check the release notes", status: "paused", ago: 3 * 3_600, now: now, extra: parent))
        }
        // `-CoderMultiRepoPRs` gives "Add workspace quota endpoint" PRs in
        // two repositories, for the menu rows that name the repository.
        if ProcessInfo.processInfo.arguments.contains("-CoderMultiRepoPRs") {
            let pullRequests = [("coder/coder", 18_402, "Add workspace quota endpoint"),
                                ("coder/terraform-provider-coder", 418, "Expose the quota in the provider")]
                .map { repo, number, title in
                    pullRequest(state: "open", additions: 318, deletions: 24, now: now).merging([
                        "url": "https://github.com/\(repo)/pull/\(number)", "pr_number": number, "pull_request_title": title,
                        "remote_origin": "https://github.com/\(repo).git", "git_branch": "workspace-quota-\(number)",
                    ]) { $1 }
                }
            chats[2] = chat(3, "Add workspace quota endpoint", status: "waiting", ago: 3_600, now: now,
                            extra: ["workspace_id": workspaceID, "project_id": projectIDs[0], "diff_statuses": pullRequests])
        }
        return chats
    }

    static func pullRequest(state: String, additions: Int, deletions: Int, now: Date) -> [String: Any] {
        [
            "chat_id": "", "url": "https://github.com/coder/coder/pull/18402",
            "pull_request_state": state, "pull_request_title": "", "pull_request_draft": false,
            "changes_requested": false, "additions": additions, "deletions": deletions, "changed_files": 3,
            "refreshed_at": stamp(now), "stale_at": stamp(now),
        ]
    }

    static func chat(_ n: Int, _ title: String, status: String, ago: TimeInterval, now: Date, extra: [String: Any]) -> Chat {
        decode(Chat.self, chatObject(n, title, status: status, ago: ago, now: now, extra: extra))
    }

    static func chatObject(_ n: Int, _ title: String, status: String, ago: TimeInterval, now: Date, extra: [String: Any]) -> [String: Any] {
        let id = String(format: "6f1c2a0e-0000-4000-8000-%012d", n)
        let updated = stamp(now.addingTimeInterval(-ago))
        var object: [String: Any] = [
            "id": id, "organization_id": organizationID, "owner_id": userID,
            "last_model_config_id": sonnetID, "title": title, "title_source": "generated",
            "title_updated_at": updated, "status": status, "created_at": updated, "updated_at": updated,
            "archived": false, "shared": false, "pin_order": 0, "mcp_server_ids": [], "labels": [:],
            "has_unread": false, "client_type": "ui", "children": [],
        ]
        object.merge(extra) { $1 }
        return object
    }

    static func stamp(_ date: Date) -> String {
        date.formatted(.iso8601.year().month().day().dateSeparator(.dash).time(includingFractionalSeconds: true).timeZone(separator: .omitted))
    }

    static func decode<T: Decodable>(_ type: T.Type, _ object: Any) -> T {
        let data = try! JSONSerialization.data(withJSONObject: object)
        do {
            return try WireJSON.decoder.decode(T.self, from: data)
        } catch {
            fatalError("Harness fixture for \(T.self) does not decode: \(error)")
        }
    }
}

private final class FetchCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> Int {
        lock.withLock {
            defer { count += 1 }
            return count
        }
    }
}

/// Screen 07 inside the real tab bar. With `presentsMenu`, screen 08: the
/// row's context menu opens by itself.
struct HarnessAgents: View {
    var presentsMenu = false
    var presentsSearch = false
    var presentsFilter = false
    var presentsAllProjects = false
    var usage: UsageIndicatorModel? = nil
    /// The row whose menu opens, counted in the chat sections (Pinned is
    /// section 0). By default "Add workspace quota endpoint", the second
    /// row of Today.
    var menuRow = IndexPath(item: 1, section: 1)
    /// The sections `AgentsListView.list` puts before the chat sections:
    /// the scroll target row and the header-only title and quick filters.
    static let listLeadingSections = 2
    @State private var model: AgentsListModel

    init(
        presentsMenu: Bool = false, presentsSearch: Bool = false, presentsFilter: Bool = false,
        presentsAllProjects: Bool = false, connected: Bool = true,
        loads: Bool = true, searchLoads: Bool = true, paging: Bool = false, unreadFiled: Bool = false, scoped: Bool = false,
        pinsThree: Bool = false, menuRow: IndexPath = IndexPath(item: 1, section: 1),
        usage: UsageIndicatorModel? = nil
    ) {
        self.presentsMenu = presentsMenu
        self.menuRow = menuRow
        self.presentsSearch = presentsSearch
        self.presentsFilter = presentsFilter
        self.presentsAllProjects = presentsAllProjects
        self.usage = usage
        _model = State(initialValue: AgentsHarness.model(
            connected: connected, loads: loads, searchLoads: searchLoads, paging: paging, unreadFiled: unreadFiled,
            scoped: scoped, pinsThree: pinsThree
        ))
    }
    @State private var actions: ChatActionsModel?

    var body: some View {
        TabView(selection: .constant(0)) {
            Tab("Agents", image: "coder.agents", value: 0) {
                NavigationStack {
                    if let actions {
                        AgentsListView(
                            model: model, actions: actions,
                            onNewChat: {}, onOpenChat: { _ in }, onOpenProject: { _ in },
                            usage: usage, username: UsageHarness.username
                        )
                    }
                }
            }
            Tab("Workspaces", systemImage: "display", value: 1) { Color.clear }
            Tab("Settings", systemImage: "slider.horizontal.3", value: 2) { Color.clear }
            Tab("New chat", systemImage: "square.and.pencil", value: 3, role: SignedInShell.newChatRole) { Color.clear }
        }
        .onAppear {
            if actions == nil { actions = AgentsHarness.actions(cache: model.cache) }
        }
        .modifier(OptionalChatActionsPresentations(actions: actions))
        .agentsListPresentations(model) { _ in }
        .task {
            if presentsSearch { model.isSearchPresented = true }
            if presentsFilter { model.isFilterPresented = true }
            if presentsAllProjects {
                try? await Task.sleep(for: .seconds(0.5))
                model.isAllProjectsPresented = true
            }
            guard presentsMenu else { return }
            try? await Task.sleep(for: .seconds(1.5))
            ContextMenuPresenter.present(at: IndexPath(item: menuRow.item, section: menuRow.section + Self.listLeadingSections))
        }
    }
}

private struct OptionalChatActionsPresentations: ViewModifier {
    let actions: ChatActionsModel?

    func body(content: Content) -> some View {
        if let actions { content.chatActionsPresentations(actions) } else { content }
    }
}
#endif
