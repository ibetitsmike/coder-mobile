import CoreGraphics
@testable import ProjectsFeature
import Testing

struct ProjectPageColumnsTests {
    /// Beside the list: the opened Duo, the 11 inch iPad in portrait and in landscape.
    @Test(arguments: [(419, false), (338, false), (611, false), (612, true), (690, true)] as [(CGFloat, Bool)])
    func thePagesOwnWidthDecides(width: CGFloat, fits: Bool) {
        #expect(ProjectPageView.fitsTwoColumns(width, narrowest: 280) == fits)
    }

    @Test func largerTextNeedsWiderColumns() {
        #expect(!ProjectPageView.fitsTwoColumns(690, narrowest: 280 * 23 / 17))
    }
}
