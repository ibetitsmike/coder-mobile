import CoderModels
import SwiftUI
import UIKit

extension EnvironmentValues {
    /// The server has not confirmed the statuses on screen, so none may look live (DECISIONS.md P82).
    @Entry public var isStatusStale = false
    /// The server cannot be reached, so nothing can be sent (DECISIONS.md P82).
    @Entry public var isOffline = false
}

/// Display treatment of a `ChatStatus` (docs/09 Chat status, docs/06 section 3.2,
/// `site/src/pages/AgentsPage/components/ChatsSidebar/tree/statusConfig.ts:20-55`).
public struct ChatStatusAppearance: Equatable, Sendable {
    public enum Glyph: Equatable, Sendable {
        case spinner
        case checkmark
        case pause
        case agents
        case triangle
    }

    public var label: String
    public var glyph: Glyph
    public var color: Color

    /// An unknown status falls back to the `waiting` row, as the web does.
    public init(_ status: ChatStatus) {
        switch status {
        case .running:
            self.init(label: DK.string("chat.status.running"), glyph: .spinner, color: CoderColor.contentLink)
        case .interrupting:
            self.init(label: DK.string("chat.status.interrupting"), glyph: .pause, color: CoderColor.warning)
        case .requiresAction:
            self.init(label: DK.string("chat.status.requires_action"), glyph: .agents, color: CoderColor.contentPrimary)
        case .error:
            self.init(label: DK.string("chat.status.error"), glyph: .triangle, color: CoderColor.destructive)
        case .paused:
            self.init(label: DK.string("chat.status.paused"), glyph: .pause, color: CoderColor.warning)
        case .waiting, .unknown:
            self.init(label: DK.string("chat.status.waiting"), glyph: .checkmark, color: CoderColor.contentSecondary)
        }
    }

    init(label: String, glyph: Glyph, color: Color) {
        self.label = label
        self.glyph = glyph
        self.color = color
    }
}

/// The leading glyph of a chat row. Its accessibility label is the status label.
public struct ChatStatusGlyph: View {
    private let appearance: ChatStatusAppearance
    private let size: CGFloat
    private let isInList: Bool
    @Environment(\.isStatusStale) private var isStatusStale

    /// The rows of the lists have a gray spinner, a pause in outlines and the figure in amber (DECISIONS O19).
    public init(_ status: ChatStatus, size: CGFloat = 20, isInList: Bool = false) {
        appearance = ChatStatusAppearance(status)
        self.size = size
        self.isInList = isInList
    }

    public var body: some View {
        let staleSpinner = isStatusStale && appearance.glyph == .spinner
        let displayedAppearance = staleSpinner ? ChatStatusAppearance(.waiting) : appearance
        return Group {
            switch displayedAppearance.glyph {
            case .spinner: WorkingSpinner(color: isInList ? CoderColor.contentSecondary : displayedAppearance.color, size: size)
            case .checkmark: symbol("checkmark", color: displayedAppearance.color)
            case .pause where isInList: PauseGlyph(size: size).foregroundStyle(displayedAppearance.color)
            case .pause: symbol("pause", color: displayedAppearance.color)
            case .agents:
                Image("coder.agents", bundle: .main).resizable().scaledToFit()
                    .foregroundStyle(isInList ? CoderColor.warning : displayedAppearance.color).frame(width: size * 0.9, height: size * 0.9)
            case .triangle: symbol("exclamationmark.triangle", color: displayedAppearance.color)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement()
        .accessibilityLabel(staleSpinner ? DK.string("chat.status.wasWorking") : Self.label(displayedAppearance))
    }

    /// What screen readers say for the glyph.
    public static func label(_ status: ChatStatus) -> String { label(ChatStatusAppearance(status)) }

    private static func label(_ appearance: ChatStatusAppearance) -> String {
        appearance.glyph == .agents ? DK.string("chat.status.needsYou") : appearance.label
    }

    private func symbol(_ name: String, color: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: size * 0.8, weight: .regular))
            .foregroundStyle(color)
    }
}

/// Lucide's pause, two rounded outlines.
public struct PauseGlyph: View {
    let size: CGFloat

    public init(size: CGFloat = 20) {
        self.size = size
    }

    public var body: some View {
        Path { path in
            for x in [5.0, 14.0] {
                path.addRoundedRect(in: CGRect(x: x, y: 3, width: 5, height: 18), cornerSize: CGSize(width: 1, height: 1))
            }
        }
        .applying(CGAffineTransform(scaleX: size / 24, y: size / 24))
        .stroke(lineWidth: size * 2 / 24)
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

public struct NeedsYouBadge: View {
    public static var label: String { DK.string("chat.status.needsYou") }

    public init() {}

    public var body: some View {
        Text(verbatim: Self.label)
            .coderTextStyle(.caption)
            .foregroundStyle(CoderColor.warning)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(CoderColor.surfaceOrange))
            .lineLimit(1).fixedSize()
            // The status glyph says it.
            .accessibilityHidden(true)
    }
}

public struct OpenQuestionGlyph: View {
    public init() {}
    public var body: some View {
        Image(systemName: "questionmark.bubble")
            .font(.system(size: 13))
            .foregroundStyle(CoderColor.contentSecondary)
            .accessibilityLabel(DK.string("chat.status.asks"))
    }
}

/// The working indicator: the web's Loader2 glyph, a 288 degree arc with a
/// round cap, turning once a second in the status color (`animate-spin`,
/// 1 s linear). With Reduce Motion it stays still (docs/09, Motion).
public struct WorkingSpinner: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let color: Color
    let size: CGFloat

    public init(color: Color = CoderColor.contentLink, size: CGFloat = 20) {
        self.color = color
        self.size = size
    }

    public var body: some View {
        if reduceMotion {
            arc
        } else {
            SpinningArc(color: color)
                .frame(width: size, height: size)
        }
    }

    // Lucide draws Loader2 on a 24 pt grid: radius 9, stroke 2.
    private var arc: some View {
        Circle()
            .trim(from: 0, to: 0.8)
            .stroke(color, style: StrokeStyle(lineWidth: size * 2 / 24, lineCap: .round))
            .padding(size * 3 / 24)
            .frame(width: size, height: size)
    }
}

/// The turning arc as a Core Animation rotation: the render server runs it,
/// so main thread stalls do not stop it. A repeating SwiftUI rotation started
/// on each appearance kept the earlier repeat running beside the new one, so
/// after a pop or a scroll back the arc sped up or lurched once a second.
private struct SpinningArc: UIViewRepresentable {
    let color: Color

    func makeUIView(context: Context) -> SpinnerArcView {
        SpinnerArcView()
    }

    func updateUIView(_ view: SpinnerArcView, context: Context) {
        view.strokeColor = color.resolve(in: context.environment).cgColor
    }
}

/// Every spinner turns in phase with the media clock, so rows that appear,
/// reappear or re-render join the others instead of starting over, and adding
/// the animation again never shows a jump.
final class SpinnerArcView: UIView {
    static let animationKey = "spin"
    nonisolated static let period: CFTimeInterval = 1

    /// The last whole turn at or before `mediaTime`.
    nonisolated static func phaseStart(mediaTime: CFTimeInterval) -> CFTimeInterval {
        (mediaTime / period).rounded(.down) * period
    }

    let arc = CAShapeLayer()

    var strokeColor: CGColor? {
        get { arc.strokeColor }
        set { arc.strokeColor = newValue }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        arc.fillColor = nil
        arc.lineCap = .round
        arc.strokeStart = 0
        arc.strokeEnd = 0.8
        layer.addSublayer(arc)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = min(bounds.width, bounds.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        arc.frame = bounds
        arc.lineWidth = side * 2 / 24
        let inset = side * 3 / 24
        let square = CGRect(x: (bounds.width - side) / 2, y: (bounds.height - side) / 2, width: side, height: side)
        arc.path = UIBezierPath(ovalIn: square.insetBy(dx: inset, dy: inset)).cgPath
        CATransaction.commit()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            arc.removeAnimation(forKey: Self.animationKey)
        } else {
            startSpinning()
        }
    }

    private func startSpinning() {
        guard window != nil else { return }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = 2 * Double.pi
        spin.duration = Self.period
        spin.repeatCount = .infinity
        spin.isRemovedOnCompletion = false
        spin.beginTime = arc.convertTime(Self.phaseStart(mediaTime: CACurrentMediaTime()), from: nil)
        arc.add(spin, forKey: Self.animationKey)
    }
}
