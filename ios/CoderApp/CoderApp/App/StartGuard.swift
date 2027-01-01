import CoderAuth
import Foundation
import UIKit

/// Holds a deployment back after the app ended twice in a row right after it opened it, so a bad
/// answer of one server does not keep the user out of the others (DECISIONS P123).
///
/// iOS does not tell an app how its last run ended. A mark on disk says that a deployment was just
/// opened. It goes after 30 seconds, and when the app leaves the screen, as the user can close it from
/// there. A start that still finds the mark follows a run that ended by itself.
@MainActor
final class StartGuard {
    private static let deploymentKey = "startGuard.deployment"
    private static let openedKey = "startGuard.opened"
    private static let failedKey = "startGuard.failed"
    static let trial: TimeInterval = 30

    private let defaults: UserDefaults
    private let now: () -> Date
    private let isInBackground: () -> Bool
    private var trialEnd: Date?
    private var isTrying = false
    /// Whether the end of the run before this one is in the count.
    private var isCounted = false
    private var timer: Task<Void, Never>?
    private var observers: [any NSObjectProtocol] = []

    init(
        defaults: UserDefaults, now: @escaping () -> Date = { .now },
        isInBackground: @escaping () -> Bool = { UIApplication.shared.applicationState == .background }
    ) {
        self.defaults = defaults
        self.now = now
        self.isInBackground = isInBackground
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.becameActive() }
            },
            center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.resignedActive() }
            },
        ]
    }

    isolated deinit {
        timer?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// Asked once per start, before the deployment opens.
    func holds(_ deployment: DeploymentID) -> Bool {
        guard defaults.string(forKey: Self.deploymentKey) == deployment.rawValue else { return false }
        if isHeld(deployment) { return true }
        // A start in the background opens nothing, so it must not change the count.
        if failedStarts >= 2 || !isInBackground() { count() }
        return isHeld(deployment)
    }

    /// Only the user can open a held deployment, not a notification or a share.
    func isHeld(_ deployment: DeploymentID) -> Bool {
        defaults.string(forKey: Self.deploymentKey) == deployment.rawValue && defaults.integer(forKey: Self.failedKey) >= 2
    }

    private var failedStarts: Int {
        defaults.bool(forKey: Self.openedKey) ? defaults.integer(forKey: Self.failedKey) + 1 : 0
    }

    private func count() {
        guard !isCounted else { return }
        isCounted = true
        defaults.set(failedStarts, forKey: Self.failedKey)
        defaults.removeObject(forKey: Self.openedKey)
    }

    func opening(_ deployment: DeploymentID) {
        if defaults.string(forKey: Self.deploymentKey) != deployment.rawValue {
            release()
            defaults.set(deployment.rawValue, forKey: Self.deploymentKey)
        }
        isTrying = true
        trialEnd = nil
        if !isInBackground() { becameActive() }
    }

    /// The user chose what to open, or the deployment ran for the whole trial.
    func release() {
        isCounted = true
        stopTrial()
        defaults.removeObject(forKey: Self.openedKey)
        defaults.removeObject(forKey: Self.failedKey)
        defaults.removeObject(forKey: Self.deploymentKey)
    }

    /// The session of `deployment` ended.
    func forget(_ deployment: DeploymentID) {
        if defaults.string(forKey: Self.deploymentKey) == deployment.rawValue { release() }
    }

    /// The deployment is no longer open.
    func stopTrial() {
        guard isTrying else { return }
        isTrying = false
        resignedActive()
    }

    func becameActive() {
        guard isTrying else { return }
        count()
        let end = trialEnd ?? now().addingTimeInterval(Self.trial)
        trialEnd = end
        let left = end.timeIntervalSince(now())
        guard left > 0 else { return release() }
        defaults.set(true, forKey: Self.openedKey)
        // The app can end at any moment from here.
        defaults.synchronize()
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(left))
            guard !Task.isCancelled else { return }
            self?.release()
        }
    }

    func resignedActive() {
        timer?.cancel()
        // Before the first count the mark is the one of the run before.
        if isCounted { defaults.removeObject(forKey: Self.openedKey) }
    }
}
