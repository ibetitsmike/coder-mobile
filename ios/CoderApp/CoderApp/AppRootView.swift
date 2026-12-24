import DesignKit
import OnboardingFeature
import SettingsFeature
import SwiftUI

/// The composition root: onboarding or the signed-in shell, plus the sheets
/// that can appear over either.
struct AppRootView: View {
    @Bindable var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        content
            .sheet(isPresented: addingDeployment) {
                if let flow = model.addingDeployment {
                    OnboardingFlowView(model: flow)
                }
            }
            .sheet(item: $model.expiredAccount) { account in
                SessionExpiredView(
                    host: account.deployment.displayHost,
                    onSignIn: { model.signInAgain(account) },
                    onSwitch: { model.switchDeployment() }
                )
            }
            .revocationUnconfirmedAlert(isPresented: $model.revocationUnconfirmed)
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active { model.receiveShares() }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .launching:
            CoderColor.surfacePrimary.ignoresSafeArea()
        case .onboarding(let flow):
            OnboardingFlowView(model: flow)
                .id(ObjectIdentifier(flow))
        case .signedIn(let session):
            SignedInShell(app: model, session: session)
                .demoSession(session.isDemo)
                .environment(\.remoteIcons, session.icons)
                .environment(\.agentPreferences, session.agentPreferences)
                .id(session.id)
                .modifier(AppLockModifier(
                    isEnabled: model.requireBiometry, host: session.account.deployment.displayHost,
                    isSigningOut: model.isSigningOut, onSignOut: { Task { await model.signOut() } }, isLocked: $model.isLocked
                ))
        }
    }

    private var addingDeployment: Binding<Bool> {
        Binding(
            get: { model.addingDeployment != nil },
            set: { if !$0 { model.addingDeployment = nil } }
        )
    }
}
