import CoderAuth
import DesignKit
import LocalAuthentication
import SwiftUI

/// The app lock, "Require Face ID" or "Require Touch ID" (docs/02,
/// Authentication and secrets): covers the app until the device owner
/// authenticates. The token stays where it is.
struct AppLockModifier: ViewModifier {
    let isEnabled: Bool
    @Binding var isLocked: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var isEvaluating = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if isEnabled && isLocked {
                    AppLockScreen(method: BiometryStatus.current.unlockMethod, isEvaluating: isEvaluating, onUnlock: unlock)
                        .onAppear(perform: unlock)
                }
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .background:
                    if isEnabled { isLocked = true }
                case .active:
                    if isEnabled && isLocked { unlock() }
                default:
                    break
                }
            }
            .onChange(of: isEnabled) { _, enabled in
                if !enabled { isLocked = false }
            }
    }

    private func unlock() {
        guard !isEvaluating else { return }
        isEvaluating = true
        Task {
            let context = LAContext()
            let passed: Bool
            do {
                // Falls back to the passcode, so a failed or locked-out
                // sensor never locks the user out.
                passed = try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: String(localized: "Unlock Coder"))
            } catch LAError.passcodeNotSet {
                // Without a passcode nothing can check the owner, and the
                // lock would never open.
                passed = true
            } catch {
                passed = false
            }
            isEvaluating = false
            if passed { isLocked = false }
        }
    }
}

/// What covers the app while it is locked.
struct AppLockScreen: View {
    let method: UnlockMethod
    let isEvaluating: Bool
    let onUnlock: () -> Void

    var body: some View {
        VStack(spacing: CoderMetrics.space24) {
            Spacer()
            CoderWordmark()
            Spacer()
            Button(action: onUnlock) {
                ActionLabel(title: String(localized: "Unlock"), systemImage: method.systemImage, isLoading: isEvaluating)
            }
            .primaryActionStyle()
            .disabled(isEvaluating)
        }
        .padding(CoderMetrics.onboardingMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
    }
}
