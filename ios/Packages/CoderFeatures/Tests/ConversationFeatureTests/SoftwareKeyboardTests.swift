import CoreGraphics
@testable import ConversationFeature
import Testing

/// Which keyboard frames hide the keyboard on a transcript tap or a send.
@Suite struct SoftwareKeyboardTests {
    @Test func anIPhoneKeyboardIsSoftware() {
        let screen = CGRect(x: 0, y: 0, width: 390, height: 844)
        #expect(SoftwareKeyboard.isSoftware(frame: CGRect(x: 0, y: 508, width: 390, height: 336), screenBounds: screen))
    }

    @Test func theIPadShortcutsBarIsNot() {
        let screen = CGRect(x: 0, y: 0, width: 1032, height: 1376)
        #expect(!SoftwareKeyboard.isSoftware(frame: CGRect(x: 0, y: 1307, width: 1032, height: 69), screenBounds: screen))
    }

    @Test func aKeyboardBelowTheScreenIsNot() {
        let screen = CGRect(x: 0, y: 0, width: 390, height: 844)
        #expect(!SoftwareKeyboard.isSoftware(frame: CGRect(x: 0, y: 844, width: 390, height: 336), screenBounds: screen))
    }
}
