import SwiftUI
import Testing
import UIKit
@testable import CoderApp

@MainActor
@Suite("Window anchor", .serialized)
struct WindowAnchorTests {
    @Test func onlyTheWindowWithTheFieldIsEditing() async throws {
        let scene = try #require(UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first)
        let anchors = [WindowAnchor(), WindowAnchor()]
        let windows = anchors.map { anchor in
            let window = UIWindow(windowScene: scene)
            window.rootViewController = UIHostingController(rootView: Color.clear.background { WindowAnchorView(anchor: anchor) })
            window.makeKeyAndVisible()
            return window
        }
        defer { windows.forEach { $0.isHidden = true } }
        for _ in 0..<50 where anchors.contains(where: { $0.window == nil }) { try await Task.sleep(for: .milliseconds(20)) }
        #expect(anchors.map(\.window) == windows)
        let field = UITextField()
        windows[1].rootViewController?.view.addSubview(field)
        #expect(field.becomeFirstResponder())
        #expect(!anchors[0].isEditing)
        #expect(anchors[1].isEditing)
        field.resignFirstResponder()
        #expect(!anchors[1].isEditing)
    }
}
