import SwiftUI

public struct CoderFigurePose: Equatable, Sendable {
    var pose: CGFloat = 1
    var press: CGFloat = 0
    var look: CGFloat = 0
    var rise: CGFloat = 0
    var open: CGFloat = 1

    var side: [CGPoint] { points(Self.sideCorners, rise: rise) }
    var front: [CGPoint] { points(Self.frontCorners, rise: rise) }
    var leftEye: [CGPoint] { eye(Self.leftEyeCorners) }
    var rightEye: [CGPoint] { eye(Self.rightEyeCorners) }

    private func points(_ corners: [Corner], rise: CGFloat = 0) -> [CGPoint] {
        corners.enumerated().map { index, corner in
            let x = lerp(corner.a.x * 0.10762 + 56.85, corner.b.x * 0.1 + 17, pose)
            let y = lerp(corner.a.y * 0.10762 + 14, corner.b.y * 0.1 + 17.05, pose) + 7 * press * clamp(pose / 0.6) - (index < 2 ? 8 * rise : 0)
            return CGPoint(x: x, y: y)
        }
    }

    private func eye(_ corners: [Corner]) -> [CGPoint] {
        let dx = 3.5 * look, dy = -0.134 * dx
        let points = points(corners).map { CGPoint(x: $0.x + dx, y: $0.y + dy - 8 * rise) }
        let amount = (1 - open) / 2
        let (topLeft, topRight, bottomRight, bottomLeft) = (points[0], points[1], points[2], points[3])
        return [lerp(topLeft, bottomLeft, amount), lerp(topRight, bottomRight, amount), lerp(bottomRight, topRight, amount), lerp(bottomLeft, topLeft, amount)]
    }
}

private typealias Corner = (a: CGPoint, b: CGPoint)
private func clamp(_ value: CGFloat) -> CGFloat { min(1, max(0, value)) }
private func lerp(_ start: CGFloat, _ stop: CGFloat, _ fraction: CGFloat) -> CGFloat { start + (stop - start) * fraction }
private func lerp(_ start: CGPoint, _ stop: CGPoint, _ fraction: CGFloat) -> CGPoint { CGPoint(x: lerp(start.x, stop.x, fraction), y: lerp(start.y, stop.y, fraction)) }
private func path(_ points: [CGPoint]) -> Path {
    Path { path in
        path.move(to: points[0])
        for point in points.dropFirst() { path.addLine(to: point) }
        path.closeSubpath()
    }
}

extension CoderFigurePose {
    private static let sideCorners: [Corner] = [
        (CGPoint(x: 6, y: 13.57), CGPoint(x: 2.64, y: 68.76)), (CGPoint(x: 34, y: 6), CGPoint(x: 42.24, y: 43.39)),
        (CGPoint(x: 34, y: 217), CGPoint(x: 115.81, y: 592.49)), (CGPoint(x: 6, y: 212), CGPoint(x: 73.57, y: 598.14)),
    ]
    private static let frontCorners: [Corner] = [
        (CGPoint(x: 34, y: 6), CGPoint(x: 42.24, y: 43.39)), (CGPoint(x: 164, y: 6), CGPoint(x: 366.07, y: 0)),
        (CGPoint(x: 164, y: 217), CGPoint(x: 439.63, y: 549.1)), (CGPoint(x: 34, y: 217), CGPoint(x: 115.81, y: 592.49)),
    ]
    private static let leftEyeCorners: [Corner] = [
        (CGPoint(x: 84, y: 37), CGPoint(x: 170.4, y: 90.71)), (CGPoint(x: 103.07, y: 37), CGPoint(x: 219.68, y: 84.11)),
        (CGPoint(x: 103.07, y: 75.14), CGPoint(x: 232.89, y: 182.66)), (CGPoint(x: 84, y: 75.14), CGPoint(x: 183.61, y: 189.27)),
    ]
    private static let rightEyeCorners: [Corner] = [
        (CGPoint(x: 119.42, y: 37), CGPoint(x: 261.92, y: 78.45)), (CGPoint(x: 138.49, y: 37), CGPoint(x: 311.2, y: 71.85)),
        (CGPoint(x: 138.49, y: 75.14), CGPoint(x: 324.4, y: 170.4)), (CGPoint(x: 119.42, y: 75.14), CGPoint(x: 275.12, y: 177)),
    ]
}

public struct CoderFigure: View, Animatable {
    var pose: CoderFigurePose
    private let hasGlow: Bool

    public init(pose: CoderFigurePose, hasGlow: Bool = true) {
        self.pose = pose
        self.hasGlow = hasGlow
    }

    nonisolated public var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>>>> {
        get { .init(pose.pose, .init(pose.press, .init(pose.look, .init(pose.rise, pose.open)))) }
        set {
            pose.pose = newValue.first
            pose.press = newValue.second.first
            pose.look = newValue.second.second.first
            pose.rise = newValue.second.second.second.first
            pose.open = newValue.second.second.second.second
        }
    }

    @Environment(\.colorScheme) private var colorScheme

    public var body: some View {
        Canvas { context, _ in
            let dark = colorScheme == .dark
            let side = path(pose.side), front = path(pose.front)
            let combined = Path { path in
                path.addPath(side)
                path.addPath(front)
            }
            let fillAlpha = clamp((pose.pose - 0.02) / 0.22)
            let outlineAlpha = 1 - clamp((pose.pose - 0.2) / 0.5)
            let glow = hasGlow ? clamp((pose.pose - 0.55) / 0.45) : 0
            let glowColor = dark ? Color.white : Color.black
            if glow > 0 {
                var far = context
                far.addFilter(.blur(radius: 25))
                far.translateBy(x: -14, y: -10)
                far.fill(combined, with: .color(glowColor.opacity(glow * (dark ? 0.25 : 0.12))))
                var near = context
                near.addFilter(.blur(radius: 5))
                near.translateBy(x: -3, y: 0)
                near.fill(combined, with: .color(glowColor.opacity(glow * (dark ? 0.20 : 0.10))))
            }
            let sideColor = dark ? Color(red: 23 / 255, green: 23 / 255, blue: 23 / 255) : Color(red: 63 / 255, green: 63 / 255, blue: 70 / 255)
            context.fill(side, with: .color(sideColor.opacity(fillAlpha)))
            context.fill(front, with: .color(Color.black.opacity(fillAlpha)))
            let outline = StrokeStyle(lineWidth: 1.29, lineCap: .round, lineJoin: .round)
            context.stroke(side, with: .color(CoderColor.contentPrimary.opacity(outlineAlpha)), style: outline)
            context.stroke(front, with: .color(CoderColor.contentPrimary.opacity(outlineAlpha)), style: outline)
            let eyeColor = CoderColor.contentPrimary.mix(with: .white, by: clamp((pose.pose - 0.1) / 0.5))
            context.fill(path(pose.leftEye), with: .color(eyeColor))
            context.fill(path(pose.rightEye), with: .color(eyeColor))
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

/// The standing figure without its glow, which takes no touches.
public struct CoderFigureBody: Shape {
    public init() {}

    public func path(in rect: CGRect) -> Path {
        let pose = CoderFigurePose()
        return Path { path in
            for points in [pose.side, pose.front] { path.addLines(points); path.closeSubpath() }
        }
        .offsetBy(dx: rect.minX, dy: rect.minY)
    }
}

#Preview {
    HStack(spacing: 16) {
        CoderFigure(pose: .init()).frame(width: 90, height: 72)
        CoderFigure(pose: .init(pose: 0)).frame(width: 90, height: 72)
        CoderFigure(pose: .init(rise: 1)).frame(width: 90, height: 72)
    }
    .padding()
    .background(CoderColor.surfacePrimary)
}
