import ConversationFeature
import DesignKit
import PanelFeature
import SwiftUI
import TerminalKit
import Testing
import UIKit
@testable import CoderApp

/// A Duo that opens and closes: each layout has its own views over the same models.
@MainActor
@Observable
private final class FoldingWindow {
    var layout = ShellLayout.regular
    var showsSheet = false
    /// The scene keeps it from one test to the next.
    @ObservationIgnored var isPanelOpen: Binding<Bool>?
}

private struct FoldingChat: View {
    let window: FoldingWindow
    let panel: ChatPanelModel
    let conversation: ConversationModel
    let composer: ComposerModel
    let bridge: ComposerPanelBridge

    var body: some View {
        Group {
            switch window.layout {
            case .regular: NavigationStack { chat }
            case .compact: NavigationStack { chat }
            }
        }
        .environment(\.shellLayout, window.layout)
    }

    private var chat: some View {
        ConversationWithPanel(
            panel: panel, bridge: bridge, opensSheet: true,
            showsSheet: Binding { window.showsSheet } set: { window.showsSheet = $0 }
        ) { isPanelOpen in
            ConversationView(model: conversation, composer: composer, isPanelOpen: isPanelOpen)
                .onAppear { window.isPanelOpen = isPanelOpen }
        }
    }
}

extension DemoShellTests {
@MainActor
@Suite("The panel over the chat's models", .serialized)
struct PanelFoldTests {
    private final class Connections: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func add() { lock.withLock { value += 1 } }
    }

    @MainActor
    private struct Screen {
        let state = FoldingWindow()
        let panel: ChatPanelModel
        let composer: ComposerModel
        let window: UIWindow

        init(terminal: TerminalService = PanelHarness.sampleTerminal, layout: ShellLayout = .regular) throws {
            panel = PanelHarness.panel(terminal: terminal)
            let conversation = ConversationHarness.model(queued: false)
            composer = ConversationHarness.composer(for: conversation)
            let bridge = ComposerPanelBridge(composer: composer)
            panel.git.composer = bridge
            state.layout = layout
            state.showsSheet = layout == .compact
            let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
            window = UIWindow(windowScene: scene)
            window.rootViewController = UIHostingController(rootView: FoldingChat(
                window: state, panel: panel, conversation: conversation, composer: composer, bridge: bridge
            ))
            window.makeKeyAndVisible()
        }

        var hasSheet: Bool { window.rootViewController?.presentedViewController != nil }

        var isTyping: Bool { field(in: window)?.isFirstResponder == true }

        var showsPanel: Bool { state.isPanelOpen?.wrappedValue == true && window.rootViewController?.view.map(hasPanel) == true }

        private func hasPanel(_ view: UIView) -> Bool {
            view.accessibilityIdentifier == "git.inlineDiff" || view.subviews.contains(where: hasPanel)
        }

        private func field(in view: UIView) -> UIView? {
            if view.accessibilityIdentifier == PaneInput.composer { return view }
            return view.subviews.lazy.compactMap(field).first
        }

        func open() async throws {
            while state.isPanelOpen == nil { try await Task.sleep(for: .milliseconds(20)) }
            state.isPanelOpen?.wrappedValue = true
        }

        func close() async throws {
            state.isPanelOpen?.wrappedValue = false
            try await Task.sleep(for: .milliseconds(300))
            window.isHidden = true
        }
    }

    @Test func aFoldKeepsThePanelTheDraftAndTheRunningTerminal() async throws {
        let connections = Connections()
        let screen = try Screen(terminal: TerminalService(
            connect: { _, _, _, _ in
                connections.add()
                return AsyncStream { $0.yield(.open) }
            },
            reportUsage: { _, _ in }
        ))
        let panel = screen.panel
        panel.tab = .terminal
        try await screen.open()
        screen.composer.text = "A draft"
        try await until { connections.count == 1 }
        let item = try #require(panel.activeTerminal)
        let host = try #require(panel.host(for: item))

        screen.state.layout = .compact
        // As the shell does for the chat on screen.
        screen.state.showsSheet = true
        try await until { screen.hasSheet }
        #expect(panel.effectiveTab == .terminal)
        #expect(screen.composer.text == "A draft")

        screen.state.layout = .regular
        try await until { !screen.hasSheet }
        try await Task.sleep(for: .milliseconds(500))
        #expect(!screen.state.showsSheet)
        #expect(panel.effectiveTab == .terminal)
        #expect(screen.composer.text == "A draft")
        #expect(panel.host(for: item) === host)
        #expect(connections.count == 1)
        try await screen.close()
    }

    @Test func commitWritesToTheMessageFieldBesideTheOpenPanel() async throws {
        let screen = try Screen()
        try await screen.open()
        await PanelHarness.selectWorking(screen.panel)
        try await until { !screen.panel.git.currentFiles.isEmpty }
        screen.panel.git.openFile = screen.panel.git.currentFiles.first?.name
        try await until { screen.showsPanel }
        screen.panel.git.commit(repoRoot: PanelHarness.repoRoot)
        try await until { screen.isTyping }
        #expect(screen.composer.text.contains("Commit and push"))
        #expect(screen.showsPanel)
        try await screen.close()
    }

    @Test func commitOnThePhoneClosesTheSheetOverTheMessageField() async throws {
        let screen = try Screen(layout: .compact)
        try await screen.open()
        try await until { screen.hasSheet }
        await PanelHarness.selectWorking(screen.panel)
        screen.panel.git.commit(repoRoot: PanelHarness.repoRoot)
        try await until { !screen.hasSheet && screen.isTyping }
        #expect(!screen.state.showsSheet)
        #expect(screen.composer.text.contains("Commit and push"))
        try await screen.close()
    }

    /// As the shell does for a workspace that the sheet opens.
    @Test func aSheetThatIsOnlyHiddenKeepsItsPage() async throws {
        let screen = try Screen(layout: .compact)
        try await screen.open()
        try await until { screen.hasSheet }
        screen.panel.overviewPage = .branches
        screen.state.showsSheet = false
        try await until { !screen.hasSheet }
        try await Task.sleep(for: .milliseconds(300))
        #expect(screen.panel.overviewPage == .branches)
        screen.state.showsSheet = true
        try await until { screen.hasSheet }
        #expect(screen.panel.overviewPage == .branches)
        try await screen.close()
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(100)) }
        #expect(condition())
    }
}
}
