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
            CoderColor.surfacePrimary
        }
        .padding(.top, -12)
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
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

/// The list of the selected tab goes back to its top, as a second tap on a system tab does.
@MainActor
func scrollVisibleListToTop(animated: Bool) {
    let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
    func list(in view: UIView) -> UICollectionView? {
        guard !view.isHidden else { return nil }
        if let list = view as? UICollectionView { return list }
        return view.subviews.lazy.compactMap(list(in:)).first
    }
    guard let window, let list = list(in: window) else { return }
    list.setContentOffset(CGPoint(x: 0, y: -list.adjustedContentInset.top), animated: animated)
}
