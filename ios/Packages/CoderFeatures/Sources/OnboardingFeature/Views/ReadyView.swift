import CoderAuth
import CoderNotifications
import DesignKit
import SwiftUI

/// Screen 06 Notifications and lock (docs/10): confirm identity, then the
/// device-only notification and security preferences.
public struct ReadyView: View {
    let identity: SignedInIdentity
    /// Nil hides the app lock's toggle.
    let unlockMethod: UnlockMethod?
    @Binding var requireBiometry: Bool
    @Binding var notifications: NotificationSettings
    let onContinue: () -> Void
    let onNotNow: () -> Void

    public init(
        identity: SignedInIdentity,
        unlockMethod: UnlockMethod?,
        requireBiometry: Binding<Bool>,
        notifications: Binding<NotificationSettings>,
        onContinue: @escaping () -> Void,
        onNotNow: @escaping () -> Void
    ) {
        self.identity = identity
        self.unlockMethod = unlockMethod
        _requireBiometry = requireBiometry
        _notifications = notifications
        self.onContinue = onContinue
        self.onNotNow = onNotNow
    }

    public var body: some View {
        OnboardingListScaffold(step: 3) {
            Section {
                identityRow.plainListRow(top: CoderMetrics.space8, bottom: CoderMetrics.space8)
            } footer: {
                VStack(alignment: .leading, spacing: CoderMetrics.space12) {
                    Text(L10n.string("ready.notifications.title"))
                        .coderTextStyle(.title)
                        .foregroundStyle(CoderColor.contentPrimary)
                        .accessibilityAddTraits(.isHeader)
                    Text(L10n.string("ready.notifications.body"))
                        .coderTextStyle(.body)
                        .foregroundStyle(CoderColor.contentSecondary)
                }
                .padding(.top, CoderMetrics.space16)
                .onboardingSectionText()
            }

            Section {
                notificationToggle(\.questions, icon: .question, title: "ready.notify.questions", caption: "ready.notify.questions.caption")
                notificationToggle(\.finishedTurns, icon: .finishedTurn, title: "ready.notify.finished", caption: nil)
                notificationToggle(\.buildFailures, icon: .buildFailure, title: "ready.notify.build_failures", caption: "ready.notify.build_failures.caption")
            } header: {
                SectionLabel(L10n.string("ready.notify_me_when")).onboardingSectionText()
            } footer: {
                // Without push delivery (docs/12 G21) the app finds changes
                // itself.
                Text(L10n.string("ready.notify.delivery"))
                    .coderTextStyle(.caption)
                    .foregroundStyle(CoderColor.contentSecondary)
                    .onboardingSectionText()
            }

            if let unlockMethod {
                Section {
                    Toggle(isOn: $requireBiometry) {
                        HStack(spacing: CoderMetrics.space12) {
                            Image(systemName: unlockMethod.systemImage)
                                .font(.system(size: 20))
                                .foregroundStyle(CoderColor.contentSecondary)
                                .frame(width: 24)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L10n.format("ready.require_biometry", unlockMethod.name))
                                    .coderTextStyle(.rowTitle)
                                    .foregroundStyle(CoderColor.contentPrimary)
                                Text(L10n.string("ready.keychain"))
                                    .coderTextStyle(.callout)
                                    .foregroundStyle(CoderColor.contentSecondary)
                            }
                        }
                        .padding(.vertical, CoderMetrics.space8)
                    }
                    .toggleStyle(.coderSwitch)
                    .surfaceListRow()
                } header: {
                    SectionLabel(L10n.string("ready.security")).onboardingSectionText()
                }
            }
        } actions: {
            Button(action: onContinue) {
                ActionLabel(title: L10n.string("ready.continue"))
            }
            .primaryActionStyle()

            Button(L10n.string("ready.not_now")) { onNotNow() }
                .buttonStyle(.borderless)
                .font(CoderTextStyle.rowTitle.font(size: 17))
                .foregroundStyle(CoderColor.contentSecondary)
                .frame(minHeight: CoderMetrics.touchTarget)
        }
        .navigationBarBackButtonHidden(true)
    }

    private func notificationToggle(
        _ keyPath: WritableKeyPath<NotificationSettings, Bool>,
        icon: NotificationKindGlyph.Kind,
        title: String,
        caption: String?
    ) -> some View {
        Toggle(isOn: $notifications[dynamicMember: keyPath]) {
            HStack(spacing: CoderMetrics.space12) {
                NotificationKindGlyph(icon)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.string(title))
                        .coderTextStyle(.rowTitle)
                        .foregroundStyle(CoderColor.contentPrimary)
                    if let caption {
                        Text(L10n.string(caption))
                            .coderTextStyle(.caption)
                            .foregroundStyle(CoderColor.contentSecondary)
                    }
                }
            }
        }
        .toggleStyle(.coderSwitch)
        .surfaceListRow()
    }

    private var identityRow: some View {
        HStack(spacing: CoderMetrics.space12) {
            AvatarView(name: identity.displayName)
            VStack(alignment: .leading, spacing: 2) {
                Text(L10n.format("ready.signed_in_as", identity.displayName))
                    .coderTextStyle(.rowTitle)
                    .foregroundStyle(CoderColor.contentPrimary)
                SeparatedText("\(identity.username)\(SeparatedText.separator)\(identity.host)", breaks: .dots)
                    .coderTextStyle(.meta)
                    .foregroundStyle(CoderColor.contentSecondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "checkmark")
                .font(.body.weight(.semibold))
                .foregroundStyle(CoderColor.success)
                .accessibilityLabel(L10n.string("ready.connected"))
        }
    }
}