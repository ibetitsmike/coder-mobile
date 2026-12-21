#if DEBUG
import AgentsFeature
import CoderModels
import DesignKit
import Foundation
import QueryCache
import QuartzCore
import SwiftUI
import UIKit

/// The Agents list at a realistic scale for scope switching: 14 projects
/// (some with emoji or URL icons, one without chats, one whose chats are all
/// older than the first unscoped page) and 110 chats served 50 a page with a
/// network's delay.
/// `-CoderScopeCycle` switches scope 20 times by itself and logs every
/// switch and every frame whose list state changed as `SCOPE ...` lines;
/// `-CoderScopeMonitor` only logs, for switches made through the menu.
/// `-CoderScopeAllProjects` opens the "All projects" sheet.
/// `-CoderScopeTitleName <name>` renames the first project and opens scoped
/// to it, for the title's glyph checks.
/// `-CoderScopePins` serves project summaries: Reliability (needs
/// attention, its chats past the first page) and Billing pinned, Docs
/// working, CLI unread.
@MainActor
enum ScopeSwitchHarness {
    static let projects: [(name: String, icon: String)] = [
        ("Testing", "/emojis/1f916.png"),
        ("Platform API", "/emojis/1f527.png"),
        ("Dashboard", "/emojis/1f60d.png"),
        ("Workspace proxy", "/emojis/1f433.png"),
        ("Billing", ""),
        ("Docs", "https://icons.example.com/docs.png"),
        ("Terraform provider", "/icon/terraform.svg"),
        ("CLI", ""),
        ("Audit log", "/emojis/missing.png"),
        ("Templates", ""),
        ("Notifications", ""),
        ("Observability", ""),
        ("Agents runtime", ""),
        ("Reliability", ""),
    ]
    static let platformAPI = 1
    nonisolated static let billing = 4
    nonisolated static let reliability = 13

    nonisolated static func projectID(_ index: Int) -> String { String(format: "6f1c2a0e-0000-4000-8000-0000000002%02d", index) }

    static var titleName: String? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: "-CoderScopeTitleName"), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// `-CoderScopeTitleEmpty` puts the name on Billing, which has no chats;
    /// `-CoderScopeTitleDescribed` on Platform API, which has a description.
    static var titleIndex: Int {
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("-CoderScopeTitleEmpty") { return billing }
        if arguments.contains("-CoderScopeTitleDescribed") { return platformAPI }
        return 0
    }

    /// `-CoderScopeBig`: 260 chats, half of them in the first project, so
    /// that project spans three pages and the unscoped first page holds
    /// only part of it.
    static let isBig = ProcessInfo.processInfo.arguments.contains("-CoderScopeBig")
    /// `-CoderScopeSlow`: a project's chats take 4 s, so a switch can land
    /// while the previous scope is still loading.
    static let isSlow = ProcessInfo.processInfo.arguments.contains("-CoderScopeSlow")
    static let hasPins = ProcessInfo.processInfo.arguments.contains("-CoderScopePins")

    /// The summaries `-CoderScopePins` serves, which pin changes update.
    actor PinStore {
        var summaries: [ChatProjectSummary] = [
            ChatProjectSummary(projectID: projectID(reliability), pinned: true, pinOrder: 1, ownChatCount: 16, ownNeedsAttention: true),
            ChatProjectSummary(projectID: projectID(billing), pinned: true, pinOrder: 2),
            ChatProjectSummary(projectID: projectID(5), ownChatCount: 6, ownRunning: true),
            ChatProjectSummary(projectID: projectID(7), ownChatCount: 7, ownUnreadCount: 3),
        ]

        func setPinned(_ projectID: String, _ pinned: Bool) {
            let order = pinned ? (summaries.map(\.pinOrder).max() ?? 0) + 1 : 0
            if let index = summaries.firstIndex(where: { $0.projectID == projectID }) {
                guard summaries[index].pinned != pinned else { return }
                summaries[index].pinned = pinned
                summaries[index].pinOrder = order
            } else {
                summaries.append(ChatProjectSummary(projectID: projectID, pinned: pinned, pinOrder: order))
            }
        }

        func reorder(_ projectIDs: [String]) {
            for (position, id) in projectIDs.enumerated() {
                if let index = summaries.firstIndex(where: { $0.projectID == id && $0.pinned }) { summaries[index].pinOrder = position + 1 }
            }
        }
    }

    static func pins(cache: QueryCache) -> ProjectPins? {
        guard hasPins else { return nil }
        let store = PinStore()
        return ProjectPins(cache: cache, service: ProjectPins.Service(
            summaries: { await store.summaries },
            pin: { await store.setPinned($1, true) },
            unpin: { await store.setPinned($1, false) },
            reorder: { await store.reorder($0) }
        ))
    }

    /// Testing has many, Billing none; Reliability's are 60 to 75, past the
    /// first page.
    static func projectIndex(ofChat n: Int) -> Int? {
        if isBig, n % 2 == 0 { return 0 }
        if (60..<76).contains(n) { return reliability }
        if n % 3 == 0 { return 0 }
        if n % 7 == 3 { return nil }
        let filed = projects.indices.filter { $0 != billing && $0 != reliability }
        return filed[n % filed.count == 0 ? 0 : (n * 5) % filed.count]
    }

    static func model() -> AgentsListModel {
        let now = Date()
        let chats: [Chat] = (0..<(isBig ? 260 : 110)).map { n in
            var extra: [String: Any] = [:]
            if let index = projectIndex(ofChat: n) { extra["project_id"] = projectID(index) }
            if n % 9 == 1 { extra["has_unread"] = true }
            return AgentsHarness.chat(
                3000 + n, "Scope chat \(n + 1)", status: n == 2 ? "running" : "waiting",
                ago: Double(n) * 1_800 + 60, now: now, extra: extra
            )
        }
        let projects = projects.enumerated().map { index, project in
            AgentsHarness.decode(ChatProject.self, [
                "id": projectID(index), "organization_id": AgentsHarness.organizationID, "owner_id": AgentsHarness.userID,
                "name": index == titleIndex ? (titleName ?? project.name) : project.name,
                "description": index == platformAPI ? "Public REST API and the generated SDK clients" : "", "icon": project.icon, "limit_templates": false, "templates": [],
                "hidden_template_count": 0, "created_at": AgentsHarness.stamp(now), "updated_at": AgentsHarness.stamp(now),
                "permissions": ["update": true, "delete": true, "share": true],
            ])
        }
        let organization = AgentsHarness.decode(Organization.self, [
            "id": AgentsHarness.organizationID, "name": "coder", "display_name": "Coder", "icon": "", "description": "",
            "created_at": AgentsHarness.stamp(now), "updated_at": AgentsHarness.stamp(now), "is_default": true,
            "default_org_member_roles": [],
        ])
        let models = AgentsHarness.decode(OrganizationChatModelsResponse.self, [
            "models": [], "providers": [], "unsupported_providers": [],
        ])
        let service = AgentsListService(
            chats: { params, offset in
                try await Task.sleep(for: .milliseconds(300))
                return ScopeSwitchHarness.page(chats, params, offset)
            },
            projectChats: { projectID, params, offset in
                try await Task.sleep(for: .milliseconds(ScopeSwitchHarness.isSlow ? 4000 : 600))
                return ScopeSwitchHarness.page(chats.filter { $0.projectID == projectID }, params, offset)
            },
            projects: { projects },
            organizations: { [organization] },
            models: { _ in models },
            watch: { AsyncStream { $0.yield(.open) } },
            search: { _, _ in [] }
        )
        let cache = QueryCache()
        let model = AgentsListModel(
            cache: cache, service: service, currentUserID: AgentsHarness.userID, clock: { now }, pins: pins(cache: cache)
        )
        if titleName != nil { model.selectScope(projectID(titleIndex), label: titleName) }
        return model
    }

    nonisolated static func page(_ rows: [Chat], _ params: ChatListParams, _ offset: Int) -> [Chat] {
        let matching = rows.filter { params.status != .unread || $0.hasUnread }
        return Array(matching.dropFirst(offset).prefix(ChatListParams.pageLimit))
    }

    /// All chats to a project, project to project (with and without
    /// chats on the device, and with none at all), and back.
    static let cycle: [Int?] = [0, 1, nil, billing, 2, reliability, nil, 3, 0, billing, nil, 1, reliability, 2, nil, 0, 3, billing, 1, nil]
}

/// Icons without a network: an emoji path draws its emoji, the docs URL a
/// book, after a short delay; anything else fails, so its letter shows.
@MainActor
enum HarnessIcons {
    static let store = RemoteIconStore(deployment: URL(string: "https://coder.example.com")!) { url in
        try await Task.sleep(for: .milliseconds(150))
        return try await MainActor.run { try png(for: url) }
    }

    struct Missing: Error {}

    static func png(for url: URL) throws -> Data {
        let glyph: String
        let scalars = url.deletingPathExtension().lastPathComponent
            .split(separator: "-").compactMap { UInt32($0, radix: 16).flatMap(Unicode.Scalar.init) }
        if url.path().hasPrefix("/emojis/"), !scalars.isEmpty {
            glyph = String(String.UnicodeScalarView(scalars))
        } else if url.host() == "icons.example.com" {
            glyph = "📘"
        } else {
            throw Missing()
        }
        let size = CGSize(width: 72, height: 72)
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            (glyph as NSString).draw(in: CGRect(origin: .zero, size: size), withAttributes: [.font: UIFont.systemFont(ofSize: 60)])
        }
        guard let data = image.pngData() else { throw Missing() }
        return data
    }
}

struct HarnessScopeSwitch: View {
    @State private var model = ScopeSwitchHarness.model()
    @State private var actions: ChatActionsModel?

    var body: some View {
        TabView(selection: .constant(0)) {
            Tab("Agents", image: "coder.agents", value: 0) {
                NavigationStack {
                    if let actions {
                        AgentsListView(
                            model: model, actions: actions,
                            onNewChat: {}, onOpenChat: { _ in }, onOpenProject: { _ in }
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
        .agentsListPresentations(model) { _ in }
        .environment(\.remoteIcons, HarnessIcons.store)
        .task {
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("-CoderScopeAllProjects") {
                try? await Task.sleep(for: .seconds(1))
                model.isAllProjectsPresented = true
            }
            guard arguments.contains("-CoderScopeCycle") || arguments.contains("-CoderScopeMonitor") else { return }
            let monitor = ScopeFrameMonitor(model: model)
            monitor.start()
            guard arguments.contains("-CoderScopeCycle") else { return }
            try? await Task.sleep(for: .seconds(3))
            for (step, target) in ScopeSwitchHarness.cycle.enumerated() {
                let name = target.map { ScopeSwitchHarness.projects[$0].name } ?? "All chats"
                ScopeFrameMonitor.log("SWITCH \(step + 1) to=\(name)")
                model.selectScope(target.map(ScopeSwitchHarness.projectID))
                try? await Task.sleep(for: .seconds(1.6))
            }
            ScopeFrameMonitor.log("DONE")
            monitor.stop()
        }
    }
}

/// Logs, on each display frame, what the list would show when that
/// changed: its title and skeleton, empty or the row count.
@MainActor
final class ScopeFrameMonitor: NSObject {
    private let model: AgentsListModel
    private var link: CADisplayLink?
    private var last = ""
    private var frame = 0

    init(model: AgentsListModel) {
        self.model = model
    }

    static func log(_ line: String) {
        print(String(format: "SCOPE t=%.3f ", CACurrentMediaTime()) + line)
        fflush(stdout)
    }

    func start() {
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
    }

    @objc private func tick() {
        frame += 1
        let shown: String
        if let content = model.content(now: model.clock()) {
            let rows = content.allSections.reduce(0) { $0 + $1.chats.count }
            shown = content.isEmpty ? "empty" : "rows=\(rows)"
        } else {
            shown = model.listState.status == .error ? "error" : "skeleton"
        }
        let state = "title=\(model.scopeLabel ?? "All chats") \(shown)"
        guard state != last else { return }
        last = state
        Self.log("FRAME \(frame) \(state)")
    }
}
#endif
