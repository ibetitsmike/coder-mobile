import DesignKit
import SwiftUI
import UIKit

extension EnvironmentValues {
    /// Set by `OnboardingSplitView`: the brand pane covers Welcome, so each
    /// step hides the navigation bar.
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

extension View {
    /// The title is in the page, and the bar has only its buttons.
    func onboardingChrome(branded: Bool) -> some View {
        modifier(OnboardingChrome(branded: branded))
    }
}

private struct OnboardingChrome: ViewModifier {
    var branded: Bool

    func body(content: Content) -> some View {
        if branded {
            content
                .safeAreaInset(edge: .top, spacing: 0) {
                    CoderColor.surfacePrimary.frame(height: OnboardingSplitMetrics.top)
                }
                // Level with the start page's logo.
                .ignoresSafeArea(.container, edges: .top)
                .toolbar(.hidden, for: .navigationBar)
        } else {
            content.navigationBarTitleDisplayMode(.inline)
        }
    }
}
