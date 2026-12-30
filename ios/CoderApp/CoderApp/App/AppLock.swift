import CoderAuth
import DesignKit
import LocalAuthentication
import SettingsFeature
import SwiftUI

/// The app lock, "Require Face ID" or "Require Touch ID" (docs/02,
/// Authentication and secrets): covers the app until the device owner
/// authenticates. The token stays where it is.
struct AppLockModifier: ViewModifier {
    let isEnabled: Bool
    let host: String
    let isSigningOut: Bool
    let onSignOut: () -> Void
    let onPasscodeMissing: () -> Void
    @Binding var isLocked: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var isEvaluating = false
    /// Closing the passcode sheet makes the app active again. Asking once per
    /// return leaves the lock screen, and its Sign Out, in reach.
    @State private var asksWhenActive = true

    func body(content: Content) -> some View {
        content
            .background {
                LockWindow(isPresented: isEnabled && isLocked) {
                    AppLockScreen(
                        method: BiometryStatus.current.unlockMethod, host: host, isEvaluating: isEvaluating,
                        isSigningOut: isSigningOut, onUnlock: unlock, onSignOut: onSignOut
                    )
                    .onAppear(perform: unlock)
                }
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .background:
                    asksWhenActive = true
                case .active:
                    if isEnabled && isLocked && asksWhenActive { unlock() }
                default:
                    break
                }
            }
            .onChange(of: isEnabled) { _, enabled in
                if !enabled { isLocked = false }
            }
    }

    private func unlock() {
        if scenePhase == .active { asksWhenActive = false }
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
                // Without a passcode nothing can check the owner.
                // The lock cannot stay on.
                onPasscodeMissing()
                passed = false
            } catch {
                passed = false
            }
            isEvaluating = false
            if passed { isLocked = false }
        }
    }
}

/// Shows its content in a window of its own: an overlay would be under the
/// sheets and full-screen pages that were open when the app locked.
private struct LockWindow<Content: View>: UIViewRepresentable {
    let isPresented: Bool
    @ViewBuilder let content: Content
    @AppStorage(Appearance.key) private var appearance = Appearance.system

    func makeUIView(context: Context) -> Anchor { Anchor() }

    func updateUIView(_ anchor: Anchor, context: Context) {
        anchor.content = isPresented ? AnyView(content.preferredColorScheme(appearance.colorScheme).tint(CoderColor.contentPrimary)) : nil
        anchor.update()
    }

    static func dismantleUIView(_ anchor: Anchor, coordinator: ()) {
        anchor.content = nil
        anchor.update()
    }

    final class Anchor: UIView {
        var content: AnyView?
        private var cover: UIWindow?
        private weak var previousKey: UIWindow?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            update()
        }

        func update() {
            guard let content else {
                guard let cover else { return }
                self.cover = nil
                cover.isHidden = true
                previousKey?.makeKey()
                return
            }
            if let host = cover?.rootViewController as? UIHostingController<AnyView> {
                host.rootView = content
            } else if let scene = window?.windowScene {
                let cover = UIWindow(windowScene: scene)
                cover.windowLevel = .alert + 1
                cover.rootViewController = UIHostingController(rootView: content)
                previousKey = scene.keyWindow
                self.cover = cover
                // Key, so the keyboard leaves the page underneath.
                cover.makeKeyAndVisible()
            }
        }
    }
}

/// What covers the app while it is locked.
struct AppLockScreen: View {
    let method: UnlockMethod
    let host: String
    let isEvaluating: Bool
    var isSigningOut = false
    let onUnlock: () -> Void
    let onSignOut: () -> Void
    @State private var confirmsSignOut = false

    var body: some View {
        VStack(spacing: CoderMetrics.space24) {
            Spacer()
            CoderWordmark()
            Spacer()
            Button(action: onUnlock) {
                ActionLabel(title: String(localized: "Unlock"), systemImage: method.systemImage, isLoading: isEvaluating)
            }
            .primaryActionStyle()
            .disabled(isEvaluating || isSigningOut)
            Button { confirmsSignOut = true } label: {
                ActionLabel(title: String(localized: "Sign Out"), isLoading: isSigningOut)
            }
            .outlineActionStyle(border: CoderColor.borderSecondary)
            .disabled(isEvaluating || isSigningOut)
            .confirmationDialog("Sign out of \(host)?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
                Button("Sign Out", role: .destructive, action: onSignOut)
            }
        }
        .padding(CoderMetrics.onboardingMargin)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(CoderColor.surfacePrimary.ignoresSafeArea())
    }
}
