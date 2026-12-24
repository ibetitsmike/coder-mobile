#if DEBUG
import CoderAuth
import CoderNotifications
import Foundation
import OnboardingFeature
import SettingsFeature

/// Sample data matching the design renders (`handoff/design/html`).
@MainActor
enum HarnessFixtures {
    static let host = DeploymentAddress("coder.example.com")!

    /// Screen 17's "2 of 3".
    static let notificationSettings: NotificationSettingsModel = {
        let defaults = UserDefaults(suiteName: "harness.notifications")!
        let scope = NotificationSettings.scope(deployment: "coder.example.com", userID: "harness")
        NotificationSettings(questions: true, finishedTurns: true).save(to: defaults, scope: scope)
        return NotificationSettingsModel(scope: scope, defaults: defaults, requestAuthorization: { true })
    }()

    /// Screen 17's notifications while the server pushes (M11.2). With
    /// `test`, the test row shows that answer.
    static func pushNotificationSettings(test: PushTestState?) -> NotificationSettingsModel {
        let defaults = UserDefaults(suiteName: "harness.notifications.push")!
        let scope = NotificationSettings.scope(deployment: "coder.example.com", userID: "harness")
        NotificationSettings(questions: true, finishedTurns: true).save(to: defaults, scope: scope)
        let model = NotificationSettingsModel(
            scope: scope, defaults: defaults, requestAuthorization: { true }, sendTestPush: { test ?? .idle }
        )
        model.isPushActive = true
        if test != nil { Task { await model.sendTest() } }
        return model
    }

    static func urlModel() -> DeploymentURLModel {
        DeploymentURLModel(
            input: "coder.example.com",
            recents: [
                RecentDeployment(address: host, lastUsedAt: Date(timeIntervalSinceNow: -3 * 86_400), signedOut: true),
                RecentDeployment(address: DeploymentAddress("staging.coder.example.com")!, lastUsedAt: Date(timeIntervalSinceNow: -35 * 86_400), signedOut: false),
            ],
            check: { _ in nil }
        )
    }

    static func errorModel() -> DeploymentURLModel {
        DeploymentURLModel(
            input: "coder.example.com",
            phase: .failed(ConnectFailureReport(
                failure: .network(host: "coder.example.com", reason: "The request timed out after 10 seconds."),
                lastRequest: "GET /.well-known/oauth-authorization-server \u{00B7} ETIMEDOUT",
                diagnostics: "Deployment: https://coder.example.com\nLast request: GET /.well-known/oauth-authorization-server\nResult: ETIMEDOUT"
            )),
            check: { _ in nil }
        )
    }

    static func foundReport() -> DeploymentCheckReport {
        DeploymentCheckReport(
            address: host,
            version: "v2.34.0",
            tlsVerified: true,
            rows: [
                DeploymentCheckReport.Row(kind: .reachable, state: .passed, detail: "84 ms"),
                DeploymentCheckReport.Row(kind: .versionSupported, state: .passed),
                DeploymentCheckReport.Row(kind: .oauthEnabled, state: .passed, detail: "PKCE"),
            ]
        )
    }

    static let accounts: [SavedAccount] = [
        SavedAccount(
            deployment: DeploymentID(baseURL: URL(string: "https://coder.example.com")!)!,
            userID: "00000000-0000-0000-0000-000000000001", username: "jordan", name: "Jordan Lee",
            avatarURL: URL(string: "https://example.com/portrait.png"), lastUsedAt: .now, signedOut: false
        ),
        SavedAccount(
            deployment: DeploymentID(baseURL: URL(string: "https://staging.coder.example.com")!)!,
            userID: "00000000-0000-0000-0000-000000000002", username: "jordan", name: "Jordan Lee",
            avatarURL: nil, lastUsedAt: Date(timeIntervalSinceNow: -35 * 86_400), signedOut: true
        ),
    ]

    static let identity = SignedInIdentity(name: "Jordan Lee", username: "jordan", avatarURL: nil, host: "coder.example.com")
}
#endif
