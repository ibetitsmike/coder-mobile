import ConversationFeature
import DesignKit
import MarkdownKit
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
            .alert("App Lock Is Off", isPresented: $model.lockTurnedOff) {
                Button("OK", role: .cancel) {}
            } message: {
                Text("This device has no passcode, so Coder cannot check who opens it. Set a passcode, then turn the lock on again in Settings.")
            }
            .alert("Couldn't Add to the Chat", isPresented: askingAboutShare) {
                Button("New chat") { model.startNewChatWithEndedShare() }
                Button("Discard", role: .destructive) { model.discardEndedShare() }
            } message: {
                Text("The sign-in that this chat belonged to has ended. You can start a new chat on \(model.sharedSession?.account.deployment.displayHost ?? "") with what you shared.")
            }
            .onChange(of: model.sharedSession.map(ObjectIdentifier.init)) { _, session in
                if session != nil, model.sharedChat == nil { model.receiveShares() }
            }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active { model.receiveShares() }
                if phase == .background { model.lockInBackground() }
            }
    }

    @ViewBuilder
    private var content: some View {
        switch model.phase {
        case .launching:
            CoderColor.surfacePrimary.ignoresSafeArea()
        case .held(let account):
            StartHeldView(
                host: account.deployment.displayHost,
                hasOthers: model.accounts.contains { $0.deployment != account.deployment },
                isSigningOut: model.isSigningOut,
                onRetry: {
                    model.select(account)
                    model.receiveShares()
                },
                onSwitch: { model.switchDeployment() },
                onSignOut: { Task { await model.signOut() } }
            )
        case .onboarding(let flow):
            OnboardingFlowView(model: flow)
                .id(ObjectIdentifier(flow))
        case .signedIn(let session):
            SignedInShell(app: model, session: session)
                .demoSession(session.isDemo)
                .remoteIconStore(session.icons)
                .environment(\.agentPreferences, session.agentPreferences)
                .environment(\.isAppLocked, model.isLocked)
                .environment(\.markdownKnownHosts, Set(model.accounts.filter { !$0.signedOut }.compactMap { $0.deployment.baseURL.host() }))
                .onDisappear { LinkQuestion.dismiss() }
                .onChange(of: model.isLocked) { LinkQuestion.dismiss() }
                .id(ObjectIdentifier(session))
                .modifier(AppLockModifier(
                    isEnabled: model.requireBiometry, host: session.account.deployment.displayHost,
                    isSigningOut: model.isSigningOut, onSignOut: { Task { await model.signOut() } },
                    onPasscodeMissing: model.turnOffLockWithoutPasscode, isLocked: $model.isLocked
                ))
        }
    }

    /// Only an answer ends the question.
    private var askingAboutShare: Binding<Bool> {
        Binding(get: { model.endedShare != nil }, set: { _ in })
    }

    private var addingDeployment: Binding<Bool> {
        Binding(
            get: { model.addingDeployment != nil },
            set: { if !$0 { model.addingDeployment = nil } }
        )
    }
}
