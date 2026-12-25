import QuartzCore
import SwiftUI
import UIKit

/// The web's `Shimmer` (`ChatElements/Shimmer.tsx:18-60`): a band of the
/// page color sweeps left to right across secondary text, once every 2 s.
public enum ShimmerBand {
    nonisolated static let period: CFTimeInterval = 2
    /// The band's width as a fraction of the text's: the web's spread of
    /// 2 px a character on each side is about 0.3 of a 13 px label.
    nonisolated static let widthFraction: CGFloat = 0.6

    /// The band's center at the start and the end of a sweep: a quarter of
    /// the text before it and a quarter after it (the web's 250% wide
    /// background moving from 100% to 0%).
    nonisolated static func centers(width: CGFloat) -> (from: CGFloat, to: CGFloat) {
        (-0.25 * width, 1.25 * width)
    }

    /// The last sweep start at or before `mediaTime`, so every band on
    /// screen is in phase, as the working spinners are.
    nonisolated static func phaseStart(mediaTime: CFTimeInterval) -> CFTimeInterval {
        (mediaTime / period).rounded(.down) * period
    }

    #if DEBUG
    /// `-CoderShimmerHold YES` holds the band in the middle for screenshots,
    /// as the web does for its captures (`Shimmer.tsx:27-37`).
    static let isHeld = UserDefaults.standard.bool(forKey: "CoderShimmerHold")
    #endif
}

public extension View {
    /// Secondary text with the moving band while `active`; plain secondary
    /// text otherwise and under Reduce Motion (DECISIONS P32).
    func shimmer(_ active: Bool) -> some View {
        modifier(ShimmerModifier(active: active))
    }
}

private struct ShimmerModifier: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .foregroundStyle(CoderColor.contentSecondary)
            .overlay {
                // No transition, so a tool that finishes drops its band at once.
                if active, !reduceMotion {
                    ShimmerBandRepresentable()
                        .mask { content }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.identity)
                }
            }
    }
}

private struct ShimmerBandRepresentable: UIViewRepresentable {
    func makeUIView(context: Context) -> ShimmerBandView { ShimmerBandView() }
    func updateUIView(_ view: ShimmerBandView, context: Context) {}
}

/// The band as a Core Animation move: the render server runs it, so the
/// app does no work a frame (a SwiftUI timeline redrew every label 60 times
/// a second, about 18% of a core for eight cards).
final class ShimmerBandView: UIView {
    static let animationKey = "sweep"
    let band = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        updateColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: Self, _) in view.updateColors() }
        band.startPoint = CGPoint(x: 0, y: 0.5)
        band.endPoint = CGPoint(x: 1, y: 0.5)
        layer.addSublayer(band)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    private func updateColors() {
        let color = UIColor(CoderColor.surfacePrimary).resolvedColor(with: traitCollection)
        band.colors = [color.withAlphaComponent(0).cgColor, color.cgColor, color.withAlphaComponent(0).cgColor]
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        band.bounds = CGRect(x: 0, y: 0, width: bounds.width * ShimmerBand.widthFraction, height: bounds.height)
        band.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
        startSweeping()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            band.removeAnimation(forKey: Self.animationKey)
        } else {
            startSweeping()
        }
    }

    private func startSweeping() {
        guard window != nil, bounds.width > 0 else { return }
        #if DEBUG
        if ShimmerBand.isHeld { return }
        #endif
        let centers = ShimmerBand.centers(width: bounds.width)
        let sweep = CABasicAnimation(keyPath: "position.x")
        sweep.fromValue = centers.from
        sweep.toValue = centers.to
        sweep.duration = ShimmerBand.period
        sweep.repeatCount = .infinity
        sweep.isRemovedOnCompletion = false
        sweep.beginTime = band.convertTime(ShimmerBand.phaseStart(mediaTime: CACurrentMediaTime()), from: nil)
        band.add(sweep, forKey: Self.animationKey)
    }
}
