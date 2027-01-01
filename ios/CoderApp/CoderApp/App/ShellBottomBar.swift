import DesignKit
import SwiftUI

/// The bar of the phones with the button above it. The page fades out behind both.
struct ShellBottomBar: View {
    struct Create {
        let title: LocalizedStringKey
        var isEnabled = true
        let action: () -> Void
    }

    /// What the end of a page needs to scroll free of the bar, without and with the button.
    static func room(withButton: Bool) -> CGFloat {
        barHeight + bottomGap + (withButton ? buttonGap + buttonHeight + 16 : 16)
    }

    /// The same on the closed Duo, from the screen's edge.
    static func tightRoom(withButton: Bool) -> CGFloat {
        tightBottom + BottomBar.tightHeight + (withButton ? tightGap + tightButton + 16 : 16)
    }

    private static let tightBottom = TuckingFigure.bottom
    private static let tightGap: CGFloat = 12
    private static let tightButton: CGFloat = 48
    private static let barHeight: CGFloat = 72
    private static let bottomGap: CGFloat = 8
    private static let buttonGap: CGFloat = 24
    private static let buttonHeight: CGFloat = 56

    let tabs: [BottomBarTab]
    let selection: BottomBarTab
    let needsYou: Int
    let create: Create?
    let tucking: BarTucking
    let onSelect: (BottomBarTab) -> Void
    @State private var motion = CoderFigureMotion()
    @Environment(\.usesTightShell) private var isTight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl

    var body: some View {
        Group {
            if isTight { tight } else { standard }
        }
        .onChange(of: isTight && !reduceMotion && !voiceOver && !switchControl, initial: true) { _, canTuck in
            tucking.canTuck = canTuck
        }
    }

    private var standard: some View {
        VStack(alignment: .trailing, spacing: Self.buttonGap) {
            if let create {
                Button(action: create.action) {
                    Label(create.title, systemImage: "plus")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(CoderColor.contentInvert)
                        .padding(.horizontal, 20)
                        .frame(height: Self.buttonHeight)
                        .background(CoderColor.surfaceInvertPrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(!create.isEnabled)
                .opacity(create.isEnabled ? 1 : 0.5)
                // A disabled button lets touches through to the rows behind it.
                .background(CoderColor.surfacePrimary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityShowsLargeContentViewer()
                .padding(.trailing, 16)
            }
            BottomBar(tabs: tabs, selection: selection, needsYou: needsYou, motion: motion, onSelect: onSelect)
                .padding(.bottom, Self.bottomGap)
                .background(alignment: .bottom) { backdrop }
        }
    }

    /// Measured from the screen's edge. Everything stays in its place for the layout and only
    /// moves, so the lists below do not change with the bar.
    private var tight: some View {
        let isTucked = tucking.isTucked
        return ZStack(alignment: .bottom) {
            backdrop
                .frame(height: Self.tightBottom + BottomBar.tightHeight)
                .allowsHitTesting(!isTucked)
                .opacity(isTucked ? 0 : 1)
                .animation(.easeInOut(duration: 0.2), value: isTucked)
            BottomBar(
                tabs: tabs, selection: selection, needsYou: needsYou, motion: motion, isTight: true, isTucked: isTucked,
                onSelect: onSelect
            )
            .padding(.bottom, Self.tightBottom)
            if isTucked {
                Color.clear
                    .frame(width: 72, height: 56)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        tucking.show()
                        motion.tap()
                    }
                    .accessibilityHidden(true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if let create {
                tightButton(create)
                    .padding(.trailing, 16)
                    .padding(.bottom, Self.tightBottom + BottomBar.tightHeight + Self.tightGap)
                    .offset(y: isTucked ? BottomBar.tightHeight + Self.tightGap : 0)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .animation(.snappy(duration: 0.3), value: isTucked)
        .frame(maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea(.container, edges: .bottom)
    }

    private func tightButton(_ create: Create) -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return Button(action: create.action) {
            Label(create.title, systemImage: "plus")
                .labelStyle(.iconOnly)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(CoderColor.contentInvert)
                .frame(width: Self.tightButton, height: Self.tightButton)
                .background(CoderColor.surfaceInvertPrimary, in: shape)
        }
        .buttonStyle(.plain)
        .disabled(!create.isEnabled)
        .opacity(create.isEnabled ? 1 : 0.5)
        // A disabled button lets touches through to the rows behind it.
        .background(CoderColor.surfacePrimary, in: shape)
        .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
        .accessibilityShowsLargeContentViewer()
    }

    private var backdrop: some View {
        VStack(spacing: 0) {
            LinearGradient(
                colors: [CoderColor.surfacePrimary.opacity(0), CoderColor.surfacePrimary], startPoint: .top, endPoint: .bottom
            )
            .frame(height: 12)
            .allowsHitTesting(false)
            // Takes the touches meant for the rows it hides.
            CoderColor.surfacePrimary
        }
        .padding(.top, -12)
        .ignoresSafeArea(edges: .bottom)
    }
}

extension View {
    /// For a page under the shell's bar: room at its end, and its scrolling moves the bar.
    func bottomBarRoom(_ page: BarPage) -> some View {
        modifier(BottomBarRoom(page: page))
    }
}

private struct BottomBarRoom: ViewModifier {
    let page: BarPage
    @Environment(\.usesTightShell) private var isTight
    @Environment(\.barTucking) private var tucking
    /// Of the window, which the room is added to.
    @State private var safeAreaBottom: CGFloat = 0

    private var room: CGFloat {
        guard isTight else { return ShellBottomBar.room(withButton: page.hasButton) }
        // A keyboard is taller than the room.
        return max(16, ShellBottomBar.tightRoom(withButton: page.hasButton) - safeAreaBottom)
    }

    func body(content: Content) -> some View {
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Color.clear.frame(height: room).allowsHitTesting(false).accessibilityHidden(true)
            }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { safeAreaBottom = $0 }
            .onScrollPhaseChange { _, phase in tucking?.changed(page, to: phase) }
            .onScrollGeometryChange(for: BarScroll.self) { geometry in
                let insets = geometry.contentInsets
                return BarScroll(
                    offset: (geometry.contentOffset.y + insets.top).rounded(),
                    end: (geometry.contentSize.height + insets.top + insets.bottom - geometry.visibleRect.height).rounded()
                )
            } action: { _, scroll in
                tucking?.scrolled(page, to: scroll)
            }
            .toolbarVisibility(.hidden, for: .tabBar)
    }
}

/// The window of a shell. An iPad can show several.
@MainActor
final class WindowAnchor {
    fileprivate weak var view: UIView?
    var window: UIWindow? { view?.window }

    /// The keyboard's notifications go to every window.
    var isEditing: Bool {
        func hasFirstResponder(_ view: UIView) -> Bool { view.isFirstResponder || view.subviews.contains(where: hasFirstResponder) }
        return window.map(hasFirstResponder) ?? false
    }
}

struct WindowAnchorView: UIViewRepresentable {
    let anchor: WindowAnchor

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        anchor.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
}

/// The list of the selected tab goes back to its top, as a second tap on a system tab does.
@MainActor
func scrollVisibleListToTop(in window: UIWindow?, animated: Bool) {
    func list(in view: UIView) -> UICollectionView? {
        guard !view.isHidden else { return nil }
        if let list = view as? UICollectionView { return list }
        return view.subviews.lazy.compactMap(list(in:)).first
    }
    guard let window, let list = list(in: window) else { return }
    list.setContentOffset(CGPoint(x: 0, y: -list.adjustedContentInset.top), animated: animated)
}
