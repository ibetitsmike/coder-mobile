#if canImport(UIKit)
import CoderModels
import DesignKit
import SwiftUI
import UIKit

/// A terminal with the web's alert row below it, then the extra keys row
/// (docs/10 screen 14), which stays right above the software keyboard. It
/// holds the connection while on screen and lets it go 30 s after it leaves.
public struct TerminalScreen: View {
    let host: TerminalHost
    let lifecycle: WorkspaceAgentLifecycle?
    let onRestart: () -> Void
    @State private var height: CGFloat = 0
    @Environment(\.inspectorFocused) private var inspectorFocused
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// The share of the screen an alert may take; a longer message scrolls
    /// inside its row, so the terminal keeps the rest.
    static let maximumAlertShare: CGFloat = 0.45
    /// At accessibility sizes 45% held two lines of the startup message;
    /// the terminal keeps four tenths of the screen.
    static let maximumAccessibilityAlertShare: CGFloat = 0.6

    /// `onRestart` starts a new session after the process exited.
    public init(host: TerminalHost, lifecycle: WorkspaceAgentLifecycle?, onRestart: @escaping () -> Void) {
        self.host = host
        self.lifecycle = lifecycle
        self.onRestart = onRestart
    }

    public var body: some View {
        VStack(spacing: 0) {
            TerminalSurface(host: host, generation: host.generation, textSize: host.textSize.points)
                // SwiftTerm has nothing for VoiceOver, which cannot pinch.
                .accessibilityElement()
                .accessibilityLabel(L10n.string("screen.label"))
                .accessibilityValue(L10n.format("screen.textSize", Int(host.textSize.points)))
                .accessibilityAdjustableAction { direction in
                    host.textSize.set(host.textSize.points + (direction == .increment ? 1 : -1))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 12)
                .background(CoderColor.surfacePrimary)
            let share = dynamicTypeSize.isAccessibilitySize ? Self.maximumAccessibilityAlertShare : Self.maximumAlertShare
            if host.copyRequest != nil {
                CappedHeight(maxHeight: height > 0 ? height * share : nil) {
                    CopyQuestion(onAnswer: host.answerCopy)
                }
                .layoutPriority(1)
            }
            CappedHeight(maxHeight: height > 0 ? height * share : nil) {
                TerminalAlerts(
                    status: host.status,
                    lifecycle: lifecycle,
                    isRefreshing: host.isRefreshing,
                    onRefresh: host.refresh,
                    onRestart: onRestart
                )
                    // The web's refresh reloads the page, which brings a
                    // dismissed alert back and drops "loaded".
                    .id(host.generation)
            }
            // The stack split the room evenly with the terminal, short of the
            // cap, so the alert asks first.
            .layoutPriority(dynamicTypeSize.isAccessibilitySize ? 1 : 0)
            ExtraKeysRow(host: host)
        }
        .background(CoderColor.surfacePrimary)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .onAppear {
            host.attach()
            if host.focusOnNextAttach ?? inspectorFocused { host.setKeyboardFocus(true) }
            host.focusOnNextAttach = nil
        }
        .onChange(of: inspectorFocused) { _, focused in host.setKeyboardFocus(focused) }
        .onDisappear { host.detach() }
        .environment(\.colorScheme, .dark)
    }
}

/// Asks before the first copy by a program. A row and not a dialog, so that a
/// program cannot put a button under a finger that is typing.
private struct CopyQuestion: View {
    let onAnswer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space8) {
            ViewThatFits(in: .vertical) {
                text
                ScrollView { text }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: CoderMetrics.space8) { answers }
                VStack(alignment: .trailing, spacing: CoderMetrics.space8) { answers }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.vertical, CoderMetrics.space8)
        .background(CoderColor.surfaceSecondary)
        .overlay(alignment: .top) { Rectangle().fill(CoderColor.border).frame(height: 1) }
        .onAppear { AccessibilityNotification.Announcement(L10n.string("copy.question")).post() }
    }

    private var text: some View {
        Text(L10n.string("copy.question"))
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.contentPrimary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var answers: some View {
        Button { onAnswer(false) } label: { AlertCapsule { Text(L10n.string("copy.deny")) } }
            .buttonStyle(.plain)
        Button { onAnswer(true) } label: { AlertCapsule { Text(L10n.string("copy.allow")) } }
            .buttonStyle(.plain)
    }
}

/// The look of a button in the rows above the keys.
private struct AlertCapsule<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .coderTextStyle(.callout)
            .lineLimit(1)
            .foregroundStyle(CoderColor.contentPrimary)
            .padding(.horizontal, CoderMetrics.space12)
            .frame(minHeight: 32)
            .overlay(Capsule().strokeBorder(CoderColor.borderSecondary))
            .contentShape(Capsule())
    }
}

/// Proposes at most `maxHeight` and takes the child's own height, where a
/// `frame(maxHeight:)` would take the whole cap.
private struct CappedHeight: Layout {
    let maxHeight: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(capped(proposal)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: capped(proposal))
    }

    private func capped(_ proposal: ProposedViewSize) -> ProposedViewSize {
        guard let maxHeight else { return proposal }
        return ProposedViewSize(width: proposal.width, height: min(proposal.height ?? maxHeight, maxHeight))
    }
}

/// Hosts the current emulator view; a refresh or detach swaps it. A pinch
/// changes the text size.
struct TerminalSurface: UIViewRepresentable {
    let host: TerminalHost
    let generation: Int
    let textSize: CGFloat

    func makeUIView(context: Context) -> Container {
        let container = Container()
        updateUIView(container, context: context)
        return container
    }

    func updateUIView(_ container: Container, context: Context) {
        container.textSize = host.textSize
        container.show(host.terminalView)
        host.applyTextSize()
    }

    final class Container: UIView, UIGestureRecognizerDelegate {
        var textSize: TerminalTextSize?
        private var pinchStart: CGFloat = 0

        override init(frame: CGRect) {
            super.init(frame: frame)
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched))
            pinch.delegate = self
            addGestureRecognizer(pinch)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        /// The emulator's own pan often starts before the fingers spread.
        func gestureRecognizer(_: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view?.isDescendant(of: self) == true
        }

        @objc private func pinched(_ pinch: UIPinchGestureRecognizer) {
            guard let textSize else { return }
            switch pinch.state {
            case .began:
                pinchStart = textSize.points
                // Stop a scroll or a mouse drag that the same fingers began.
                for case let pan as UIPanGestureRecognizer in subviews.flatMap({ $0.gestureRecognizers ?? [] }) where pan.isEnabled {
                    pan.isEnabled = false
                    pan.isEnabled = true
                }
            case .changed:
                textSize.set(pinchStart * pinch.scale)
            default:
                break
            }
        }

        func show(_ view: UIView) {
            guard view.superview !== self else { return }
            subviews.forEach { $0.removeFromSuperview() }
            view.frame = bounds
            view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(view)
        }

        #if DEBUG
        override func layoutSubviews() {
            super.layoutSubviews()
            TerminalLayoutProbe.noteLayout(width: bounds.width)
        }
        #endif
    }
}

/// esc, tab, ctrl (sticky) and the arrows, with the keyboard button pinned
/// at the trailing edge. It sits at the bottom of the terminal, which keeps
/// it above the software keyboard when that is shown.
struct ExtraKeysRow: View {
    let host: TerminalHost
    private static let fadeWidth: CGFloat = 20

    var body: some View {
        HStack(spacing: CoderMetrics.space8) {
            ScrollView(.horizontal) {
                HStack(spacing: CoderMetrics.space8) {
                    ForEach(TerminalExtraKey.allCases, id: \.self) { key in
                        KeyButton(key: key, isActive: key == .control && host.isControlActive) { host.press(key) }
                    }
                }
                .padding(.vertical, 1)
            }
            .scrollIndicators(.hidden)
            // A soft trailing edge, so a key cut by the pinned button reads
            // as scrollable; the margin lets the last key clear the fade.
            .contentMargins(.trailing, Self.fadeWidth, for: .scrollContent)
            .mask {
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: Self.fadeWidth)
                }
            }
            Button(action: host.toggleKeyboard) {
                Image(systemName: host.isKeyboardShown ? "keyboard.chevron.compact.down" : "keyboard")
                    .font(.system(size: 17))
                    .frame(width: 52, height: 40)
            }
            .buttonStyle(ExtraKeyStyle(isActive: false))
            .accessibilityLabel(L10n.string(host.isKeyboardShown ? "keys.hideKeyboard" : "keys.showKeyboard"))
        }
        .padding(.horizontal, CoderMetrics.space12)
        .padding(.vertical, CoderMetrics.space8)
        .background(CoderColor.surfacePrimary)
        .overlay(alignment: .top) { Rectangle().fill(CoderColor.border).frame(height: 1) }
    }

    private struct KeyButton: View {
        let key: TerminalExtraKey
        let isActive: Bool
        let action: () -> Void

        var body: some View {
            Button(action: action) {
                Group {
                    if let symbol {
                        Image(systemName: symbol).font(.system(size: 15, weight: .medium))
                    } else {
                        Text(verbatim: title).coderTextStyle(.code)
                    }
                }
                .frame(minWidth: 24)
                .padding(.horizontal, symbol == nil ? 14 : 8)
                .frame(height: 40)
            }
            .buttonStyle(ExtraKeyStyle(isActive: isActive))
            .accessibilityLabel(L10n.string(accessibilityKey))
            .accessibilityAddTraits(isActive ? .isSelected : [])
        }

        private var title: String {
            switch key {
            case .escape: "esc"
            case .tab: "tab"
            case .control: "ctrl"
            default: ""
            }
        }

        private var symbol: String? {
            switch key {
            case .up: "arrow.up"
            case .down: "arrow.down"
            case .left: "arrow.left"
            case .right: "arrow.right"
            default: nil
            }
        }

        private var accessibilityKey: String {
            switch key {
            case .escape: "keys.escape"
            case .tab: "keys.tab"
            case .control: "keys.control"
            case .up: "keys.up"
            case .down: "keys.down"
            case .left: "keys.left"
            case .right: "keys.right"
            }
        }
    }

    private struct ExtraKeyStyle: ButtonStyle {
        let isActive: Bool
        @Environment(\.shellLayout) private var layout

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(isActive ? CoderColor.contentInvert : CoderColor.contentPrimary)
                .background(
                    Capsule().fill(isActive ? CoderColor.surfaceInvertPrimary : (configuration.isPressed ? CoderColor.surfaceTertiary : CoderColor.surfaceSecondary))
                )
                .overlay(Capsule().strokeBorder(CoderColor.borderSecondary, lineWidth: isActive ? 0 : 1))
                .frame(minWidth: layout == .regular ? CoderMetrics.touchTarget : 40,
                       minHeight: layout == .regular ? CoderMetrics.touchTarget : 40)
                .contentShape(Rectangle())
                .hoverEffect(.highlight)
        }
    }
}

/// `WorkspaceTerminalAlerts` (`site/src/modules/terminal/WorkspaceTerminalAlerts.tsx`):
/// the web's alert row (`TerminalAlert`, :183-225) for the current alert.
struct TerminalAlerts: View {
    let status: TerminalConnectionStatus
    let lifecycle: WorkspaceAgentLifecycle?
    let isRefreshing: Bool
    let onRefresh: () -> Void
    let onRestart: () -> Void
    @State private var showsLoadedScripts = false
    @State private var dismissed: TerminalAlert?

    var body: some View {
        Group {
            if let alert = TerminalAlert.current(status: status, lifecycle: lifecycle, showsLoaded: showsLoadedScripts),
               alert != dismissed {
                TerminalAlertRow(
                    alert: alert,
                    isRefreshing: isRefreshing,
                    onAction: action(for: alert),
                    onDismiss: { dismissed = alert }
                )
                .id(alert)
            }
        }
        .onChange(of: lifecycle) { old, new in
            showsLoadedScripts = TerminalAlert.showsLoaded(from: old, to: new)
        }
    }

    private func action(for alert: TerminalAlert) -> () -> Void {
        alert.action == .restart ? onRestart : onRefresh
    }
}

/// One row with a top border on `surface-secondary`: the severity icon, the
/// text, the action, and Dismiss where the web has it. Where a message that
/// wraps would get less than `minimumTextWidth` beside the action (a phone's
/// panel sheet), the action goes under the text instead, aligned with it; at
/// accessibility sizes the icon goes above the text too.
struct TerminalAlertRow: View {
    let alert: TerminalAlert
    let isRefreshing: Bool
    let onAction: () -> Void
    let onDismiss: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var iconSize: CGFloat = 15
    @State private var hasMoreBelow = false

    static let minimumTextWidth: CGFloat = 200
    private static let fadeHeight: CGFloat = 24

    var body: some View {
        // The scrolling layout only when the row is shorter than the text
        // (`TerminalScreen.maximumAlertShare`), so the icon, the action and
        // Dismiss stay on screen; it lays out by the top edge, as a scroll
        // view has no text baseline.
        ViewThatFits(in: .vertical) {
            layout(scrolls: false)
            layout(scrolls: true)
        }
        .padding(.horizontal, CoderMetrics.space16)
        .padding(.vertical, CoderMetrics.space8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(CoderColor.surfaceSecondary)
        .overlay(alignment: .top) { Rectangle().fill(CoderColor.border).frame(height: 1) }
        .onAppear {
            AccessibilityNotification.Announcement("\(severityWord), \(String(message.characters))").post()
        }
    }

    @ViewBuilder
    private func layout(scrolls: Bool) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                HStack {
                    icon
                    Spacer(minLength: 0)
                    dismissButton
                }
                if scrolls { scrollingText } else { text }
                actionButton
            }
        } else if scrolls {
            HStack(alignment: .top, spacing: CoderMetrics.space12) {
                icon
                VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                    scrollingText
                    actionButton
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                dismissButton
            }
        } else {
            ViewThatFits(in: .horizontal) {
                // A short message on one line, such as "Trying to connect...".
                HStack(spacing: CoderMetrics.space12) {
                    icon
                    text.fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                    actionButton
                    dismissButton
                }
                HStack(spacing: CoderMetrics.space12) {
                    icon
                    text.frame(minWidth: Self.minimumTextWidth, idealWidth: Self.minimumTextWidth, maxWidth: .infinity, alignment: .leading)
                    actionButton
                    dismissButton
                }
                HStack(alignment: .firstTextBaseline, spacing: CoderMetrics.space12) {
                    icon
                    VStack(alignment: .leading, spacing: CoderMetrics.space8) {
                        text
                        actionButton
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // Centered on the first line of the text.
                    dismissButton
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 5 }
                }
            }
        }
    }

    private var icon: some View {
        Image(systemName: iconName)
            .font(.system(size: iconSize))
            .foregroundStyle(iconColor)
            .accessibilityHidden(true)
    }

    private var text: some View {
        Text(message)
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.contentPrimary)
            .tint(CoderColor.contentLink)
            .fixedSize(horizontal: false, vertical: true)
            // The web's sr-only "Info: " before the text.
            .accessibilityLabel("\(severityWord), \(String(message.characters))")
    }

    private var scrollingText: some View {
        ScrollView {
            text.frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicatorsFlash(onAppear: true)
        .onScrollGeometryChange(for: Bool.self) { $0.visibleRect.maxY < $0.contentSize.height - 1 } action: { _, more in
            hasMoreBelow = more
        }
        // A line cut at the bottom reads as more to scroll, not clipping.
        .mask {
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, hasMoreBelow ? .clear : .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.fadeHeight)
            }
        }
    }

    private var actionButton: some View {
        Button(action: onAction) {
            AlertCapsule {
                Label(actionTitle, systemImage: alert.action == .restart ? "arrow.counterclockwise" : "arrow.clockwise")
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .disabled(alert.action == .refresh && isRefreshing)
        .opacity(alert.action == .refresh && isRefreshing ? 0.5 : 1)
    }

    @ViewBuilder
    private var dismissButton: some View {
        if alert.isDismissible {
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .scaledGlyph(size: 12, weight: .semibold, side: 32)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .contentShape(Rectangle().inset(by: -6))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L10n.string("alert.dismiss"))
        }
    }

    private var actionTitle: String {
        switch alert.action {
        case .restart: L10n.string("alert.restart")
        case .refresh: L10n.string(isRefreshing ? "alert.refreshing" : "alert.refresh")
        }
    }

    private var message: AttributedString {
        (try? AttributedString(markdown: alert.message)) ?? AttributedString(alert.message)
    }

    private var iconName: String {
        switch alert.severity {
        case .info: "info.circle"
        case .success: "checkmark.circle"
        case .warning: "exclamationmark.triangle"
        case .error: "exclamationmark.circle"
        }
    }

    private var iconColor: SwiftUI.Color {
        switch alert.severity {
        case .info: CoderColor.highlightSky
        case .success: CoderColor.success
        case .warning: CoderColor.borderWarning
        case .error: CoderColor.destructive
        }
    }

    private var severityWord: String {
        switch alert.severity {
        case .info: L10n.string("alert.severity.info")
        case .success: L10n.string("alert.severity.success")
        case .warning: L10n.string("alert.severity.warning")
        case .error: L10n.string("alert.severity.error")
        }
    }
}
#endif
