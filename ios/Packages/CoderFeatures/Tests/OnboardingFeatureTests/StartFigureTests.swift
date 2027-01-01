import Foundation
@testable import OnboardingFeature
import Testing

@Suite("Start figure")
struct StartFigureTests {
    private struct Frames: Decodable {
        struct Frame: Decodable {
            var pull: Double
            var swing: Double
            var eyes: Double
            var edges: [[Double]]
        }

        var frames: [Frame]
    }

    /// `shared/fixtures/contracts/onboarding-figure.json`, for both apps.
    @Test func theLinesMatchTheSharedFrames() throws {
        var root = URL(filePath: #filePath)
        for _ in 0..<6 { root.deleteLastPathComponent() }
        let data = try Data(contentsOf: root.appending(path: "shared/fixtures/contracts/onboarding-figure.json"))
        let frames = try JSONDecoder().decode(Frames.self, from: data).frames
        #expect(frames.count == 12)
        for frame in frames {
            let edges = StartFigure.edges(pull: frame.pull, swing: frame.swing, open: frame.eyes)
            #expect(edges.count == frame.edges.count)
            for (edge, expected) in zip(edges, frame.edges) {
                let found = [edge.start.x, edge.start.y, edge.end.x, edge.end.y, edge.startOpacity, edge.endOpacity]
                #expect(zip(found, expected).allSatisfy { abs($0 - $1) <= 0.01 }, "\(frame.pull): \(found) is not \(expected)")
            }
        }
    }
}
