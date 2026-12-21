import CoderModels
import CoderRealtime
import Foundation
import SwiftUI
import Testing
@testable import TerminalKit

@MainActor
struct TerminalAlertsTests {
    @Test func priorityExitedThenDisconnectedThenLifecycle() {
        #expect(TerminalAlert.current(status: .exited(code: 1), lifecycle: .startError, showsLoaded: true) == .exited(code: 1))
        #expect(TerminalAlert.current(status: .disconnected, lifecycle: .starting, showsLoaded: false) == .disconnected)
        #expect(TerminalAlert.current(status: .connected, lifecycle: .startError, showsLoaded: false) == .startError)
        #expect(TerminalAlert.current(status: .connected, lifecycle: .starting, showsLoaded: false) == .starting)
        #expect(TerminalAlert.current(status: .connected, lifecycle: .ready, showsLoaded: true) == .loaded)
        #expect(TerminalAlert.current(status: .connected, lifecycle: .ready, showsLoaded: false) == nil)
        #expect(TerminalAlert.current(status: .initializing, lifecycle: nil, showsLoaded: false) == nil)
    }

    @Test func loadedOnlyAfterStartingToReady() {
        #expect(TerminalAlert.showsLoaded(from: .starting, to: .ready))
        #expect(!TerminalAlert.showsLoaded(from: .created, to: .ready))
        #expect(!TerminalAlert.showsLoaded(from: nil, to: .ready))
        #expect(!TerminalAlert.showsLoaded(from: .ready, to: .shuttingDown))
    }

    /// `severityIcons` and the exited tones from #1: unknown code info,
    /// zero success, any other code error.
    @Test func severityPerKind() {
        #expect(TerminalAlert.exited(code: nil).severity == .info)
        #expect(TerminalAlert.exited(code: 0).severity == .success)
        #expect(TerminalAlert.exited(code: 1).severity == .error)
        #expect(TerminalAlert.exited(code: 130).severity == .error)
        #expect(TerminalAlert.disconnected.severity == .info)
        #expect(TerminalAlert.startError.severity == .warning)
        #expect(TerminalAlert.starting.severity == .info)
        #expect(TerminalAlert.loaded.severity == .success)
    }

    @Test func exitedRestartsAndTheRestRefresh() {
        #expect(TerminalAlert.exited(code: 1).action == .restart)
        #expect(TerminalAlert.exited(code: nil).action == .restart)
        for alert in [TerminalAlert.disconnected, .startError, .starting, .loaded] {
            #expect(alert.action == .refresh)
        }
    }

    @Test func dismissibleKinds() {
        #expect(!TerminalAlert.exited(code: 0).isDismissible)
        #expect(!TerminalAlert.disconnected.isDismissible)
        #expect(TerminalAlert.startError.isDismissible)
        #expect(TerminalAlert.starting.isDismissible)
        #expect(TerminalAlert.loaded.isDismissible)
    }

    @Test func loadedCopyIsTheWebs() {
        #expect(TerminalAlert.loaded.message == "Startup scripts finished. Refresh to load the updated environment.")
        #expect(TerminalAlert.exited(code: 2).message == "The process exited with code 2.")
        #expect(TerminalAlert.disconnected.message == "Trying to connect...")
    }

    #if canImport(UIKit)
    /// The alert sits below the terminal: the terminal keeps its top, gets
    /// shorter while "Trying to connect..." shows, and the PTY gets the
    /// smaller grid on reconnect, then the full one once the alert goes.
    @Test func alertBelowTheTerminalShrinksIt() async throws {
        let pty = FakePTY()
        let host = TerminalHost(
            target: TerminalTarget(workspaceID: "ws", agentID: "agent", reconnectionToken: "token", command: nil),
            sessionID: "s",
            service: pty.service
        )
        let window = sceneLessWindow(CGRect(x: 0, y: 0, width: 390, height: 700))
        window.rootViewController = UIHostingController(rootView: TerminalScreen(host: host, lifecycle: .ready) {})
        window.isHidden = false
        defer { window.isHidden = true }

        await pty.send(.open)
        let full = try await surfaceFrame(in: window)
        let fullRows = try #require(lastResizeHeight(pty))

        await pty.send(.disconnected(ReconnectSchedule(attempt: 1, delayMilliseconds: 1000, retryingAt: .now + 1)))
        var short = full
        for _ in 0..<100 where short.height == full.height {
            try await Task.sleep(for: .milliseconds(10))
            short = try await surfaceFrame(in: window)
        }
        #expect(short.minY == full.minY)
        #expect(short.height < full.height)

        await pty.send(.open)
        var restored = short
        for _ in 0..<100 where restored.height != full.height {
            try await Task.sleep(for: .milliseconds(10))
            restored = try await surfaceFrame(in: window)
        }
        #expect(restored == full)
        let heights = pty.sentStrings.compactMap(Self.resizeHeight)
        #expect(heights.first == fullRows)
        #expect(heights.contains { $0 < fullRows })
        #expect(heights.last == fullRows)
    }

    /// The start error at the largest size on a narrow, tall screen would
    /// take most of it; the alert stops at its accessibility share (60%)
    /// and its message scrolls.
    @Test func longAlertTakesAtMostItsShare() async throws {
        let bare = try await surfaceFrame(lifecycle: .ready, width: 260, height: 1400)
        let alerted = try await surfaceFrame(lifecycle: .startError, width: 260, height: 1400)
        // At most the screen's height: from above the terminal's 12 pt
        // padding to the window's bottom edge.
        let screenHeight = 1400 - (bare.minY - 12)
        let alertHeight = bare.maxY - alerted.maxY
        let share = TerminalScreen.maximumAccessibilityAlertShare
        #expect(alertHeight > screenHeight * (share - 0.05))
        #expect(alertHeight <= screenHeight * share + 1)
    }

    private func surfaceFrame(lifecycle: WorkspaceAgentLifecycle, width: CGFloat, height: CGFloat) async throws -> CGRect {
        let pty = FakePTY()
        let host = TerminalHost(
            target: TerminalTarget(workspaceID: "ws", agentID: "agent", reconnectionToken: "token", command: nil),
            sessionID: "s",
            service: pty.service
        )
        let window = sceneLessWindow(CGRect(x: 0, y: 0, width: width, height: height))
        window.rootViewController = UIHostingController(
            rootView: TerminalScreen(host: host, lifecycle: lifecycle) {}.environment(\.dynamicTypeSize, .accessibility5)
        )
        window.isHidden = false
        defer { window.isHidden = true }
        await pty.send(.open)
        _ = try await surfaceFrame(in: window)
        // Let the screen measure its height and cap the alert.
        try await Task.sleep(for: .milliseconds(200))
        return try await surfaceFrame(in: window)
    }

    private func lastResizeHeight(_ pty: FakePTY) -> Int? {
        pty.sentStrings.compactMap(Self.resizeHeight).last
    }

    private static func resizeHeight(_ frame: String) -> Int? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(frame.utf8)) as? [String: Any] else { return nil }
        return object["height"] as? Int
    }

    private func surfaceFrame(in window: UIWindow) async throws -> CGRect {
        var found: UIView?
        for _ in 0..<200 where found == nil {
            try await Task.sleep(for: .milliseconds(10))
            found = Self.first(TerminalSurface.Container.self, in: window)
        }
        let surface = try #require(found)
        window.layoutIfNeeded()
        return surface.convert(surface.bounds, to: window)
    }

    private static func first<T: UIView>(_ type: T.Type, in view: UIView) -> T? {
        if let match = view as? T { return match }
        for subview in view.subviews {
            if let match = first(type, in: subview) { return match }
        }
        return nil
    }
    #endif
}

#if canImport(UIKit)
/// Tests run without a scene to give a window.
@diagnose(DeprecatedDeclaration, as: ignored)
@MainActor
private func sceneLessWindow(_ frame: CGRect) -> UIWindow {
    UIWindow(frame: frame)
}
#endif
