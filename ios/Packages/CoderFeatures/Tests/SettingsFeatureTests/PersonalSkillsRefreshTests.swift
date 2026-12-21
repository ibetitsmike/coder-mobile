import CoderAPI
import CoderModels
import Foundation
import QueryCache
import Testing
@testable import SettingsFeature

@MainActor
@Suite("Personal skill edits refresh the composer's list")
struct PersonalSkillsRefreshTests {
    @Test("Update refreshes on any outcome; create and delete only on success (userSkills.ts:22-62)")
    func timings() async {
        let cache = QueryCache(sleep: { _ in })
        let fetches = CallLog()
        cache.observe(QueryDefinition(key: .userSkills) { fetches.append("list"); return [SkillMetadata]() })
        await until { cache.hasData(.userSkills) && !cache.state(.userSkills).isFetching }
        let model = AgentSettingsModel(cache: cache, service: makeService(), deploymentURL: URL(string: "https://coder.example")!)

        _ = try? await model.personalSkills.create(CreateSkillRequest(content: "body"))
        try? await model.personalSkills.remove("deploy")
        await until { !cache.state(.userSkills).isFetching }
        #expect(fetches.calls.count == 1)

        _ = try? await model.personalSkills.update("deploy", UpdateSkillRequest(enabled: false))
        await until { !cache.state(.userSkills).isFetching }
        #expect(fetches.calls.count == 2)
    }
}
