import SwiftUI
import Testing
import UIKit
@testable import CoderApp

@MainActor
@Suite("A second tap on a place", .serialized)
struct ScrollListToTopTests {
    /// The list on the left is above the chat, as in `TwoPane`, so the chat is found first in the window.
    private struct Panes: View {
        let anchor: WindowAnchor
        let hasList: Bool

        var body: some View {
            HStack(spacing: 0) {
                NavigationStack {
                    Group {
                        if hasList { List(0..<100, id: \.self) { Text("List \($0)") } } else { Text("Empty") }
                    }
                    .background { WindowAnchorView(anchor: anchor) }
                }
                .frame(width: 300)
                .zIndex(1)
                NavigationStack { List(0..<100, id: \.self) { Text("Chat \($0)") } }
            }
        }
    }

    @Test("It moves the list and not the chat beside it", arguments: [true, false])
    func movesOnlyTheList(hasList: Bool) async throws {
        let anchor = WindowAnchor()
        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 1000, height: 700)
        window.rootViewController = UIHostingController(rootView: Panes(anchor: anchor, hasList: hasList))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        var found: [UICollectionView] = []
        for _ in 0..<60 where found.count < (hasList ? 2 : 1) || anchor.pane == nil {
            try await Task.sleep(for: .milliseconds(50))
            found = collections(in: window)
        }
        try #require(found.count == (hasList ? 2 : 1))
        for view in found { view.setContentOffset(CGPoint(x: 0, y: 500), animated: false) }

        try #require(anchor.pane != nil)
        scrollVisibleListToTop(in: anchor.pane, animated: false)

        for view in found {
            let isList = view.convert(CGPoint.zero, to: nil).x < 300
            #expect(view.contentOffset.y == (isList ? -view.adjustedContentInset.top : 500))
        }
    }

    private func collections(in view: UIView) -> [UICollectionView] {
        if let collection = view as? UICollectionView { return [collection] }
        return view.subviews.flatMap(collections(in:))
    }
}
