import PanelFeature
import Testing

struct InspectorPlacementTests {
    @Test func windowAndDetailMustBothFitBeforeDocking() {
        let medium = InspectorPlacement(windowWidth: 1100, hostWidth: 900, preferredWidth: 560, expanded: false)
        #expect(medium.isOverlay)
        #expect(medium.width == 560)
        let wideSidebar = InspectorPlacement(windowWidth: 1200, hostWidth: 779, preferredWidth: 340, expanded: false)
        #expect(wideSidebar.isOverlay)
        let docked = InspectorPlacement(windowWidth: 1200, hostWidth: 800, preferredWidth: 560, expanded: false)
        #expect(!docked.isOverlay)
        #expect(docked.width == 320)
        let minimum = InspectorPlacement(windowWidth: 1101, hostWidth: 780, preferredWidth: 120, expanded: false)
        #expect(!minimum.isOverlay)
        #expect(minimum.width == 300)
    }

    @Test func expansionCoversOnlyTheHostAndIgnoresTheResizeLimits() {
        let wide = InspectorPlacement(windowWidth: 1366, hostWidth: 1046, preferredWidth: 560, expanded: true)
        #expect(wide.isOverlay)
        #expect(wide.width == 1046)
        let restored = InspectorPlacement(windowWidth: 1366, hostWidth: 1046, preferredWidth: 720, expanded: false)
        #expect(restored.width == 560)
        let narrow = InspectorPlacement(windowWidth: 700, hostWidth: 390, preferredWidth: 560, expanded: false)
        #expect(narrow.width == 390)
    }
}
