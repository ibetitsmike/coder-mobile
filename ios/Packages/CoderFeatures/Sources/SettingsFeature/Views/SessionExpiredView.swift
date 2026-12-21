import DesignKit
import SwiftUI

/// Blocks the app after the refresh token was rejected (docs/03 sections
/// 2.7 and 2.9): the only ways on are signing in again or another deployment.
public struct SessionExpiredView: View {
    let host: String
    let onSignIn: () -> Void
    let onSwitch: () -> Void
    @State private var contentHeight: CGFloat = 320
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    public init(host: String, onSignIn: @escaping () -> Void, onSwitch: @escaping () -> Void) {
        self.host = host
        self.onSignIn = onSignIn
        self.onSwitch = onSwitch
    }

    public var body: some View {
        // The sheet is as tall as its content; at accessibility sizes that
        // is more than the screen, and the squeezed stack drew Switch
        // Deployment's label over Sign In Again, so the content scrolls.
        ScrollView {
            content
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
        .presentationDetents([.height(contentHeight)])
        .interactiveDismissDisabled()
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: CoderMetrics.space12) {
            Image(systemName: "person.crop.circle.badge.exclamationmark")
                .font(.system(size: 40))
                .foregroundStyle(CoderColor.warning)
                .accessibilityHidden(true)
            Text(L10n.string("expired.title"))
                .coderTextStyle(.heading)
                .foregroundStyle(CoderColor.contentPrimary)
                .accessibilityAddTraits(.isHeader)
            DotBreakingText(L10n.format("expired.body", host), breaks: dynamicTypeSize.isAccessibilitySize)
                .coderTextStyle(.body)
                .foregroundStyle(CoderColor.contentSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, CoderMetrics.space16)
            Button(action: onSignIn) {
                ActionLabel(title: L10n.string("expired.sign_in"))
            }
            .primaryActionStyle()
            Button(action: onSwitch) {
                ActionLabel(title: L10n.string("expired.switch"))
            }
            .outlineActionStyle(border: CoderColor.borderSecondary)
        }
        .padding(CoderMetrics.onboardingMargin)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
