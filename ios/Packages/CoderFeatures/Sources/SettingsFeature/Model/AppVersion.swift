import Foundation

/// The app's version for Settings, with the commit that tools/device stamps
/// into `CoderCommit` (a short sha, "-dirty" for an uncommitted tree).
public struct AppVersion: Equatable, Sendable {
    public var version: String
    public var build: String
    /// Nil for builds the tools did not stamp, such as Xcode runs.
    public var commit: String?

    public init(info: [String: Any]) {
        version = info["CFBundleShortVersionString"] as? String ?? "0"
        build = info["CFBundleVersion"] as? String ?? "0"
        // Unstamped builds expand `$(CODER_COMMIT)` to an empty string.
        let commit = (info["CoderCommit"] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        self.commit = commit.isEmpty ? nil : commit
    }

    public static let main = AppVersion(info: Bundle.main.infoDictionary ?? [:])

    var label: String {
        if let commit { return L10n.format("settings.version.value_commit", version, build, commit) }
        return L10n.format("settings.version.value", version, build)
    }
}
