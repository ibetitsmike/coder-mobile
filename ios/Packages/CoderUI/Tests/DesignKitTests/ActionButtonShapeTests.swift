@testable import DesignKit
import SwiftUI
import Testing
import UIKit

/// Primary and secondary buttons fit their label up to xxxLarge and take
/// the full width at accessibility sizes, so a short label never wraps a
/// word a line inside a circle.
@Suite("Action button shape")
@MainActor
struct ActionButtonShapeTests {
    private func width(_ size: DynamicTypeSize, primary: Bool) -> CGFloat {
        let button = Button("Try Again") {}
        let styled = primary ? AnyView(button.primaryActionStyle(controlSize: .regular)) : AnyView(button.secondaryActionStyle(controlSize: .regular))
        let host = UIHostingController(rootView: styled.dynamicTypeSize(size))
        return host.sizeThatFits(in: CGSize(width: 320, height: 1000)).width
    }

    @Test("Fitted up to xxxLarge, full width at accessibility sizes", arguments: [true, false])
    func fullWidthAtAccessibilitySizes(primary: Bool) {
        #expect(width(.large, primary: primary) < 200)
        #expect(width(.xxxLarge, primary: primary) < 320)
        #expect(width(.accessibility1, primary: primary) == 320)
        #expect(width(.accessibility5, primary: primary) == 320)
    }
}
