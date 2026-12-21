import Testing
@testable import SettingsFeature

@Suite("App version row")
struct AppVersionTests {
    let base: [String: Any] = ["CFBundleShortVersionString": "0.1.0", "CFBundleVersion": "699"]

    @Test("A stamped build shows its commit after the version")
    func stamped() {
        let version = AppVersion(info: base.merging(["CoderCommit": "c73b571"]) { $1 })
        #expect(version.commit == "c73b571")
        #expect(version.label == "0.1.0 (699) · c73b571")
    }

    @Test("A build from an uncommitted tree keeps the -dirty suffix")
    func dirty() {
        let version = AppVersion(info: base.merging(["CoderCommit": "c73b571-dirty"]) { $1 })
        #expect(version.label == "0.1.0 (699) · c73b571-dirty")
    }

    @Test("An unstamped build, empty or without the key, shows no commit")
    func unstamped() {
        #expect(AppVersion(info: base.merging(["CoderCommit": ""]) { $1 }).commit == nil)
        let version = AppVersion(info: base)
        #expect(version.commit == nil)
        #expect(version.label == "0.1.0 (699)")
    }
}
