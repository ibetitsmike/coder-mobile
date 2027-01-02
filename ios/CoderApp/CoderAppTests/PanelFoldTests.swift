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
        }
    }
}

@MainActor
@Suite(.serialized, .oneAtATime)
struct PanelFoldTests {
    private final class Connections: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func add() { lock.withLock { value += 1 } }
    }

    @Test func aFoldKeepsThePanelTheDraftAndTheRunningTerminal() async throws {
        let connections = Connections()
        let panel = PanelHarness.panel(terminal: TerminalService(
            connect: { _, _, _, _ in
                connections.add()
                return AsyncStream { $0.yield(.open) }
            },
            reportUsage: { _, _ in }
        ))
        panel.tab = .terminal
        let conversation = ConversationHarness.model(queued: false)
        let composer = ConversationHarness.composer(for: conversation)
        composer.text = "A draft"
        let state = FoldingWindow()

        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.rootViewController = UIHostingController(rootView: FoldingChat(
            window: state, panel: panel, conversation: conversation, composer: composer, bridge: ComposerPanelBridge(composer: composer)
        ))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }

        try await until { connections.count == 1 }
        let item = try #require(panel.activeTerminal)
        let host = try #require(panel.host(for: item))

        state.layout = .compact
        // As the shell does for the chat on screen.
        state.showsSheet = true
        try await until { window.rootViewController?.presentedViewController != nil }
        #expect(panel.effectiveTab == .terminal)
        #expect(composer.text == "A draft")

        state.layout = .regular
        try await until { window.rootViewController?.presentedViewController == nil }
        try await Task.sleep(for: .milliseconds(500))
        #expect(!state.showsSheet)
        #expect(panel.effectiveTab == .terminal)
        #expect(composer.text == "A draft")
        #expect(panel.host(for: item) === host)
        #expect(connections.count == 1)
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<100 where !condition() { try await Task.sleep(for: .milliseconds(100)) }
        #expect(condition())
    }
}
