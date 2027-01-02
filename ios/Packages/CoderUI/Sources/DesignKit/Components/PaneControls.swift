import SwiftUI
import UIKit

public struct TraversePane {
    private let move: @MainActor (Int) -> Void
    public init(_ move: @escaping @MainActor (Int) -> Void) { self.move = move }
    @MainActor public func callAsFunction(backward: Bool) { move(backward ? -1 : 1) }
}

public enum PaneInput {
    public static let terminal = "coder-terminal"
    public static let composer = "chat-composer-editor"
}

public struct TranscriptScrollRequest: Equatable, Sendable {
    public enum Direction: Sendable { case up, down, top, latest }
    public let direction: Direction
    private let id = UUID()

    public init(_ direction: Direction) { self.direction = direction }
}

public struct ComposerKeystroke: Equatable, Sendable {
    public let text: String
    private let id = UUID()

    public init(_ text: String) { self.text = text }
}

public struct OpenPaneWindow {
    private let open: @MainActor (String) -> Void
    public init(_ open: @escaping @MainActor (String) -> Void) { self.open = open }
    @MainActor public func callAsFunction(_ id: String) { open(id) }
}

extension Array where Element: Identifiable {
    /// The row before or after the one with `id`, for the keys that go through a list.
    public func neighbor(of id: Element.ID?, forward: Bool, wrap: Bool) -> Element? {
        guard let index = firstIndex(where: { $0.id == id }) else { return forward ? first : last }
        let next = index + (forward ? 1 : -1)
        if indices.contains(next) { return self[next] }
        if !wrap { return self[index] }
        return forward ? first : last
    }
}

extension EnvironmentValues {
    @Entry public var traversePane: TraversePane?
    @Entry public var windowWidth: CGFloat = 0
    /// What the rail of the regular layout takes from the window, 0 while it is closed.
    @Entry public var railWidth: CGFloat = 0
    /// What the column of the regular layout takes from the window.
    @Entry public var columnWidth: CGFloat = 0
    @Entry public var panelReplacement: PanelReplacement?
    @Entry public var findInSidebar = 0
    @Entry public var openChatWindow: OpenPaneWindow?
    @Entry public var openWorkspaceWindow: OpenPaneWindow?
    @Entry public var selectedChatID: String?
    @Entry public var selectedWorkspaceID: String?
    @Entry public var sidebarFocused = false
    @Entry public var inspectorFocused = false
    @Entry public var cycleChat = 0
    @Entry public var focusChatComposer = 0
    @Entry public var composerKeystroke: ComposerKeystroke?
    @Entry public var toggleInspector = 0
    @Entry public var transcriptScroll: TranscriptScrollRequest?
}

public struct PaneDivider: View {
    let showsLine: Bool
    let reset: () -> Void
    let resize: (CGFloat) -> Void
    let ended: () -> Void
    @Environment(\.layoutDirection) private var direction
    @State private var previous: CGFloat = 0
    @State private var hovered = false

    public init(showsLine: Bool = true, reset: @escaping () -> Void, resize: @escaping (CGFloat) -> Void, ended: @escaping () -> Void = {}) {
        self.showsLine = showsLine
        self.ended = ended
        self.reset = reset
        self.resize = resize
    }

    public var body: some View {
        Color.clear.frame(width: 1)
            .background { if showsLine { CoderColor.border.ignoresSafeArea(.container, edges: .vertical) } }
            .overlay {
                Capsule().fill(hovered ? CoderColor.contentPrimary : CoderColor.contentSecondary)
                    .frame(width: 4, height: 42)
                    .frame(width: 44, height: 72)
                    .background(ResizePointer())
                    .contentShape(Rectangle())
                    .gesture(drag)
                    .onTapGesture(count: 2, perform: reset)
                    .onHover { hovered = $0 }
                    .accessibilityElement()
                    .accessibilityLabel(DK.string("pane.resize"))
                    .accessibilityAdjustableAction { adjustment in
                        resize(adjustment == .increment ? 20 : -20)
                    }
                    .accessibilityAction(named: Text(DK.string("pane.reset")), reset)
            }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                let delta = value.translation.width - previous
                previous = value.translation.width
                resize(direction == .rightToLeft ? -delta : delta)
            }
            .onEnded { _ in
                previous = 0
                ended()
            }
    }
}

private struct ResizePointer: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.addInteraction(UIPointerInteraction(delegate: context.coordinator))
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
    func makeCoordinator() -> Cursor { Cursor() }

    final class Cursor: NSObject, UIPointerInteractionDelegate {
        func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
            let path = UIBezierPath()
            let points = [CGPoint(x: -13, y: 0), CGPoint(x: -5, y: -7), CGPoint(x: -5, y: -2),
                          CGPoint(x: 5, y: -2), CGPoint(x: 5, y: -7), CGPoint(x: 13, y: 0),
                          CGPoint(x: 5, y: 7), CGPoint(x: 5, y: 2), CGPoint(x: -5, y: 2), CGPoint(x: -5, y: 7)]
            path.move(to: points[0])
            for point in points.dropFirst() { path.addLine(to: point) }
            path.close()
            return UIPointerStyle(shape: .path(path))
        }
    }
}
