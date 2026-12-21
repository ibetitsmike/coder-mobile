import DesignKit
import SwiftUI
import Testing
import UIKit
@testable import MarkdownKit

/// Markdown text grows with Dynamic Type once, as a body-relative font does
/// (`Font.custom(_:size:relativeTo: .body)`), at every size.
@MainActor
@Suite struct MarkdownDynamicTypeTests {
    private func width(_ view: some View, _ size: DynamicTypeSize) -> CGFloat {
        let host = UIHostingController(rootView: view.fixedSize().environment(\.dynamicTypeSize, size))
        return host.sizeThatFits(in: CGSize(width: 10_000, height: 10_000)).width
    }

    /// How much `Font.body` grows from the default size to `size`.
    private func bodyScale(_ size: DynamicTypeSize) -> CGFloat {
        func pointSize(_ category: UIContentSizeCategory) -> CGFloat {
            UIFont.preferredFont(forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: category)).pointSize
        }
        return pointSize(UIContentSizeCategory(size)) / pointSize(.large)
    }

    @Test(arguments: [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5])
    func bodyMatchesABodyRelativeFont(size: DynamicTypeSize) {
        let source = "Replaced the sleep with a trap"
        let markdown = width(MarkdownView(source, style: .assistant), size)
        let body = width(Text(source).font(CoderTextStyle.body.font(size: MarkdownStyle.assistant.size)), size)
        #expect(abs(markdown - body) <= 1, "markdown \(markdown), body \(body)")
        // Scaled once: never more than `Font.body` grows.
        #expect(markdown / width(MarkdownView(source, style: .assistant), .large) <= bodyScale(size) * 1.01)
    }
}
