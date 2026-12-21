import DesignKit
import SwiftUI
import UIKit

extension EnvironmentValues {
    /// Set by `OnboardingSplitView`: the brand pane covers Welcome, so each
    /// step hides the navigation bar and shows its step label inline
    /// (screen 28).
    @Entry var onboardingBranded = false
}

/// Screen 28 Duo opened onboarding: the brand pane beside the step stack.
public struct OnboardingSplitView<Steps: View>: View {
    var onTryDemo: (() -> Void)?
    @ViewBuilder var steps: Steps

    public init(onTryDemo: (() -> Void)? = nil, @ViewBuilder steps: () -> Steps) {
        self.onTryDemo = onTryDemo
        self.steps = steps()
    }

    public var body: some View {
        HStack(spacing: 0) {
            OnboardingBrandPane(onTryDemo: onTryDemo)
                .frame(maxWidth: .infinity)
            Rectangle()
                .fill(CoderColor.border)
                .frame(width: 1)
                .ignoresSafeArea()
            steps
                .frame(maxWidth: .infinity)
                .environment(\.onboardingBranded, true)
        }
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
    }
}

enum OnboardingSplitMetrics {
    /// Both panes' first line, below an iPad's 24 pt status bar.
    static let top: CGFloat = 40
}

private struct OnboardingBrandPane: View {
    var onTryDemo: (() -> Void)?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At accessibility sizes the pane scrolls: held to the screen's
        // height it cut its headline to "Your Agen…" and its footnote.
        if dynamicTypeSize.isAccessibilitySize {
            ScrollView { pane(gap: CoderMetrics.space32) }
                .scrollBounceBehavior(.basedOnSize)
                .ignoresSafeArea(.container, edges: .top)
                .background(CoderColor.surfaceSecondary.ignoresSafeArea())
        } else {
            pane(gap: nil)
        }
    }

    /// - Parameter gap: a fixed gap above the headline in place of the
    ///   spacer that a scroll view collapses.
    private func pane(gap: CGFloat?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center) {
                CoderWordmark().frame(height: 22)
                Spacer()
                Text(L10n.string("welcome.badge"))
                    .coderTextStyle(.meta)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            if let gap {
                Color.clear.frame(height: gap)
            } else {
                Spacer(minLength: CoderMetrics.space32)
            }
            Text(L10n.string("welcome.headline"))
                .coderTextStyle(.display, size: 46)
                .foregroundStyle(CoderColor.contentPrimary)
                .accessibilityAddTraits(.isHeader)
            Text(L10n.string(UIDevice.current.userInterfaceIdiom == .pad ? "welcome.split.body.ipad" : "welcome.split.body"))
                .coderTextStyle(.body)
                .foregroundStyle(CoderColor.contentSecondary)
                .padding(.top, CoderMetrics.space20)
            Label {
                Text(L10n.string("welcome.footnote"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
            } icon: {
                Image(systemName: "lock")
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            .padding(.top, CoderMetrics.space32)
            // The pane stands in for Welcome, so it carries Welcome's demo entry.
            if let onTryDemo {
                TryDemoButton(action: onTryDemo)
                    .padding(.top, CoderMetrics.space24)
            }
        }
        .padding(.horizontal, CoderMetrics.space32)
        .padding(.top, OnboardingSplitMetrics.top)
        .padding(.bottom, CoderMetrics.space32)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        // Screen 28 starts both panes at the top: the window's top safe
        // area is only the status bar, which never reaches this pane.
        .ignoresSafeArea(.container, edges: .top)
        .background(CoderColor.surfaceSecondary.ignoresSafeArea())
    }
}

/// "STEP 2 OF 3", in the navigation bar on compact and above the title on
/// the split layout.
struct OnboardingStepLabel: View {
    var step: Int

    var body: some View {
        Text(L10n.format("onboarding.step", step, 3))
            .coderTextStyle(.label)
            .foregroundStyle(CoderColor.contentSecondary)
    }
}

extension View {
    /// The step label placement for an onboarding step (screen 28 versus
    /// screens 02 to 06).
    func onboardingStepChrome(step: Int?, branded: Bool) -> some View {
        modifier(OnboardingStepChrome(step: step, branded: branded))
    }
}

private struct OnboardingStepChrome: ViewModifier {
    var step: Int?
    var branded: Bool

    func body(content: Content) -> some View {
        if branded {
            content
                .safeAreaInset(edge: .top, spacing: 0) {
                    if let step {
                        OnboardingStepLabel(step: step)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, CoderMetrics.onboardingMargin)
                            .padding(.top, OnboardingSplitMetrics.top)
                            .background(CoderColor.surfacePrimary)
                    }
                }
                // Level with the brand pane's wordmark (screen 28). The
                // inline status bar (O5) keeps to the trailing corner, clear
                // of the step label at the leading edge.
                .ignoresSafeArea(.container, edges: .top)
                .toolbar(.hidden, for: .navigationBar)
        } else {
            content
                .toolbar {
                    if let step {
                        ToolbarItem(placement: .principal) {
                            OnboardingStepLabel(step: step)
                        }
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
        }
    }
}
