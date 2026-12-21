import CoderModels
import Foundation
import QueryCache
import Testing
@testable import SettingsFeature

@MainActor
@Suite("Settings screens release their queries")
struct SettingsQueryReleaseTests {
    @Test("Starting twice then stopping leaves no observer, so invalidation no longer refetches")
    func stopReleases() async throws {
        let organizations = try [organization(ModelOverridesTests.org, isDefault: true)]
        let calls = LockedCount()
        let cache = QueryCache(sleep: { _ in })
        let model = AgentSettingsModel(cache: cache, service: makeService {
            $0.organizations = {
                calls.increment()
                return organizations
            }
        }, deploymentURL: URL(string: "https://coder.example.com")!)
        model.start()
        await until { model.organizations != nil }
        model.start()
        model.stop()
        let before = calls.value
        cache.invalidate(.key(.organizations))
        for _ in 0..<50 { await Task.yield() }
        #expect(calls.value == before)
        #expect(cache.state(.organizations).isInvalidated)
    }
}

private final class LockedCount: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    var value: Int { lock.withLock { count } }
    func increment() { lock.withLock { count += 1 } }
}
