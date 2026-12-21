import CoreGraphics
import Testing
@testable import DesignKit

@Suite("InlineStatusBar")
struct InlineStatusBarTests {
    @Test("A status bar in the trailing corner of a tall top inset puts the bar inline")
    func openedDuo() {
        let inline = InlineStatusBar.resolve(
            windowWidth: 951,
            safeAreaTop: 82,
            occlusions: [CGRect(x: 867, y: 0, width: 84, height: 124)]
        )
        #expect(inline == InlineStatusBar(height: 82, trailingInset: 84))
    }

    @Test("A status bar strip too short for the bar keeps the bar below it")
    func shortInset() {
        let inline = InlineStatusBar.resolve(
            windowWidth: 1024,
            safeAreaTop: 24,
            occlusions: [CGRect(x: 940, y: 0, width: 84, height: 24)]
        )
        #expect(inline == nil)
    }

    @Test("Without a trailing corner region the bar keeps its own row")
    func noTrailingRegion() {
        #expect(InlineStatusBar.resolve(windowWidth: 951, safeAreaTop: 82, occlusions: []) == nil)
        let leading = CGRect(x: 0, y: 0, width: 84, height: 124)
        #expect(InlineStatusBar.resolve(windowWidth: 951, safeAreaTop: 82, occlusions: [leading]) == nil)
        let fullWidth = CGRect(x: 0, y: 0, width: 951, height: 82)
        #expect(InlineStatusBar.resolve(windowWidth: 951, safeAreaTop: 82, occlusions: [fullWidth]) == nil)
    }
}
