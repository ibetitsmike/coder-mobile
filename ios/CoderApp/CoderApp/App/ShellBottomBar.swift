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

    private static let barHeight: CGFloat = 72
    private static let bottomGap: CGFloat = 8
    private static let buttonGap: CGFloat = 24
    private static let buttonHeight: CGFloat = 56

    let tabs: [BottomBarTab]
    let selection: BottomBarTab
    let needsYou: Int
    let create: Create?
    let onSelect: (BottomBarTab) -> Void
    @State private var motion = CoderFigureMotion()

    var body: some View {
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
    func bottomBarRoom(withButton: Bool) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear.frame(height: ShellBottomBar.room(withButton: withButton)).allowsHitTesting(false).accessibilityHidden(true)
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
