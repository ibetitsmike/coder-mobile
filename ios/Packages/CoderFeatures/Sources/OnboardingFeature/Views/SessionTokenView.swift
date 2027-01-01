import DesignKit
import SwiftUI

/// The backup for the browser sign-in (DECISIONS O18): paste the session
/// token that the deployment shows for `coder login`.
public struct SessionTokenView: View {
    let host: String
    let pageURL: URL
    let isSigningIn: Bool
    let errorMessage: String?
    /// True when the token can leave the field.
    let onSignIn: (String) async -> Bool
    let onBack: () -> Void
    @State private var token = ""
    @FocusState private var focused: Bool
    @Environment(\.openURL) private var openURL
    @Environment(\.onboardingBranded) private var branded

    public init(
        host: String,
        pageURL: URL,
        isSigningIn: Bool,
        errorMessage: String? = nil,
        onSignIn: @escaping (String) async -> Bool,
        onBack: @escaping () -> Void
    ) {
        self.host = host
        self.pageURL = pageURL
        self.isSigningIn = isSigningIn
        self.errorMessage = errorMessage
        self.onSignIn = onSignIn
        self.onBack = onBack
    }

    public var body: some View {
        OnboardingScaffold(step: 2) {
            Text(L10n.string("token.title"))
                .coderTextStyle(.title)
                .foregroundStyle(CoderColor.contentPrimary)
                .accessibilityAddTraits(.isHeader)
            DotBreakingText(L10n.format("token.body", host))
                .coderTextStyle(.body)
                .foregroundStyle(CoderColor.contentSecondary)
                .padding(.top, CoderMetrics.space12)
            Button {
                openURL(pageURL)
            } label: {
                ActionLabel(title: L10n.string("token.open_page"), systemImage: "arrow.up.right")
            }
            .outlineActionStyle(border: CoderColor.borderSecondary)
            .padding(.top, CoderMetrics.space24)
            Text(L10n.string("token.field.label"))
                .coderTextStyle(.rowTitle)
                .foregroundStyle(CoderColor.contentPrimary)
                .padding(.top, CoderMetrics.space32)
                .padding(.bottom, CoderMetrics.space12)
                .accessibilityHidden(true)
            field
            footer
                .padding(.top, CoderMetrics.space8)
        } actions: {
            if branded {
                HStack(spacing: CoderMetrics.space12) {
                    Button(action: onBack) {
                        ActionLabel(title: L10n.string("token.back"))
                    }
                    .outlineActionStyle(border: CoderColor.borderSecondary)
                    signInButton
                }
            } else {
                signInButton
            }
        }
    }

    private var canSignIn: Bool { !isSigningIn && !token.isEmpty }

    private func submit() {
        guard canSignIn else { return }
        focused = false
        Task { if await onSignIn(token) { token = "" } }
    }

    private var signInButton: some View {
        Button(action: submit) {
            ActionLabel(title: L10n.string("token.sign_in"), isLoading: isSigningIn)
        }
        .primaryActionStyle()
        .disabled(!canSignIn)
    }

    private var field: some View {
        HStack(spacing: CoderMetrics.space8) {
            SecureField(L10n.string("token.field.placeholder"), text: $token)
                .font(CoderTextStyle.code.font(size: 15))
                .foregroundStyle(CoderColor.contentPrimary)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($focused)
                .onSubmit(submit)
                .accessibilityLabel(L10n.string("token.field.label"))
            // The system's button pastes without the permission alert.
            PasteButton(payloadType: String.self) { strings in
                if let text = strings.first { token = text }
            }
            .labelStyle(.iconOnly)
            .buttonBorderShape(.capsule)
            .tint(CoderColor.contentLink)
        }
        .disabled(isSigningIn)
        .padding(.leading, CoderMetrics.space16)
        .padding(.trailing, CoderMetrics.space8)
        .frame(minHeight: 56)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(CoderColor.surfaceSecondary))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(borderColor, lineWidth: focused || errorMessage != nil ? 1.5 : 1)
        )
    }

    private var borderColor: Color {
        if errorMessage != nil { return CoderColor.destructive }
        return focused ? CoderColor.contentLink : CoderColor.border
    }

    @ViewBuilder
    private var footer: some View {
        if let errorMessage {
            Label {
                DotBreakingText(errorMessage)
            } icon: {
                Image(systemName: "exclamationmark.triangle")
            }
            .coderTextStyle(.callout)
            .foregroundStyle(CoderColor.destructive)
            .accessibilityElement(children: .combine)
        } else {
            Text(L10n.string("token.helper"))
                .coderTextStyle(.caption)
                .foregroundStyle(CoderColor.contentSecondary)
        }
    }
}

/// Opens the token screen from the steps where the browser sign-in is
/// offered or cannot run.
struct UseTokenButton: View {
    let action: () -> Void

    var body: some View {
        Button(L10n.string("token.use"), action: action)
            .buttonStyle(.borderless)
            .font(CoderTextStyle.rowTitle.font(size: 17))
            .foregroundStyle(CoderColor.contentSecondary)
            .frame(minHeight: CoderMetrics.touchTarget)
    }
}
