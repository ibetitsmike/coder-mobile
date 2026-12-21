import Foundation

/// A Coder build version such as `v2.39.4-devel+c631d81a83`.
public struct ServerVersion: Comparable, Sendable, CustomStringConvertible {
    public var major: Int
    public var minor: Int
    public var patch: Int
    /// The pre-release part, for example `devel` or `rc.1`.
    public var preRelease: String?

    public init(major: Int, minor: Int, patch: Int, preRelease: String? = nil) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.preRelease = preRelease
    }

    public init?(_ string: String) {
        var value = Substring(string)
        if value.hasPrefix("v") { value = value.dropFirst() }
        if let plus = value.firstIndex(of: "+") { value = value[..<plus] }
        var pre: String?
        if let dash = value.firstIndex(of: "-") {
            pre = String(value[value.index(after: dash)...])
            value = value[..<dash]
        }
        let parts = value.split(separator: ".").map { Int($0) }
        guard parts.count == 3, let major = parts[0], let minor = parts[1], let patch = parts[2] else { return nil }
        self.init(major: major, minor: minor, patch: patch, preRelease: pre)
    }

    /// Coder treats any `-devel` version as a developer build and skips
    /// version comparisons for it (`buildinfo/buildinfo.go:74-88`).
    public var isDevelopmentBuild: Bool { preRelease?.hasPrefix("devel") == true }

    public var description: String {
        "v\(major).\(minor).\(patch)" + (preRelease.map { "-\($0)" } ?? "")
    }

    public static func < (lhs: ServerVersion, rhs: ServerVersion) -> Bool {
        (lhs.major, lhs.minor, lhs.patch) < (rhs.major, rhs.minor, rhs.patch)
    }

    /// The first release after the handoff pin: v2.39.0 was cut before it and
    /// no tag contains it yet (DECISIONS.md Q6).
    public static let minimumSupported = ServerVersion(major: 2, minor: 40, patch: 0)

    /// True when this app supports a server reporting `version`.
    public static func isSupported(_ version: String) -> Bool {
        guard let parsed = ServerVersion(version) else { return false }
        return parsed.isDevelopmentBuild || parsed >= minimumSupported
    }
}
