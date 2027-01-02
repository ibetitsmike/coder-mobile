import CoreGraphics
import PanelFeature
import Testing

struct InspectorPlacementTests {
    private func placement(_ host: CGFloat, _ preferred: CGFloat = InspectorPlacement.defaultWidth, expanded: Bool = false) -> InspectorPlacement {
        InspectorPlacement(hostWidth: host, preferredWidth: preferred, expanded: expanded)
    }

    @Test func theOpenedDuoShowsTheDesignsWidths() {
        #expect(placement(867).width == 480)
        #expect(placement(867).chatWidth == 387)
        #expect(placement(867).isResizable)
    }

    @Test func chatAndPanelKeepTheirMinimum() {
        #expect(placement(867, 700).width == 507)
        #expect(placement(867, 700).chatWidth == 360)
        #expect(placement(867, 120).width == 360)
        #expect(placement(1200, 700).width == 700)
    }

    @Test(arguments: [636, 719, 720] as [CGFloat])
    func aNarrowWindowIsHalved(host: CGFloat) {
        #expect(placement(host).width == host / 2)
        #expect(placement(host).chatWidth == host / 2)
        #expect(!placement(host).isResizable)
    }

    @Test func theChatKeepsItsWidthUnderAnExpandedPanel() {
        let expanded = placement(867, expanded: true)
        #expect(expanded.width == 867)
        #expect(expanded.chatWidth == placement(867).chatWidth)
        #expect(!expanded.isResizable)
    }
}
