import DesignKit
import SwiftUI
import UIKit

extension EnvironmentValues {
    /// Set by `OnboardingSplitView`: the brand pane covers Welcome, so each
    /// step hides the navigation bar and shows its step label inline
    /// (screen 28).
    @Entry var onboardingBranded = false
}

/// Screen 28 Duo opened onboarding: the start page beside the step stack.
public struct OnboardingSplitView<Steps: View>: View {
    let animation: StartAnimation
    var onTryDemo: (() -> Void)?
    @ViewBuilder var steps: Steps

    public init(animation: StartAnimation, onTryDemo: (() -> Void)? = nil, @ViewBuilder steps: () -> Steps) {
        self.animation = animation
        self.onTryDemo = onTryDemo
        self.steps = steps()
    }

    public var body: some View {
        HStack(spacing: 0) {
            WelcomeView(animation: animation, onConnect: nil, onTryDemo: onTryDemo)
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
