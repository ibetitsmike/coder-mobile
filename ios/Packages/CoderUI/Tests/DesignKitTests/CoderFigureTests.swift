@testable import DesignKit
import SwiftUI
import Testing

@Suite
@MainActor
struct CoderFigureTests {
    private func expectPoints(_ actual: [CGPoint], _ expected: [CGPoint]) {
        #expect(actual.count == expected.count)
        for (a, e) in zip(actual, expected) { #expect(abs(a.x - e.x) <= 0.01 && abs(a.y - e.y) <= 0.01) }
    }

    @Test func standingCorners() {
        expectPoints(CoderFigurePose().front, [CGPoint(x: 21.224, y: 21.389), CGPoint(x: 53.607, y: 17.05), CGPoint(x: 60.963, y: 71.96), CGPoint(x: 28.581, y: 76.299)])
    }

    @Test func lyingCorners() {
        expectPoints(CoderFigurePose(pose: 0).side, [CGPoint(x: 57.49572, y: 15.4604034), CGPoint(x: 60.50908, y: 14.64572), CGPoint(x: 60.50908, y: 37.35354), CGPoint(x: 57.49572, y: 36.81544)])
    }

    @Test func closedEyesAreFlat() {
        let open = CoderFigurePose().leftEye, closed = CoderFigurePose(open: 0.08).leftEye
        let height = { (p: [CGPoint]) in p[3].y - p[0].y }, middle = { (p: [CGPoint]) in CGPoint(x: (p[0].x + p[3].x) / 2, y: (p[0].y + p[3].y) / 2) }
        #expect(abs(height(open) - 9.856) <= 0.01 && abs(height(closed) - 0.78848) <= 0.01)
        #expect(abs(height(closed) - height(open) * 0.08) <= 0.01)
        for p in [open, closed] { let m = middle(p); #expect(abs(m.x - 34.7005) <= 0.01 && abs(m.y - 31.049) <= 0.01) }
    }

    @Test func aRiseLiftsTheHeadNotTheFeet() {
        let risen = CoderFigurePose(rise: 1)
        expectPoints(risen.front, [CGPoint(x: 21.224, y: 13.389), CGPoint(x: 53.607, y: 9.05), CGPoint(x: 60.963, y: 71.96), CGPoint(x: 28.581, y: 76.299)])
        expectPoints(risen.leftEye, [CGPoint(x: 34.04, y: 18.121), CGPoint(x: 38.968, y: 17.461), CGPoint(x: 40.289, y: 27.316), CGPoint(x: 35.361, y: 27.977)])
        expectPoints(risen.rightEye, [CGPoint(x: 43.192, y: 16.895), CGPoint(x: 48.12, y: 16.235), CGPoint(x: 49.44, y: 26.09), CGPoint(x: 44.512, y: 26.75)])
    }

    @Test func lookMovesOnlyTheEyes() {
        let rest = CoderFigurePose(), looked = CoderFigurePose(look: 1)
        #expect(looked.front == rest.front && looked.side == rest.side)
        expectPoints(looked.leftEye, [CGPoint(x: 37.54, y: 25.652), CGPoint(x: 42.468, y: 24.992), CGPoint(x: 43.789, y: 34.847), CGPoint(x: 38.861, y: 35.508)])
        expectPoints(looked.rightEye, [CGPoint(x: 46.692, y: 24.426), CGPoint(x: 51.62, y: 23.766), CGPoint(x: 52.94, y: 33.621), CGPoint(x: 48.012, y: 34.281)])
    }

    @Test func animatableDataGoesAroundAllValues() {
        let first = CoderFigure(pose: .init(pose: -0.12, press: 0.4, look: -0.8, rise: 0.6, open: 0.45)); var second = CoderFigure(pose: CoderFigurePose())
        second.animatableData = first.animatableData
        #expect(second.pose == first.pose)
    }
}
