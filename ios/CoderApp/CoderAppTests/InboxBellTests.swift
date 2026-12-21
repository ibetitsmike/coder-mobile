import DesignKit
import SwiftUI
import Testing
import UIKit
@testable import CoderApp

/// The regular top bar's bell keeps the bar's one control size with any
/// badge, at the default and a large text size.
@MainActor
@Suite struct InboxBellTests {
    private func size(_ count: Int, _ category: ContentSizeCategory) -> CGSize {
        let host = UIHostingController(rootView: InboxBellButton(count: count) {}.environment(\.sizeCategory, category))
        return host.sizeThatFits(in: CGSize(width: 400, height: 400))
    }

    @Test(arguments: [ContentSizeCategory.large, .extraExtraExtraLarge])
    func badgeKeepsTheControlSize(category: ContentSizeCategory) {
        let side = CoderMetrics.topBarControl
        for count in [0, 3, 120] {
            #expect(size(count, category) == CGSize(width: side, height: side), "\(count) unread")
        }
    }
}
