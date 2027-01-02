import CoderAPI
import CoderModels
import DesignKit
import PanelFeature
import QueryCache
import SwiftUI
import TerminalKit
import Testing
import UIKit
@testable import CoderApp

extension DemoShellTests {
@MainActor
@Suite("Laying the panel out before it first opens", .serialized)
struct PanelWarmUpTests {
    private typealias Moment = PanelWarmUp.Moment

    private static let parts = [AnyView(Text("1")), AnyView(Text("2"))]
    private static let quiet = Moment(busy: .milliseconds(1), wakes: 2)

    /// What was built after each moment.
    private func builds(_ moments: [Moment], on warmUp: PanelWarmUp? = nil, parts: [AnyView] = parts) async -> [Int] {
        var count = 0
        var builds: [Int] = []
        let warmUp = warmUp ?? PanelWarmUp { _ in count += 1 }
        var next = 0
        await warmUp.run(moments: {
            if next > 0 { builds.append(count) }
            guard next < moments.count else { return nil }
            next += 1
            return moments[next - 1]
        }, parts: { parts })
        return builds
    }

    @Test func itStartsOnceTheMainThreadWasQuietForASecond() async {
        #expect(await builds(Array(repeating: Self.quiet, count: 4)) == [0, 0, 0, 1])
    }

    @Test(arguments: [
        PanelWarmUp.Moment(busy: .milliseconds(20)),
        PanelWarmUp.Moment(wakes: 15),
        PanelWarmUp.Moment(hasInput: true),
    ])
    func workAnimationAndInputStartTheWaitAnew(_ activity: PanelWarmUp.Moment) async {
        let moments = Array(repeating: Self.quiet, count: 3) + [activity] + Array(repeating: Self.quiet, count: 3)
        #expect(await builds(moments).allSatisfy { $0 == 0 })
        #expect(await builds(moments + [Self.quiet]).last == 1)
    }

    @Test func itRunsOnceAndGoesOnWhereItWasInterrupted() async {
        var built = 0
        let warmUp = PanelWarmUp { _ in built += 1 }
        _ = await builds(Array(repeating: Self.quiet, count: 4), on: warmUp)
        #expect(built == 1)
        #expect(!warmUp.isDone)
        _ = await builds(Array(repeating: Self.quiet, count: 9), on: warmUp)
        #expect(built == 2)
        #expect(warmUp.isDone)
        _ = await builds(Array(repeating: Self.quiet, count: 9), on: warmUp)
        #expect(built == 2)
    }

    @Test func aPanelThatOpensFirstEndsIt() async {
        var built = 0
        let warmUp = PanelWarmUp { _ in built += 1 }
        warmUp.finish()
        await warmUp.run { Self.parts }
        #expect(built == 0)
    }

    @Test func aFieldWithTheKeyboardCountsAsInput() throws {
        let field = UITextField()
        let controller = UIViewController()
        controller.view.addSubview(field)
        let window = try window(controller)
        defer { window.isHidden = true }
        #expect(field.becomeFirstResponder())
        let activity = AppActivity()
        activity.reset()
        #expect(activity.moment.hasInput)
        field.resignFirstResponder()
        #expect(!activity.moment.hasInput)
        #expect(window.gestureRecognizers?.contains { $0 is TouchWatch } == true)
        activity.stop()
        #expect(window.gestureRecognizers?.contains { $0 is TouchWatch } != true)
    }

    @Test func aFingerCountsAsInputUntilItIsUp() {
        let watch = TouchWatch()
        let finger = UITouch()
        let event = UIEvent()
        watch.touchesBegan([finger], with: event)
        #expect(watch.wasTouched)
        watch.forget()
        #expect(watch.wasTouched, "It rests on the screen.")
        watch.touchesEnded([finger], with: event)
        #expect(watch.wasTouched, "It was down in this moment.")
        watch.forget()
        #expect(!watch.wasTouched)

        watch.touchesBegan([finger], with: event)
        watch.touchesCancelled([finger], with: event)
        watch.forget()
        #expect(watch.wasTouched, "A menu took it.")
        watch.touchesBegan([finger], with: event)
        watch.touchesEnded([finger], with: event)
        watch.forget()
        #expect(!watch.wasTouched)
    }

    // MARK: Effects

    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var names: [String] = []
        var all: Set<String> { lock.withLock { Set(names) } }
        func add(_ name: String) { lock.withLock { names.append(name) } }
    }

    private final class Overview: ChatOverviewConversation {
        let calls: Calls
        init(calls: Calls) { self.calls = calls }
        var overviewAttachments: [ChatOverviewAttachment] { [.init(id: "a", name: "trace.png")] }
        var earlierAttachmentsKey: Int64? { 1 }
        var isLoadingEarlierAttachments: Bool { false }
        var earlierAttachmentsFailed: Bool { false }
        func loadEarlierAttachments() async { calls.add("attachments") }
        var subagentStatusOverrides: [String: ChatStatus] { [:] }
    }

    private func panel(_ calls: Calls) async throws -> ChatPanelModel {
        let chat = AgentsHarness.chat(2, "Fix flaky provisioner test", status: "running", ago: 10, now: .now, extra: [
            "workspace_id": AgentsHarness.workspaceID, "agent_id": PanelHarness.agentID,
        ])
        let cache = QueryCache()
        cache.setData(.chatEntity(chatID: chat.id), as: Chat.self) { _ in chat }
        let preferences = PanelPreferences(read: { _ in nil }, write: { _, _ in calls.add("preference") })
        let workspace = PanelHarness.workspace(now: .now, withMenuItems: false, name: "coder-dev-jordan")
        let panel = ChatPanelModel(
            chatID: chat.id, cache: cache,
            summary: ChatSummaryModel(
                chatID: chat.id, cache: cache,
                fetchEntitlements: {
                    calls.add("entitlements")
                    return Entitlements(features: ["aibridge": Feature(entitlement: .entitled, enabled: true)], hasLicense: true)
                },
                fetchCost: { _ in
                    calls.add("cost")
                    return ChatCost(chatID: chat.id, totalCostMicros: 1, requestCount: 1, unpricedRequestCount: 0)
                }
            ),
            git: GitPanelModel(
                chatID: chat.id, cache: cache, watcher: GitWatcher(service: GitWatchService { _ in AsyncStream { _ in } }), preferences: preferences
            ) { _, _ in throw URLError(.badURL) },
            workspace: ChatWorkspaceWatch(service: ChatWorkspaceService(
                workspace: { _ in workspace }, watch: { _ in AsyncStream { $0.yield(.open) } }
            )),
            terminal: TerminalService(
                connect: { _, _, _, _ in
                    calls.add("terminal")
                    return AsyncStream { $0.yield(.open) }
                },
                reportUsage: { _, _ in }
            ),
            deploymentURL: URL(string: "https://coder.example.com")!, preferences: preferences
        )
        let watch = Task { await panel.runWorkspaceWatch() }
        defer { watch.cancel() }
        try await until { panel.activeTerminal != nil }
        return panel
    }

    private func view(_ panel: ChatPanelModel, _ calls: Calls, overview: Overview? = nil) -> ChatPanelView {
        ChatPanelView(
            model: panel, isInline: true, overview: overview ?? Overview(calls: calls),
            automations: ChatOverviewAutomations(
                rows: [.init(id: "1", name: "Nightly triage", isScheduled: true, isPaused: false, createdChat: false)],
                failed: false, isLoading: false, retry: { calls.add("automations") }, open: { _ in }
            )
        ) {}
    }

    private func window(_ controller: UIViewController) throws -> UIWindow {
        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        return window
    }

    @Test(arguments: [PanelTab.summary, .git, .terminal])
    func itAsksForNothingAndLeavesFocusAndStateAlone(_ tab: PanelTab) async throws {
        let calls = Calls()
        let panel = try await panel(calls)
        panel.tab = tab
        let before = calls.all
        let field = UITextField()
        let controller = UIViewController()
        controller.view.addSubview(field)
        let window = try window(controller)
        defer { window.isHidden = true }
        #expect(field.becomeFirstResponder())

        for part in view(panel, calls).warmUpParts { PanelWarmUp.layOut(AnyView(part.environment(\.shellLayout, .regular))) }
        try await Task.sleep(for: .milliseconds(500))

        #expect(calls.all == before)
        #expect(panel.effectiveTab == tab)
        #expect(panel.overviewPage == nil)
        #expect(panel.git.openFile == nil)
        #expect(panel.focusRequest == 0)
        #expect(field.isFirstResponder)
        #expect(window.isKeyWindow)
    }

    /// The same views do ask once they are on screen, so the test above would notice.
    @Test func thePanelOnScreenLoadsOverview() async throws {
        let calls = Calls()
        let panel = try await panel(calls)
        let window = try window(UIHostingController(rootView: view(panel, calls).environment(\.shellLayout, .regular)))
        defer { window.isHidden = true }
        try await until { calls.all.isSuperset(of: ["entitlements", "cost", "attachments", "automations"]) }
    }

    @Test func nothingStaysOfWhatItBuilt() async throws {
        let calls = Calls()
        weak var conversation: Overview?
        weak var model: ChatPanelModel?
        do {
            let panel = try await panel(calls)
            model = panel
            do {
                let overview = Overview(calls: calls)
                conversation = overview
                for part in view(panel, calls, overview: overview).warmUpParts { PanelWarmUp.layOut(part) }
            }
            // Only the views held it.
            try await until { conversation == nil }
            #expect(model != nil)
        }
        try await until { model == nil }
    }

    @Test func terminalAndPreviewStayOut() async throws {
        let calls = Calls()
        let panel = try await panel(calls)
        #expect(view(panel, calls).warmUpParts.count == 3)
        panel.tab = .terminal
        #expect(view(panel, calls).warmUpParts.count == 2)
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        #expect(condition())
    }
}
}
