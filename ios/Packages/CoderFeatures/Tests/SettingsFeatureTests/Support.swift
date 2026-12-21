import CoderAPI
import CoderModels
import Foundation
import SkillsKit
import Testing
@testable import SettingsFeature

func decodeJSON<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
    try WireJSON.decoder.decode(T.self, from: JSONSerialization.data(withJSONObject: object))
}

/// Records the requests a stub service received.
final class CallLog: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []

    func append(_ entry: String) { lock.withLock { entries.append(entry) } }
    var calls: [String] { lock.withLock { entries } }
}

struct StubFailure: Error {}

/// Waits for a condition the model reaches through its own tasks.
@MainActor
func until(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    for _ in 0..<400 {
        if condition() { return }
        await Task.yield()
    }
    Issue.record("condition not reached", sourceLocation: sourceLocation)
}

func organization(_ id: String, name: String? = nil, isDefault: Bool = false) throws -> Organization {
    try decodeJSON(Organization.self, [
        "id": id, "name": name ?? id, "display_name": name ?? id, "icon": "", "description": "",
        "created_at": "2026-06-15T11:00:00Z", "updated_at": "2026-06-15T11:00:00Z",
        "is_default": isDefault, "default_org_member_roles": [String](),
    ])
}

/// A service whose every closure fails; tests replace the ones they use
/// (every field is a `var`).
func makeService(_ configure: (inout AgentSettingsService) -> Void = { _ in }) -> AgentSettingsService {
    var service = AgentSettingsService(
        organizations: { [] },
        memberOrganizationIDs: { [] },
        permissions: { AgentSettingsPermissions(editDeploymentConfig: false, anyChatModelConfig: false) },
        preferences: { throw StubFailure() },
        updatePreferences: { _ in throw StubFailure() },
        customPrompt: { throw StubFailure() },
        updateCustomPrompt: { _ in throw StubFailure() },
        chatModels: { _ in throw StubFailure() },
        personalOverrides: { _ in throw StubFailure() },
        updatePersonalOverride: { _, _, _ in throw StubFailure() },
        compactionThresholds: { throw StubFailure() },
        updateCompactionThreshold: { _, _ in throw StubFailure() },
        deleteCompactionThreshold: { _ in throw StubFailure() },
        organizationModelOverrides: { _ in throw StubFailure() },
        providerKeys: { [] },
        saveProviderKey: { _, _ in throw StubFailure() },
        removeProviderKey: { _ in throw StubFailure() },
        mcpServers: { _ in throw StubFailure() },
        disconnectMCPServer: { _ in throw StubFailure() },
        mcpConnectSession: { _, _ in throw StubFailure() },
        personalSkills: SkillsScope(
            list: { [] },
            detail: { _ in throw StubFailure() },
            create: { _ in throw StubFailure() },
            update: { _, _ in throw StubFailure() },
            remove: { _ in throw StubFailure() }
        ),
        organizationSkills: { _ in throw StubFailure() },
        organizationSkill: { _, _ in throw StubFailure() },
        skillPreferences: { _ in throw StubFailure() },
        updateSkillPreferences: { _, _ in throw StubFailure() }
    )
    configure(&service)
    return service
}
