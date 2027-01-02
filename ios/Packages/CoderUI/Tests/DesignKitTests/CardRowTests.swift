@testable import DesignKit
import SwiftUI
import Testing

@Suite("Rows of an outlined card")
struct CardRowTests {
    @Test(arguments: [CardPosition.only, .first, .middle, .last])
    func aSelectedRowIsFilledEverywhere(position: CardPosition) {
        let rect = CGRect(x: 0, y: 0, width: 300, height: 60)
        let area = CardEdge(position: position, isArea: true).path(in: rect)
        for point in [CGPoint(x: 150, y: 30), CGPoint(x: 2, y: 30), CGPoint(x: 298, y: 30), CGPoint(x: 150, y: 2), CGPoint(x: 150, y: 58)] {
            #expect(area.contains(point), "\(point)")
        }
    }
}
