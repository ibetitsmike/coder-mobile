#if canImport(UIKit)
import CoderModels
import DesignKit
import Foundation
import Observation
import SwiftTerm
import SwiftUI
import UIKit

/// A key on the extra keys row (docs/10 screen 14, docs/12 D20).
public enum TerminalExtraKey: CaseIterable, Sendable {
    case escape, tab, control, up, down, left, right
}

/// One terminal: the PTY session and the SwiftTerm view it feeds. Owners
/// keep a host while its tab exists, `attach()` it while shown and
/// `detach()` it when hidden, like `TerminalPanel.tsx:56-87`.
@MainActor
@Observable
public final class TerminalHost {
    public private(set) var target: TerminalTarget
    public private(set) var session: PTYSession
    /// Bumps whenever the emulator view is replaced.
    public private(set) var generation = 0
    public private(set) var isControlActive = false
    public private(set) var isKeyboardShown = false
    public private(set) var isRefreshing = false

    @ObservationIgnored public private(set) var terminalView: SwiftTerm.TerminalView
    @ObservationIgnored public var onShellExit: ((_ hadFocus: Bool) -> Void)?
    @ObservationIgnored public var focusOnNextAttach: Bool?
    /// Opens a link printed in the terminal.
    @ObservationIgnored public var openLink: (URL) -> Void = { UIApplication.shared.open($0) }
    /// Where the workspace's ports forward, read when a link opens
    /// (`openMaybePortForwardedURL`, `site/src/utils/portForward.ts:95-123`).
    @ObservationIgnored public var portForward: () -> PortForwardHost? = { nil }
    @ObservationIgnored private let sessionID: String
    @ObservationIgnored private let service: TerminalService
    @ObservationIgnored private let idleDetach: Duration
    @ObservationIgnored private var connection: Task<Void, Never>?
    @ObservationIgnored private var detachTimer: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var controlObserver: NSObjectProtocol?
    @ObservationIgnored private lazy var delegate = Delegate(host: self)

    public init(target: TerminalTarget, sessionID: String, service: TerminalService, idleDetach: Duration = .seconds(30)) {
        self.target = target
        self.sessionID = sessionID
        self.service = service
        self.idleDetach = idleDetach
        session = PTYSession(target: target, sessionID: sessionID, service: service)
        terminalView = Self.makeView()
        install()
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.keyboardChanged() }
            },
            center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.keyboardChanged() }
            },
        ]
    }

    isolated deinit {
        connection?.cancel()
        detachTimer?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
        controlObserver.map(NotificationCenter.default.removeObserver)
    }

    public var status: TerminalConnectionStatus { session.status }

    /// Shown: cancels a pending detach and connects if needed.
    public func attach() {
        detachTimer?.cancel()
        detachTimer = nil
        guard connection == nil else { return }
        if case .exited = status { return }
        connection = Task { [weak self, session] in
            await session.run()
            guard !Task.isCancelled, let self, session === self.session, case .exited = session.status else { return }
            // A hidden command tab keeps its output and exit alert. Only an
            // explicit restart can create a new process for it.
            self.detachTimer?.cancel()
            self.detachTimer = nil
            self.connection = nil
            if self.target.command == nil {
                self.onShellExit?(self.terminalView.isFirstResponder)
            }
        }
    }

    /// Hidden running sessions stay connected for `idleDetach` (30 s on the web,
    /// `TERMINAL_IDLE_DETACH_MS`), then disconnect and drop the screen.
    /// The agent replays the screen on the next attach.
    public func detach() {
        guard connection != nil, detachTimer == nil else { return }
        let delay = idleDetach
        detachTimer = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.reset()
        }
    }

    /// Disconnects now, for a tab that closed.
    public func stop() {
        detachTimer?.cancel()
        detachTimer = nil
        connection?.cancel()
        connection = nil
    }

    /// "Refresh session": the web reloads the page, which reattaches to the
    /// same PTY with a fresh emulator.
    public func refresh() {
        if case .exited = status { return }
        isRefreshing = true
        reset()
        attach()
        isRefreshing = false
    }

    /// "Restart" after the process exited: a new PTY session under
    /// `reconnectionToken` in a fresh emulator. The agent keeps the exited
    /// session for a while, so the old token would only exit again
    /// (`TerminalPage.tsx` `restartSession`).
    public func restart(reconnectionToken: String) {
        target.reconnectionToken = reconnectionToken
        reset()
        attach()
    }

    /// Opens a link the terminal printed, a local one through its forwarded port.
    public func open(link: String) {
        guard let url = URL(string: portForward()?.rewritingLocalhost(link) ?? link) else { return }
        openLink(url)
    }

    private func reset() {
        stop()
        terminalView.terminalDelegate = nil
        session = PTYSession(target: target, sessionID: sessionID, service: service)
        terminalView = Self.makeView()
        install()
        generation += 1
    }

    // MARK: Keys

    public func press(_ key: TerminalExtraKey) {
        let view = terminalView
        let applicationCursor = view.getTerminal().applicationCursor
        switch key {
        case .escape: view.send(EscapeSequences.cmdEsc)
        case .tab: view.send(EscapeSequences.cmdTab)
        case .control:
            view.controlModifier.toggle()
            isControlActive = view.controlModifier
        case .up: view.send(applicationCursor ? EscapeSequences.moveUpApp : EscapeSequences.moveUpNormal)
        case .down: view.send(applicationCursor ? EscapeSequences.moveDownApp : EscapeSequences.moveDownNormal)
        case .left: view.send(applicationCursor ? EscapeSequences.moveLeftApp : EscapeSequences.moveLeftNormal)
        case .right: view.send(applicationCursor ? EscapeSequences.moveRightApp : EscapeSequences.moveRightNormal)
        }
        if key != .control, view.controlModifier {
            view.controlModifier = false
        }
    }

    public func toggleKeyboard() {
        setKeyboardFocus(!terminalView.isFirstResponder)
    }

    func setKeyboardFocus(_ focused: Bool) {
        if focused {
            _ = terminalView.becomeFirstResponder()
        } else {
            _ = terminalView.resignFirstResponder()
        }
    }

    private func keyboardChanged() {
        // The notification fires before the responder settles.
        Task { [weak self] in
            guard let self else { return }
            isKeyboardShown = terminalView.isFirstResponder
        }
    }

    // MARK: View

    private func install() {
        let view = terminalView
        view.terminalDelegate = delegate
        session.onOutput = { [weak view] data in
            view?.feed(byteArray: ArraySlice(data))
        }
        controlObserver.map(NotificationCenter.default.removeObserver)
        isControlActive = false
        controlObserver = NotificationCenter.default.addObserver(
            forName: .terminalViewControlModifierReset, object: view, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.isControlActive = false }
        }
    }

    static func makeView() -> SwiftTerm.TerminalView {
        let view = SwiftTerm.TerminalView(frame: .zero, font: TerminalAppearance.font())
        // Let SwiftTerm own Escape, arrows and Control chords while focused.
        // Command-C copies its selection and Command-V pastes into the PTY.
        view.accessibilityIdentifier = PaneInput.terminal
        let bold = TerminalAppearance.font(bold: true)
        view.setFonts(normal: TerminalAppearance.font(), bold: bold, italic: TerminalAppearance.font(), boldItalic: bold)
        // The extra keys row replaces SwiftTerm's own accessory bar.
        view.inputAccessoryView = nil
        view.keyboardAppearance = .dark
        view.nativeBackgroundColor = TerminalAppearance.background
        view.nativeForegroundColor = TerminalAppearance.foreground
        view.installColors(TerminalAppearance.ansi)
        return view
    }

    /// Bridges SwiftTerm's callbacks to the host.
    /// SwiftTerm calls it on the main thread.
    @MainActor
    final class Delegate: @preconcurrency TerminalViewDelegate {
        weak var host: TerminalHost?

        init(host: TerminalHost) {
            self.host = host
        }

        func sizeChanged(source: SwiftTerm.TerminalView, newCols: Int, newRows: Int) {
            #if DEBUG
            TerminalLayoutProbe.noteResize()
            #endif
            host?.session.resize(TerminalSize(rows: newRows, columns: newCols))
        }

        func send(source: SwiftTerm.TerminalView, data: ArraySlice<UInt8>) {
            host?.session.send(input: String(decoding: data, as: UTF8.self))
        }

        func requestOpenLink(source: SwiftTerm.TerminalView, link: String, params: [String: String]) {
            host?.open(link: link)
        }

        /// OSC 52 copies to the clipboard (`WorkspaceTerminal.tsx:104-124`).
        func clipboardCopy(source: SwiftTerm.TerminalView, content: Data) {
            guard let text = String(data: content, encoding: .utf8) else { return }
            UIPasteboard.general.string = text
        }

        func setTerminalTitle(source: SwiftTerm.TerminalView, title: String) {}
        func hostCurrentDirectoryUpdate(source: SwiftTerm.TerminalView, directory: String?) {}
        func scrolled(source: SwiftTerm.TerminalView, position: Double) {}
        func bell(source: SwiftTerm.TerminalView) {}
        func iTermContent(source: SwiftTerm.TerminalView, content: ArraySlice<UInt8>) {}
        func rangeChanged(source: SwiftTerm.TerminalView, startY: Int, endY: Int) {}
    }
}

/// The emulator's font and colors. The web's default terminal font is Geist
/// Mono (`DEFAULT_TERMINAL_FONT`, `site/src/theme/constants.ts:36`); the
/// palette is xterm.js's default, which the web does not override.
enum TerminalAppearance {
    static func font(bold: Bool = false) -> UIFont {
        CoderFonts.register()
        let face: CoderFonts.Face = bold ? .codeMedium : .codeRegular
        let base = UIFont(name: face.name, size: 13) ?? .monospacedSystemFont(ofSize: 13, weight: bold ? .medium : .regular)
        return UIFontMetrics(forTextStyle: .body).scaledFont(for: base, maximumPointSize: 22)
    }

    /// The palette is for a dark background, which the web's terminal keeps
    /// in its light theme too.
    private static let dark = UITraitCollection(userInterfaceStyle: .dark)
    static var background: UIColor { UIColor(CoderColor.surfacePrimary).resolvedColor(with: dark) }
    static var foreground: UIColor { UIColor(CoderColor.contentPrimary).resolvedColor(with: dark) }

    static var ansi: [SwiftTerm.Color] {
        [
        0x2E3436, 0xCC0000, 0x4E9A06, 0xC4A000, 0x3465A4, 0x75507B, 0x06989A, 0xD3D7CF,
        0x555753, 0xEF2929, 0x8AE234, 0xFCE94F, 0x729FCF, 0xAD7FA8, 0x34E2E2, 0xEEEEEC,
        ].map { (hex: Int) in
            SwiftTerm.Color(
                red: UInt16((hex >> 16) & 0xFF) * 257,
                green: UInt16((hex >> 8) & 0xFF) * 257,
                blue: UInt16(hex & 0xFF) * 257
            )
        }
    }
}
#endif
