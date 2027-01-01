import AuthenticationServices
import CoderAuth
import DesignKit
import SwiftUI

/// The onboarding stack: Welcome, URL (with its failure state), Found and
/// Ready. Screen 05 is the system authentication sheet.
public struct OnboardingFlowView: View {
    @Bindable var model: OnboardingFlowModel
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Environment(\.shellLayout) private var layout

    public init(model: OnboardingFlowModel) {
        self.model = model
    }

    /// The split layout is for first sign in only: Add Deployment runs in a
    /// sheet that is too narrow for the brand pane.
    private var branded: Bool { layout == .regular && model.onCancel == nil }

    public var body: some View {
        Group {
            if branded {
                OnboardingSplitView(animation: model.start, onTryDemo: model.onTryDemo) { stack }
            } else {
                stack
            }
        }
        // Back from a page over the start page finds the final picture. Beside the steps it
        // stays in sight and goes on.
        .onChange(of: !branded && !model.path.isEmpty, initial: true) { _, isCovered in
            if isCovered { model.start.finish() }
        }
    }

    private var stack: some View {
        NavigationStack(path: branded ? brandedPath : $model.path) {
            root
                .navigationDestination(for: OnboardingFlowModel.Route.self) { route in
                    destination(route)
                }
        }
    }

    /// The brand pane replaces Welcome, so 02 is the root (screen 28).
    private var brandedPath: Binding<[OnboardingFlowModel.Route]> {
        Binding(
            get: { OnboardingFlowModel.Route.brandedPath(model.path, startsAtURL: model.startsAtURL) },
            set: { model.path = OnboardingFlowModel.Route.modelPath(branded: $0, startsAtURL: model.startsAtURL) }
        )
    }

    @ViewBuilder
    private var root: some View {
        if model.startsAtURL || branded {
            deploymentURL
                .toolbar {
                    if let onCancel = model.onCancel {
                        ToolbarItem(placement: .cancellationAction) {
                            Button(role: .cancel, action: onCancel)
                        }
                    }
                }
        } else {
            WelcomeView(animation: model.start, onConnect: { model.showDeploymentURL() }, onTryDemo: model.onTryDemo)
        }
    }

    private var deploymentURL: some View {
        DeploymentURLView(model: model.urlModel, onUseToken: model.tokenAddress == nil ? nil : { model.showToken() })
    }

    @ViewBuilder
    private func destination(_ route: OnboardingFlowModel.Route) -> some View {
        switch route {
        case .deploymentURL:
            deploymentURL
        case .found:
            if let report = model.report {
                DeploymentFoundView(
                    report: report,
                    isSigningIn: model.isSigningIn,
                    errorMessage: model.signInError,
                    onSignIn: signIn,
                    onUseDifferent: model.useDifferentDeployment,
                    onUseToken: model.showToken
                )
            }
        case .token:
            if let address = model.tokenAddress, let pageURL = model.tokenPageURL {
                SessionTokenView(
                    host: address.displayHost,
                    pageURL: pageURL,
                    isSigningIn: model.isSigningIn,
                    errorMessage: model.tokenError,
                    onSignIn: { await model.signIn(token: $0) },
                    onBack: { _ = model.path.popLast() }
                )
            }
        case .ready:
            if let identity = model.identity {
                ReadyView(
                    identity: identity,
                    unlockMethod: model.offersLock ? BiometryStatus.current.toggleMethod(isOn: model.requireBiometry) : nil,
                    requireBiometry: $model.requireBiometry,
                    notifications: $model.notifications,
                    onContinue: model.finish,
                    onNotNow: { model.finishWithDefaults() }
                )
            }
        }
    }

    private func signIn() {
        let session = webAuthenticationSession
        Task {
            // Shares the browser's Coder cookie (DECISIONS.md Q5). Closing the
            // sheet throws, which the authorizer reports as a cancel.
            await model.signIn { url, scheme in
                try await session.authenticate(
                    using: url,
                    callback: .customScheme(scheme),
                    preferredBrowserSession: .shared,
                    additionalHeaderFields: [:]
                )
            }
        }
    }
}
