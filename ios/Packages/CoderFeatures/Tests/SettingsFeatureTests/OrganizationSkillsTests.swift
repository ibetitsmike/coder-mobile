import CoderModels
import Foundation
import QueryCache
import SkillsKit
import Testing
@testable import SettingsFeature

private actor SavedPreferences {
    private(set) var value: OrganizationSkillPreferences

    init(_ value: OrganizationSkillPreferences) { self.value = value }

    func set(_ next: OrganizationSkillPreferences) { value = next }
}

@MainActor
@Suite("Organization skills (docs/06 section 9.3)")
struct OrganizationSkillsTests {
    func skill(_ id: String, enabled: Bool = true) throws -> SkillMetadata {
        try decodeJSON(SkillMetadata.self, [
            "id": id, "name": id, "description": "", "enabled": enabled, "display_name": "", "action": false,
            "model_invocable": true, "created_at": "2026-06-15T11:00:00Z", "updated_at": "2026-06-15T11:00:00Z",
        ])
    }

    func makeModel(
        organizations: [Organization],
        memberIDs: [String],
        skills: [String: [SkillMetadata]],
        preferences: OrganizationSkillPreferences,
        fetched: CallLog = CallLog(),
        update: @escaping @Sendable (String, UpdateOrganizationSkillPreferencesRequest) async throws -> OrganizationSkillPreferences = { _, _ in
            throw StubFailure()
        }
    ) async -> OrganizationSkillsModel {
        let cache = QueryCache(sleep: { _ in })
        cache.observe(QueryDefinition(key: .organizations) { organizations })
        let model = OrganizationSkillsModel(cache: cache, service: makeService {
            $0.memberOrganizationIDs = { memberIDs }
            $0.organizationSkills = { id in
                fetched.append(id)
                guard let list = skills[id] else { throw StubFailure() }
                return list
            }
            // A failed write reads them again, which must not bring back what an earlier write replaced.
            let saved = SavedPreferences(preferences)
            $0.skillPreferences = { _ in await saved.value }
            $0.updateSkillPreferences = { id, request in
                let response = try await update(id, request)
                await saved.set(response)
                return response
            }
        })
        await until { cache.data(.organizations, as: [Organization].self) != nil }
        model.start()
        await until { model.memberOrganizationIDs != nil && model.selectedOrganization.map { model.preferences != nil && model.skillsError == nil && cache.data(.organizationSkills(organizationID: $0.id), as: [SkillMetadata].self) != nil } ?? true }
        return model
    }

    @Test("Every member organization is listed by label, defaulting to the default one, and only the selected one's skills load")
    func lazyLoading() async throws {
        let organizations = try [
            organization("a", name: "Gamma"), organization("b", name: "Beta", isDefault: true),
            organization("c", name: "alpha"), organization("d", name: "Delta"),
        ]
        let fetched = CallLog()
        let model = await makeModel(
            organizations: organizations,
            memberIDs: ["a", "b", "c"],
            skills: try ["a": [skill("one")], "b": [skill("two")], "c": [skill("off", enabled: false)], "d": [skill("x")]],
            preferences: OrganizationSkillPreferences(membersCanDisableSkills: false, allSkillsDisabled: false, disabledSkillIDs: []),
            fetched: fetched
        )
        #expect(model.pickerOrganizations.map(\.id) == ["c", "b", "a"])
        #expect(model.selectedOrganization?.id == "b")
        #expect(model.showsOrganizationPicker)
        #expect(fetched.calls == ["b"])
        #expect(model.tableDescription == "Read-only skills available to you. Ask an organization admin to change them.")
        #expect(model.editablePreferences == nil)

        // An organization with no enabled skill stays listed and shows its empty list.
        model.selectOrganization("c")
        await until { fetched.calls == ["b", "c"] && model.preferences != nil }
        #expect(model.pickerOrganizations.map(\.id) == ["c", "b", "a"])
        #expect(model.skillsError == nil)
        let list = model.list(for: try #require(model.selectedOrganization))
        await list.load()
        #expect(list.skills.isEmpty)
    }

    @Test("A single member organization shows no picker, and none shows no organization section")
    func singleAndNone() async throws {
        let single = await makeModel(
            organizations: try [organization("a", name: "Alpha"), organization("b", name: "Beta")],
            memberIDs: ["a"],
            skills: ["a": []],
            preferences: OrganizationSkillPreferences(membersCanDisableSkills: false, allSkillsDisabled: false, disabledSkillIDs: [])
        )
        #expect(single.selectedOrganization?.id == "a")
        #expect(!single.showsOrganizationPicker)
        let none = await makeModel(
            organizations: try [organization("a", name: "Alpha")],
            memberIDs: [],
            skills: [:],
            preferences: OrganizationSkillPreferences(membersCanDisableSkills: false, allSkillsDisabled: false, disabledSkillIDs: [])
        )
        #expect(none.selectedOrganization == nil)
    }

    @Test("The read-only table lists enabled skills only and exports as {organization}-skills.zip")
    func readOnlyList() async throws {
        let model = await makeModel(
            organizations: try [organization("a", name: "alpha", isDefault: true)],
            memberIDs: ["a"],
            skills: try ["a": [skill("one"), skill("off", enabled: false)]],
            preferences: OrganizationSkillPreferences(membersCanDisableSkills: false, allSkillsDisabled: false, disabledSkillIDs: [])
        )
        let list = try #require(model.selectedOrganization.map(model.list(for:)))
        await list.load()
        #expect(list.skills.map(\.name) == ["one"])
        #expect(!list.canEdit)
        #expect(list.makeEditor(for: list.skills[0]).title == "View organization skill")
    }

    @Test("Preference writes run in order, each response replaces the cache, and a failure names the skill")
    func preferenceWrites() async throws {
        let log = CallLog()
        let model = await makeModel(
            organizations: try [organization("a", name: "Alpha", isDefault: true)],
            memberIDs: ["a"],
            skills: try ["a": [skill("one"), skill("two")]],
            preferences: OrganizationSkillPreferences(membersCanDisableSkills: true, allSkillsDisabled: false, disabledSkillIDs: []),
            update: { _, request in
                let entry = request.allSkillsDisabled.map { "all=\($0)" }
                    ?? request.skills.map { $0.map { "\($0.key)=\($0.value)" }.joined() } ?? ""
                log.append(entry)
                if request.skills?["two"] != nil { throw StubFailure() }
                return OrganizationSkillPreferences(membersCanDisableSkills: true, allSkillsDisabled: false, disabledSkillIDs: ["one"])
            }
        )
        let one = try skill("one")
        let two = try skill("two")
        #expect(model.tableDescription.hasPrefix("Skills available to you. Turn off"))

        model.setSkillOn(one, false)
        #expect(!model.isSkillOn(one))
        #expect(model.isSkillLocked(one))
        model.setSkillOn(two, false)
        await model.settle()

        #expect(log.calls == ["one=false", "two=false"])
        #expect(model.preferences?.disabledSkillIDs == ["one"])
        #expect(model.toast?.text == "Failed to update two.")
        #expect(model.pendingSkills.isEmpty)
    }

    @Test("The master switch sends all_skills_disabled and locks the per-skill switches while off")
    func masterSwitch() async throws {
        let log = CallLog()
        let model = await makeModel(
            organizations: try [organization("a", isDefault: true)],
            memberIDs: ["a"],
            skills: try ["a": [skill("one")]],
            preferences: OrganizationSkillPreferences(membersCanDisableSkills: true, allSkillsDisabled: false, disabledSkillIDs: []),
            update: { _, request in
                log.append("all=\(request.allSkillsDisabled.map(String.init) ?? "nil")")
                return OrganizationSkillPreferences(membersCanDisableSkills: true, allSkillsDisabled: true, disabledSkillIDs: [])
            }
        )
        model.setUsesOrganizationSkills(false)
        #expect(!model.usesOrganizationSkills)
        #expect(model.isMasterSwitchDisabled)
        await model.settle()
        #expect(log.calls == ["all=true"])
        #expect(model.isSkillLocked(try skill("one")))
        #expect(model.isSkillOn(try skill("one")))
    }
}
