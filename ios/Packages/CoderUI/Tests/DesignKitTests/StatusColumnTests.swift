import CoreGraphics
import Testing
@testable import DesignKit

@Suite("StatusColumn")
struct StatusColumnTests {
    private let clock = CGRect(x: 867, y: 0, width: 84, height: 124)

    @Test("The opened Duo has the clock in a column at the trailing edge")
    func trailing() {
        let column = StatusColumn.resolve(windowWidth: 951, leading: 0, trailing: 84, occlusions: [clock])
        #expect(column == StatusColumn(trailing: 84, height: 124))
        #expect(column.edges(isRailOpen: true) == .trailing)
    }

    @Test("At the leading edge the rail takes the column while it is open")
    func leading() {
        let column = StatusColumn.resolve(
            windowWidth: 951, leading: 84, trailing: 0, occlusions: [clock.offsetBy(dx: -867, dy: 0)]
        )
        #expect(column == StatusColumn(leading: 84, height: 124))
        #expect(column.edges(isRailOpen: true) == .leading)
        #expect(column.edges(isRailOpen: false) == [])
    }

    @Test("A horizontal status bar, a camera beside the page and an iPad have no column")
    func none() {
        #expect(StatusColumn.resolve(
            windowWidth: 951, leading: 0, trailing: 0, occlusions: [CGRect(x: 807, y: 0, width: 144, height: 82)]
        ) == StatusColumn())
        #expect(StatusColumn.resolve(
            windowWidth: 956, leading: 62, trailing: 62, occlusions: [CGRect(x: 0, y: 150, width: 50, height: 140)]
        ) == StatusColumn())
        #expect(StatusColumn.resolve(windowWidth: 1210, leading: 0, trailing: 0, occlusions: []) == StatusColumn())
    }
}

@Suite("CardPosition")
struct CardPositionTests {
    @Test func rowsKnowTheirEdgeOfTheCard() {
        #expect(CardPosition.positions(of: ["a"]) == ["a": .only])
        #expect(CardPosition.positions(of: ["a", "b", "c"]) == ["a": .first, "b": .middle, "c": .last])
    }
}
