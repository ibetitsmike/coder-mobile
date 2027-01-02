import DesignKit
import SwiftUI

/// The start page (DECISIONS P131): the figure, the headline and the ways in.
public struct WelcomeView: View {
    let animation: StartAnimation
    /// The address form is over the page, so nothing moves below it.
    var isCovered: Bool
    /// Nil beside the address form, which is the way in there.
    var onConnect: (() -> Void)?
    /// Nil where the built-in demo is not offered.
    var onTryDemo: (() -> Void)?

    @State private var page = UUID()
    @State private var contentHeight: CGFloat = 0
    @State private var isOnScreen = false
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl

    public init(animation: StartAnimation, isCovered: Bool = false, onConnect: (() -> Void)?, onTryDemo: (() -> Void)? = nil) {
        self.animation = animation
        self.isCovered = isCovered
        self.onConnect = onConnect
        self.onTryDemo = onTryDemo
    }

    private static let logoHeight: CGFloat = 20
    private static let bottomGap: CGFloat = 8
    private static let contentWidth: CGFloat = 560

    /// Who uses VoiceOver or Switch Control does not wait for the animation.
    private var showsContent: Bool { animation.showsContent || reduceMotion || voiceOver || switchControl }

    public var body: some View {
        GeometryReader { proxy in
            let safeArea = proxy.safeAreaInsets
            ScrollView {
                ZStack(alignment: .topLeading) {
                    replayArea
                    VStack(alignment: .leading, spacing: 0) {
                        logo
                        Spacer(minLength: CoderMetrics.space40)
                        content
                    }
                    .frame(maxWidth: Self.contentWidth, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, CoderMetrics.onboardingMargin)
                    .padding(.top, CoderMetrics.space24)
                    .padding(.bottom, Self.bottomGap)
                }
                .frame(minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background {
                StartFigureView(
                    animation: animation, showsContent: showsContent, isStill: reduceMotion,
                    inset: max(0, (proxy.size.width - Self.contentWidth) / 2 - CoderMetrics.onboardingMargin),
                    contentTop: safeArea.top + proxy.size.height - Self.bottomGap - contentHeight
                )
                .ignoresSafeArea()
            }
        }
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .ignoresSafeArea(.keyboard)
        .toolbar(.hidden, for: .navigationBar)
        .onChange(of: reduceMotion, initial: true) { if reduceMotion { animation.finish() } }
        .onAppear { isOnScreen = true }
        .onDisappear {
            isOnScreen = false
            animation.setRunning(false, for: page)
        }
        .onChange(of: isOnScreen && !isCovered && scenePhase == .active && !reduceMotion, initial: true) { _, runs in
            animation.setRunning(runs, for: page)
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space40 + CoderMetrics.space8) {
            headline
            VStack(spacing: CoderMetrics.space12) {
                if let onConnect {
                    Button(action: onConnect) {
                        Text(L10n.string("welcome.connect"))
                            .font(.custom(CoderFonts.Face.uiSemibold.name, size: 22, relativeTo: .title2))
                            .multilineTextAlignment(.center)
                    }
                    .buttonStyle(StartButtonStyle(isPrimary: true))
                    .rises(showsContent, from: hiddenOffset, index: 3, reduceMotion: reduceMotion)
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: CoderMetrics.space12) { secondaryActions }
                    VStack(spacing: CoderMetrics.space12) { secondaryActions }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        .allowsHitTesting(showsContent)
        .accessibilityHidden(!showsContent)
    }

    /// The demo's 380, or more where large text makes the content taller.
    private var hiddenOffset: CGFloat { max(380, contentHeight + 60) }

    private var logo: some View {
        CoderWordmark()
            .frame(height: Self.logoHeight)
            .rises(showsContent, from: Self.logoHeight * 1.1, index: 6, reduceMotion: reduceMotion)
            .clipped()
            .allowsHitTesting(false)
    }

    private var headline: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(0..<3) { line in
                Text(L10n.string("welcome.headline.\(line + 1)"))
                    .font(.custom(CoderFonts.Face.uiMedium.name, size: 40, relativeTo: .largeTitle))
                    .foregroundStyle(CoderColor.contentPrimary)
                    .frame(minHeight: 48)
                    .rises(showsContent, from: hiddenOffset, index: Double(line), reduceMotion: reduceMotion)
            }
        }
        // One size more and "autonomous" no longer fits on a line.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder
    private var secondaryActions: some View {
        if let onTryDemo {
            Button(action: onTryDemo) { secondaryLabel("welcome.try_demo") }
                .buttonStyle(StartButtonStyle(isPrimary: false))
                .rises(showsContent, from: hiddenOffset, index: 4, reduceMotion: reduceMotion)
        }
        Button { openURL(URL(string: "https://coder.com/docs")!) } label: {
            HStack(spacing: CoderMetrics.space8) {
                secondaryLabel("welcome.about")
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 16))
                    .foregroundStyle(CoderColor.contentSecondary)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(StartButtonStyle(isPrimary: false))
        .accessibilityAddTraits(.isLink)
        .rises(showsContent, from: hiddenOffset, index: 5, reduceMotion: reduceMotion)
    }

    private func secondaryLabel(_ key: String) -> some View {
        Text(L10n.string(key))
            .font(.custom(CoderFonts.Face.uiMedium.name, size: 18, relativeTo: .body))
            .fixedSize()
    }

    @ViewBuilder
    private var replayArea: some View {
        if !reduceMotion {
            // Not a button, which a swipe that ends on it would set off.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: animation.skipOrReplay)
                .accessibilityElement()
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { animation.skipOrReplay() }
                .accessibilityLabel(L10n.string(animation.isResting ? "welcome.animation.replay" : "welcome.animation.skip"))
            .accessibilitySortPriority(-1)
        }
    }
}

/// The figure in one canvas, and the fade over its lower lines.
private struct StartFigureView: View {
    let animation: StartAnimation
    let showsContent: Bool
    let isStill: Bool
    /// Keeps the figure above the headline where the content is centered.
    let inset: CGFloat
    /// The headline's top, from the top of the screen.
    let contentTop: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let rise: CGFloat = 64
    private static let fadeHeight: CGFloat = 268
    /// What has to fit above the headline for the eyes to show.
    private static let figureHeight: CGFloat = 350

    var body: some View {
        GeometryReader { proxy in
            // As large as on a phone in a wide window, smaller where the headline is high up.
            let scale = min(proxy.size.width / StartFigure.view.width, 1.1, max(contentTop, 0) / Self.figureHeight)
            let color = CoderColor.surfacePrimary
            TimelineView(.animation(minimumInterval: interval, paused: isStill || !animation.isRunning)) { context in
                let pose = isStill ? StartAnimation.Pose() : animation.pose(at: context.date)
                Canvas { canvas, _ in Self.draw(pose, scale: scale, inset: inset, in: canvas) }
            }
            // Room for the lines that rise from above the edge.
            .padding(.top, -Self.rise)
            .rises(showsContent, from: Self.rise, index: 1.5, reduceMotion: reduceMotion)
            .overlay(alignment: .top) {
                VStack(spacing: 0) {
                    LinearGradient(colors: [color.opacity(0), color], startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.fadeHeight * scale)
                    color
                }
                .padding(.top, max(0, contentTop - Self.fadeHeight * scale))
                .rises(showsContent, from: 600, index: 0, reduceMotion: reduceMotion)
            }
            // Without room above the headline the figure is the first to go.
            .opacity(scale < 0.6 ? 0 : 1)
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The swing is slow enough for few frames. They are what the page costs at rest.
    private var interval: TimeInterval? { animation.isResting && !animation.isBlinking ? 1.0 / 12 : nil }

    private static func draw(_ pose: StartAnimation.Pose, scale: CGFloat, inset: CGFloat, in canvas: GraphicsContext) {
        for edge in StartFigure.edges(pull: pose.pull, swing: pose.swing, open: pose.open) {
            let start = CGPoint(x: edge.start.x * scale + inset, y: edge.start.y * scale + rise)
            let end = CGPoint(x: edge.end.x * scale + inset, y: edge.end.y * scale + rise)
            var line = Path()
            line.move(to: start)
            line.addLine(to: end)
            let colors = [edge.startOpacity, edge.endOpacity].map { CoderColor.contentPrimary.opacity($0 * pose.opacity) }
            canvas.stroke(
                line, with: .linearGradient(Gradient(colors: colors), startPoint: start, endPoint: end),
                style: StrokeStyle(lineWidth: 1, lineCap: .round, lineJoin: .round)
            )
        }
    }
}

/// The demo's buttons of the start page and the address form.
struct StartButtonStyle: ButtonStyle {
    let isPrimary: Bool
    /// A button that loads is disabled, so a second tap does nothing, but looks active.
    var isLoading = false
    @Environment(\.isEnabled) private var isEnabled

    private var looksEnabled: Bool { isEnabled || isLoading }

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: isPrimary ? 10 : 6, style: .continuous)
        configuration.label
            // `ActionLabel` takes the color of its spinner from this.
            .environment(\.isEnabled, looksEnabled)
            .foregroundStyle(!looksEnabled ? CoderColor.contentDisabled : isPrimary ? CoderColor.contentInvert : CoderColor.contentPrimary)
            .padding(.horizontal, CoderMetrics.space12)
            .padding(.vertical, CoderMetrics.space8)
            .frame(maxWidth: .infinity, minHeight: isPrimary ? 60 : 48)
            .background(fill(configuration.isPressed), in: shape)
            .overlay {
                if !isPrimary || !looksEnabled {
                    shape.strokeBorder(looksEnabled ? CoderColor.borderSecondary : CoderColor.border, lineWidth: 1)
                }
            }
            .opacity(isPrimary && configuration.isPressed ? 0.85 : 1)
            .contentShape(shape)
    }

    private func fill(_ isPressed: Bool) -> Color {
        if isPrimary { return looksEnabled ? CoderColor.surfaceInvertPrimary : .clear }
        return isPressed ? CoderColor.surfaceTertiary : CoderColor.surfacePrimary
    }
}

private extension View {
    /// Comes up to its place one after the other, and leaves at once.
    func rises(_ isShown: Bool, from offset: CGFloat, index: Double, reduceMotion: Bool) -> some View {
        let animation: Animation = isShown
            ? .timingCurve(0.22, 1, 0.36, 1, duration: 1).delay(0.11 * index)
            : .easeIn(duration: 0.25)
        return self.offset(y: isShown ? 0 : offset).animation(reduceMotion ? nil : animation, value: isShown)
    }
}
