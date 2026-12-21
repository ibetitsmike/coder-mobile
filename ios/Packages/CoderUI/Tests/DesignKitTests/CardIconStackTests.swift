@testable import DesignKit
import SwiftUI
import Testing
import UIKit

/// A card's mark sits beside its text, and above it at accessibility sizes
/// so the text gets the card's full width.
@Suite("Card icon stack")
@MainActor
struct CardIconStackTests {
    private func size(_ size: DynamicTypeSize) -> CGSize {
        let stack = CardIconStack(spacing: 8) {
            Color.clear.frame(width: 40, height: 40)
        } content: {
            Color.clear.frame(width: 100, height: 20)
        }
        return UIHostingController(rootView: stack.dynamicTypeSize(size)).sizeThatFits(in: CGSize(width: 400, height: 400))
    }

    @Test("Beside the text up to xxxLarge, above it at accessibility sizes")
    func stacksAtAccessibilitySizes() {
        #expect(size(.large) == CGSize(width: 148, height: 40))
        #expect(size(.xxxLarge) == CGSize(width: 148, height: 40))
        #expect(size(.accessibility1) == CGSize(width: 100, height: 68))
        #expect(size(.accessibility5) == CGSize(width: 100, height: 68))
    }
}
