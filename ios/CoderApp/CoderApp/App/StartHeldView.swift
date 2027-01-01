import DesignKit
import SwiftUI

/// Shown instead of a deployment that `StartGuard` holds back.
struct StartHeldView: View {
    let host: String
    let hasOthers: Bool
    let isSigningOut: Bool
    let onRetry: () -> Void
    let onSwitch: () -> Void
    let onSignOut: () -> Void
    @State private var confirmsSignOut = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ViewThatFits(in: .vertical) {
            content.frame(maxHeight: .infinity)
            ScrollView { content }
        }
        .frame(maxWidth: .infinity)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .disabled(isSigningOut)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 40))
                .foregroundStyle(CoderColor.warning)
                .accessibilityHidden(true)
            Text("Deployment Not Opened")
                .coderTextStyle(.heading)
                .foregroundStyle(CoderColor.contentPrimary)
                .accessibilityAddTraits(.isHeader)
            DotBreakingText(
                String(localized: "The app closed unexpectedly twice while it opened \(host). You can try again or open another deployment."),
                breaks: dynamicTypeSize.isAccessibilitySize
            )
                .coderTextStyle(.body)
                .foregroundStyle(CoderColor.contentSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, CoderMetrics.space16)
            Button(action: onRetry) { ActionLabel(title: String(localized: "Try Again")) }
                .primaryActionStyle()
            Button(action: onSwitch) {
                ActionLabel(title: hasOthers ? String(localized: "Switch Deployment") : String(localized: "Add Deployment"))
            }
            .outlineActionStyle(border: CoderColor.borderSecondary)
            Button { confirmsSignOut = true } label: {
                ActionLabel(title: String(localized: "Sign Out"), isLoading: isSigningOut)
            }
            .outlineActionStyle(border: CoderColor.borderSecondary)
            .confirmationDialog("Sign out of \(host)?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
                Button("Sign Out", role: .destructive, action: onSignOut)
            }
        }
        .padding(CoderMetrics.onboardingMargin)
        .frame(maxWidth: 480, alignment: .leading)
    }
}
