import AuthenticationServices
import CoderAuth
import DesignKit
import SwiftUI

/// The sign-in: the start page with the address form as a sheet over it or beside it, or
/// the form alone. The session token and the last page with the choices are pushed.
public struct OnboardingFlowView: View {
    @Bindable var model: OnboardingFlowModel
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession
    @Environment(\.shellLayout) private var layout

    public init(model: OnboardingFlowModel) {
        self.model = model
    }

    /// The split layout is for first sign in only: Add Deployment runs in a
    /// sheet that is too narrow for the start page.
    private var branded: Bool { layout == .regular && model.onCancel == nil }

    public var body: some View {
        Group {
            if branded {
                OnboardingSplitView(animation: model.start, onTryDemo: model.onTryDemo) { formStack() }
            } else if model.startsAtURL {
                formStack()
            } else {
                startStack
            }
        }
        // Back from a page over the start page finds the final picture. Beside the steps it
        // stays in sight and goes on.
        .onChange(of: !branded && !model.path.isEmpty, initial: true) { _, isCovered in
            if isCovered { model.start.finish() }
        }
        .onChange(of: branded) { if !branded { model.keepConnectingInSheet() } }
    }

    private var startStack: some View {
        NavigationStack(path: startPath) {
            WelcomeView(
                animation: model.start, isCovered: model.isConnecting,
                onConnect: { model.connect() }, onTryDemo: model.onTryDemo
            )
            .navigationDestination(for: OnboardingFlowModel.Route.self) { destination($0) }
        }
        .connectSheet(isPresented: connecting, isTall: !model.path.isEmpty) { formStack(startsInField: true) }
    }

    private var connecting: Binding<Bool> {
        Binding(get: { model.isConnecting }, set: { if !$0 { model.closeConnect() } })
    }

    /// The token page belongs to the sheet, and only the last page is over the start page.
    private var startPath: Binding<[OnboardingFlowModel.Route]> {
        Binding(get: { model.path.filter { $0 == .ready } }, set: { if $0.isEmpty, !model.isConnecting { model.path = [] } })
    }

    private func formStack(startsInField: Bool = false) -> some View {
        NavigationStack(path: $model.path) {
            ConnectView(
                model: model.urlModel,
                report: model.report,
                isSigningIn: model.isSigningIn,
                signInError: model.signInError,
                startsInField: startsInField,
                onSignIn: signIn,
                onUseToken: model.tokenAddress == nil ? nil : { model.showToken() }
            )
            .toolbar {
                if let onCancel = model.onCancel {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .cancel, action: onCancel)
                    }
                }
            }
            .toolbar(startsInField ? .hidden : .automatic, for: .navigationBar)
            .navigationDestination(for: OnboardingFlowModel.Route.self) { destination($0) }
        }
    }

    @ViewBuilder
    private func destination(_ route: OnboardingFlowModel.Route) -> some View {
        switch route {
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

extension View {
    /// The address form as a sheet that is as high as the form, so the start page stays visible above.
    public func connectSheet(
        isPresented: Binding<Bool>, isTall: Bool = false, @ViewBuilder form: @escaping () -> some View
    ) -> some View {
        modifier(ConnectSheet(isPresented: isPresented, isTall: isTall, form: form))
    }
}

private struct ConnectSheet<Form: View>: ViewModifier {
    @Binding var isPresented: Bool
    let isTall: Bool
    @ViewBuilder let form: () -> Form
    @State private var formHeight: CGFloat = 520
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            form()
                .onPreferenceChange(OnboardingListHeight.self) { [$formHeight] height in
                    if height > 0 { $formHeight.wrappedValue = height }
                }
                .presentationDetents([isTall || dynamicTypeSize.isAccessibilitySize ? .large : .height(formHeight)])
                .presentationDragIndicator(.visible)
        }
    }
}
