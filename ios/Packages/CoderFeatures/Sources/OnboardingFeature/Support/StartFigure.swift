import CoreGraphics
import Foundation

/// The figure on the start page as 20 lines. A port of the product owner's demo of
/// 2027-01-01, checked against `shared/fixtures/contracts/onboarding-figure.json`.
enum StartFigure {
    struct Edge: Equatable {
        var start: CGPoint
        var end: CGPoint
        var startOpacity: Double
        var endOpacity: Double
    }

    /// The view that the coordinates belong to.
    static let view = CGSize(width: 412, height: 915)

    private typealias Point = SIMD2<Double>
    private typealias Projected = SIMD3<Double>

    private static let body: [Point] = [[42.24, 43.39], [366.07, 0], [461.7, 713.83], [137.88, 757.22]]
    private static let eyes: [[Point]] = [
        [[170.4, 90.71], [219.68, 84.11], [232.89, 182.66], [183.61, 189.27]],
        [[261.92, 78.45], [311.2, 71.85], [324.4, 170.4], [275.12, 177]],
    ]
    private static let bodyHeight = 720.21
    private static let depth = 37.24
    private static let scale = 0.76
    /// Where the body's first corner is at the end and at the start.
    private static let origin: Point = [54, 173]
    private static let nearOrigin: Point = [190, 308]
    private static let nearDistance = 0.02
    private static let yaw = -0.8
    private static let pitch = 0.95
    private static let vanishing: Point = [-1061, 750]
    private static let distance = 1000.0
    private static let across: Point = [0.99114, -0.1328]
    private static let down: Point = [0.1328, 0.99114]
    private static let front = 0.38
    private static let back = 0.12

    /// - Parameters:
    ///   - pull: 0 to 1, pulls the camera back.
    ///   - swing: -1 to 1, the slow movement at rest.
    ///   - open: 1 for open eyes, 0.06 for closed ones.
    static func edges(pull: Double, swing: Double, open: Double) -> [Edge] {
        let project = camera(pull: pull, swing: swing)
        let near = body.map { project($0, 0) }
        let far = body.map { project($0, depth) }
        let showsNear = area(near) > 0
        let showsFar = area(far) < 0
        let showsSide = (0..<4).map { area([near[($0 + 1) % 4], near[$0], far[$0], far[($0 + 1) % 4]]) > 0 }

        func edge(_ a: Projected, _ b: Projected, _ opacity: Double) -> Edge {
            Edge(
                start: CGPoint(x: a.x, y: a.y), end: CGPoint(x: b.x, y: b.y),
                startOpacity: a.z * opacity, endOpacity: b.z * opacity
            )
        }

        var edges: [Edge] = []
        for side in 0..<4 {
            let next = (side + 1) % 4
            edges.append(edge(near[side], near[next], showsNear || showsSide[side] ? front : back))
            edges.append(edge(far[side], far[next], showsFar || showsSide[side] ? front : back))
            edges.append(edge(near[side], far[side], showsSide[side] || showsSide[(side + 3) % 4] ? front : back))
        }
        for eye in eyes {
            let corners = (0..<4).map { index in
                let corner = eye[index], opposite = eye[3 - index]
                return project((opposite + corner) / 2 + (corner - opposite) / 2 * open, 0)
            }
            for side in 0..<4 {
                edges.append(edge(corners[side], corners[(side + 1) % 4], showsNear ? front : 0))
            }
        }
        return edges
    }

    /// Maps a point of the figure to the view. The third number is its opacity.
    private static func camera(pull: Double, swing: Double) -> (Point, Double) -> Projected {
        let left = 1 - pull * pull * (3 - 2 * pull)
        let away = distance * pow(nearDistance, 1 - pull)
        let closeness = (distance / away - 1) / (1 / nearDistance - 1)
        let yaw = yaw * left, pitch = pitch * left
        let corner = body[0]
        let lean = (vanishing - corner) * (away / distance * (1 - left) * (1 + 0.1 * swing))
        let base = origin + (nearOrigin - origin) * closeness
        return { point, z in
            let offset = point - corner
            let x = (offset * across).sum()
            let y = (offset * down).sum()
            let turnedX = x * cos(yaw) + z * sin(yaw)
            let turnedZ = z * cos(yaw) - x * sin(yaw)
            let turnedY = y * cos(pitch) - turnedZ * sin(pitch)
            let size = distance / (away + y * sin(pitch) + turnedZ * cos(pitch))
            let shift = distance / away - distance / (away + z)
            let place = base + scale * ((turnedX * across + turnedY * down) * size + lean * shift)
            let opacity = size * away / distance * min(1, 1.3 * (1 - y / bodyHeight))
            return [place.x, place.y, opacity]
        }
    }

    private static func area(_ points: [Projected]) -> Double {
        points.indices.reduce(0) { sum, index in
            let next = points[(index + 1) % points.count]
            return sum + points[index].x * next.y - points[index].y * next.x
        }
    }
}
