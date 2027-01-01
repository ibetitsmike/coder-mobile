import SwiftUI
import UIKit

/// The window y of the enclosing view controller's safe-area top, below
/// the status and navigation bars, and of the keyboard's top, or the
/// safe-area bottom while no keyboard covers it. They come from UIKit,
/// which keeps them in place when a screen too tall for the room makes
/// SwiftUI push its views up under the bars.
struct ScreenRoom: Equatable {
    var top: CGFloat
    var bottom: CGFloat
    var shortcutsBarInset: CGFloat?
    var homeIndicatorInset: CGFloat

    /// Only the part of a docked hardware keyboard bar above the home indicator.
    static func shortcutsBarInset(keyboard: CGRect?, window: CGRect, safeAreaBottom: CGFloat) -> CGFloat? {
        guard let keyboard, keyboard.height < SoftwareKeyboard.minimumHeight, keyboard.intersects(window) else { return nil }
        let safeBottom = window.maxY - safeAreaBottom
        let extra = safeBottom - bottom(safeBottom: safeBottom, keyboard: keyboard, window: window)
        return extra > 0 ? extra : nil
    }

    /// `keyboard` in window coordinates. A floating or undocked keyboard
    /// leaves the bottom clear.
    static func bottom(safeBottom: CGFloat, keyboard: CGRect?, window: CGRect) -> CGFloat {
        guard let keyboard, !keyboard.isEmpty, keyboard.maxY >= window.maxY - 1 else { return safeBottom }
        return min(safeBottom, keyboard.minY)
    }
}

/// Let the regular shell defer keyboard avoidance to the focused chat pane.
public enum ComposerBarInset: PreferenceKey {
    public static let defaultValue: CGFloat? = nil

    public static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        value = value ?? nextValue()
    }
}

/// Reports the `ScreenRoom` of the view controller it is placed in.
struct ScreenRoomProbe: UIViewRepresentable {
    let onChange: (ScreenRoom) -> Void

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.onChange = onChange
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {
        probe.onChange = onChange
        // A bar that leaves changes the controller's insets, not the probe's.
        probe.setNeedsLayout()
    }

    final class Probe: UIView {
        var onChange: ((ScreenRoom) -> Void)?
        private var reported: ScreenRoom?
        /// In screen coordinates.
        private var keyboardFrame: CGRect?

        override init(frame: CGRect) {
            super.init(frame: frame)
            NotificationCenter.default.addObserver(
                self, selector: #selector(keyboardWillChangeFrame), name: UIResponder.keyboardWillChangeFrameNotification, object: nil
            )
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

        @objc private func keyboardWillChangeFrame(_ note: Notification) {
            keyboardFrame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
            report()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            report()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            report()
        }

        override func safeAreaInsetsDidChange() {
            super.safeAreaInsetsDidChange()
            report()
        }

        private func report() {
            guard let window,
                  let controller = sequence(first: self as UIResponder, next: \.next).first(where: { $0 is UIViewController }) as? UIViewController,
                  let view = controller.view else { return }
            let safe = view.bounds.inset(by: view.safeAreaInsets)
            let keyboard = keyboardFrame.flatMap { frame in
                window.windowScene.map { window.convert(frame, from: $0.screen.coordinateSpace) }
            }
            let room = ScreenRoom(
                top: view.convert(CGPoint(x: 0, y: safe.minY), to: nil).y,
                bottom: ScreenRoom.bottom(
                    safeBottom: view.convert(CGPoint(x: 0, y: safe.maxY), to: nil).y, keyboard: keyboard, window: window.bounds
                ),
                shortcutsBarInset: traitCollection.userInterfaceIdiom == .pad ? ScreenRoom.shortcutsBarInset(
                    keyboard: keyboard, window: window.bounds, safeAreaBottom: window.safeAreaInsets.bottom
                ) : nil,
                homeIndicatorInset: window.safeAreaInsets.bottom
            )
            guard room != reported else { return }
            reported = room
            // Not during the layout pass that reads it.
            Task { @MainActor [onChange] in onChange?(room) }
        }
    }
}

extension View {
    /// This view at its own height up to `maximumHeight`, past which it
    /// scrolls, with the top of the subview `anchor` identifies in view.
    func scrollsPast(_ maximumHeight: CGFloat?, keepingInView anchor: some Hashable & Sendable) -> some View {
        modifier(ScrollsPast(maximumHeight: maximumHeight, anchor: anchor))
    }
}

private struct ScrollsPast<Anchor: Hashable & Sendable>: ViewModifier {
    let maximumHeight: CGFloat?
    let anchor: Anchor
    @State private var height: CGFloat = 0
    @State private var position = ScrollPosition()

    /// What the scroll view's room changes with.
    private struct Room: Equatable {
        var height: CGFloat
        var insets: EdgeInsets
    }

    func body(content: Content) -> some View {
        HeightLimit(maximum: maximumHeight) {
            ScrollView(.vertical) {
                content
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize, axes: .vertical)
            .scrollPosition($position)
            .onChange(of: anchor) { _, target in
                if overflows { position.scrollTo(id: target, anchor: .top) }
            }
            // The scroll view insets its content for the keyboard and the
            // home indicator below it, and the keyboard moving changes that
            // inset, which moves the content.
            .onScrollGeometryChange(for: Room.self) { Room(height: $0.containerSize.height, insets: $0.contentInsets) } action: { _, _ in
                // Scrolling to a child when the whole card fits can offset
                // its hit targets from the visible controls on iPhone.
                if overflows { position.scrollTo(id: anchor, anchor: .top) }
            }
            .scrollClipDisabled()
        }
        // The scroll view runs on under the keyboard. A menu over the
        // content, like the "/" menu, reaches past the top while nothing is
        // scrolled out of view.
        .clipShape(ClipBelow(clipsTop: overflows))
    }

    private var overflows: Bool {
        maximumHeight.map { height > $0 } ?? false
    }
}

/// Clips at the bottom, and at the top when `clipsTop`.
private struct ClipBelow: Shape {
    var clipsTop: Bool

    func path(in rect: CGRect) -> Path {
        let reach: CGFloat = 10_000
        let top = clipsTop ? rect.minY : rect.minY - reach
        return Path(CGRect(x: rect.minX - reach, y: top, width: rect.width + 2 * reach, height: rect.maxY - top))
    }
}

/// Its content's own height, at most `maximum`.
private struct HeightLimit: Layout {
    let maximum: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let size = subview.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil))
        return CGSize(width: proposal.width ?? size.width, height: max(0, min(size.height, maximum ?? .greatestFiniteMagnitude)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
