import Foundation
import Testing
@testable import CoderModels

// Cases ported from site/src/pages/AgentsPage/utils/skills.test.ts
// (filterSkillsByQuery, skill slash triggers, activeOrganizationSkills),
// utils/skillAliases.test.ts, utils/slashCommands.test.ts and the
// workspaceSkillsFromChat block of components/ChatPageContent.test.tsx.

private let now = "2026-05-08T00:00:00Z"

/// The TS `skill(name, description, index)` helper.
private func skill(_ name: String, _ description: String, _ index: Int, enabled: Bool = true) -> SkillMetadata {
    let object: [String: Any] = [
        "id": "skill-\(index)",
        "name": name,
        "description": description,
        "enabled": enabled,
        "action": false,
        "display_name": "",
        "model_invocable": true,
        "created_at": now,
        "updated_at": now,
    ]
    return decode(SkillMetadata.self, object)
}

/// A searchable item the TS tests write as an object literal; a missing
/// `triggerText` or `altTriggerText` is "".
struct SkillSearchItem: SkillSearchable, Equatable {
    var name: String
    var description: String
    var triggerText: String = ""
    var altTriggerText: String = ""
}

private func searchable(_ metadata: SkillMetadata) -> SkillSearchItem {
    SkillSearchItem(name: metadata.name, description: metadata.description)
}

private func list(_ source: ChatSkillSource, _ names: [String]?) -> SkillSourceList {
    SkillSourceList(source: source, skills: names?.map { SkillSummary(name: $0, description: "") })
}

/// Decodes a `Chat` from the TS mock's JSON shape plus `extra`.
private func makeChat(extra: [String: Any] = [:]) -> Chat {
    var object: [String: Any] = [
        "id": "chat-1",
        "organization_id": "6f1c2a0e-0000-4000-8000-0000000000a0",
        "owner_id": "me",
        "last_model_config_id": "",
        "title": "Chat",
        "title_source": "generated",
        "title_updated_at": now,
        "status": "waiting",
        "created_at": now,
        "updated_at": now,
        "archived": false,
        "shared": false,
        "pin_order": 0,
        "mcp_server_ids": [],
        "labels": [:],
        "has_unread": false,
        "client_type": "ui",
        "children": [],
        "diff_statuses": [],
    ]
    object.merge(extra) { $1 }
    return decode(Chat.self, object)
}

private func decode<T: Decodable>(_ type: T.Type, _ object: [String: Any]) -> T {
    let data = try! JSONSerialization.data(withJSONObject: object)
    return try! JSONDecoder().decode(T.self, from: data)
}

// The TS mocks from testHelpers/skills.ts, with their exact ids and fields.
private func mockSkill(id: String, name: String, description: String, enabled: Bool = true) -> SkillMetadata {
    let object: [String: Any] = [
        "id": id,
        "name": name,
        "description": description,
        "enabled": enabled,
        "action": false,
        "display_name": "",
        "model_invocable": true,
        "created_at": now,
        "updated_at": now,
    ]
    return decode(SkillMetadata.self, object)
}

private let mockReviewer = mockSkill(
    id: "skill-reviewer",
    name: "reviewer",
    description: "Review changed files and suggest fixes."
)
private let mockDocs = mockSkill(
    id: "skill-docs",
    name: "docs",
    description: "Draft docs for user-facing behavior."
)
private let mockDisabledSkill = mockSkill(
    id: "skill-legacy-review",
    name: "legacy-review",
    description: "Older review checklist kept for reference.",
    enabled: false
)
private let mockOrganizationSkillPreferences = OrganizationSkillPreferences(
    membersCanDisableSkills: false,
    allSkillsDisabled: false,
    disabledSkillIDs: []
)

@Suite("filterSkillsByQuery")
struct FilterSkillsByQueryTests {
    let skills = [
        skill("deploy", "Ship reviewed production changes", 0),
        skill("reviewer", "Review changed files", 1),
        skill("docs", "Draft deployment docs", 2),
        skill("api-review", "Review API changes", 3),
    ].map(searchable)

    @Test("sorts unfiltered skills by name")
    func sortsUnfiltered() {
        #expect(filterSkillsByQuery(skills, query: "").map(\.name) == ["api-review", "deploy", "docs", "reviewer"])
    }

    @Test("matches trigger text")
    func matchesTriggerText() {
        let items = [
            SkillSearchItem(name: "reviewer", description: "Review changed files", triggerText: "/reviewer"),
            SkillSearchItem(name: "test-runner", description: "Run tests", triggerText: "/workspace/test-runner"),
        ]
        #expect(filterSkillsByQuery(items, query: "workspace/t").map(\.triggerText) == ["/workspace/test-runner"])
    }

    @Test("ranks prefix, name substring, then description matches")
    func ranksPrefixNameSubstringThenDescription() {
        #expect(filterSkillsByQuery(skills, query: "rev").map(\.name) == ["reviewer", "api-review", "deploy"])
    }

    @Test("matches names and descriptions case-insensitively")
    func matchesCaseInsensitively() {
        let mixedCaseSkills = [
            skill("deploy-bot", "Ship Changes", 0),
            skill("docs", "Review docs", 1),
        ].map(searchable)

        #expect(filterSkillsByQuery(mixedCaseSkills, query: "DEP").map(\.name) == ["deploy-bot"])
        #expect(filterSkillsByQuery(mixedCaseSkills, query: "changes").map(\.name) == ["deploy-bot"])
    }

    @Test("matches the alternate qualified trigger of a bare item")
    func matchesAlternateQualifiedTrigger() {
        let items = [
            SkillSearchItem(
                name: "reviewer",
                description: "Review changed files",
                triggerText: "/reviewer",
                altTriggerText: "/personal/reviewer"
            ),
        ]
        #expect(filterSkillsByQuery(items, query: "personal/rev").map(\.name) == ["reviewer"])
    }
}

@Suite("skill slash triggers")
struct SkillSlashTriggerTests {
    @Test("parses trigger text at line start or after whitespace")
    func parses() {
        #expect(parseSkillTrigger("/rev") == SkillTriggerMatch(slashOffset: 0, query: "rev"))
        #expect(parseSkillTrigger("ask /docs") == SkillTriggerMatch(slashOffset: 4, query: "docs"))
    }

    @Test("rejects mid-token slash triggers")
    func rejectsMidToken() {
        #expect(parseSkillTrigger("https://") == nil)
    }

    @Test("validates replacement trigger tokens")
    func validatesReplacementTriggerTokens() {
        #expect(isSkillTriggerToken("/rev"))
        #expect(!isSkillTriggerToken("/bad token"))
    }
}

@Suite("activeOrganizationSkills")
struct ActiveOrganizationSkillsTests {
    let skills = [mockReviewer, mockDocs, mockDisabledSkill]
    let optedOutOfReviewerPreferences = OrganizationSkillPreferences(
        membersCanDisableSkills: false,
        allSkillsDisabled: false,
        disabledSkillIDs: [mockReviewer.id]
    )

    @Test("ignores choices while the setting is off")
    func ignoresChoicesWhileSettingIsOff() {
        let preferences = OrganizationSkillPreferences(
            membersCanDisableSkills: optedOutOfReviewerPreferences.membersCanDisableSkills,
            allSkillsDisabled: true,
            disabledSkillIDs: optedOutOfReviewerPreferences.disabledSkillIDs
        )
        #expect(activeOrganizationSkills(skills, preferences: preferences) == [mockReviewer, mockDocs])
    }

    @Test("drops opted-out skills")
    func dropsOptedOutSkills() {
        let preferences = OrganizationSkillPreferences(
            membersCanDisableSkills: true,
            allSkillsDisabled: optedOutOfReviewerPreferences.allSkillsDisabled,
            disabledSkillIDs: optedOutOfReviewerPreferences.disabledSkillIDs
        )
        #expect(activeOrganizationSkills(skills, preferences: preferences) == [mockDocs])
    }

    @Test("drops every skill with the master switch")
    func dropsEverySkillWithMasterSwitch() {
        let preferences = OrganizationSkillPreferences(
            membersCanDisableSkills: true,
            allSkillsDisabled: true,
            disabledSkillIDs: mockOrganizationSkillPreferences.disabledSkillIDs
        )
        #expect(activeOrganizationSkills(skills, preferences: preferences) == [])
    }

    @Test("stays unknown until both requests load")
    func staysUnknownUntilBothRequestsLoad() {
        #expect(activeOrganizationSkills(nil, preferences: mockOrganizationSkillPreferences) == nil)
        #expect(activeOrganizationSkills(skills, preferences: nil) == nil)
    }

    @Test("resolves a list without enabled skills before the preferences load")
    func resolvesListWithoutEnabledSkillsBeforePreferencesLoad() {
        #expect(activeOrganizationSkills([mockDisabledSkill], preferences: nil) == [])
    }
}

@Suite("resolveSkillTriggers")
struct SkillAliasesTests {
    /// The TS test's `triggersFor` helper: personal, org, project, workspace in
    /// that order, with only names mattering.
    func triggersFor(
        personal: [String]? = nil,
        org: [String]? = nil,
        project: [String]? = nil,
        workspace: [String]? = nil
    ) -> [String] {
        resolveSkillTriggers([
            list(.personal, personal),
            list(.org, org),
            // Only chats in a project have project skills, so default to none.
            list(.project, project ?? []),
            list(.workspace, workspace),
        ]).map(\.triggerText)
    }

    @Test("keeps names unique to one source bare, except workspace")
    func keepsUniqueNamesBareExceptWorkspace() {
        #expect(
            triggersFor(personal: ["review"], org: ["deploy"], workspace: ["test"])
                == ["/review", "/deploy", "/workspace/test"]
        )
    }

    @Test("qualifies a personal and organization collision in both")
    func qualifiesPersonalOrgCollision() {
        #expect(
            triggersFor(personal: ["review"], org: ["review", "deploy"], workspace: [])
                == ["/personal/review", "/org/review", "/deploy"]
        )
    }

    @Test("qualifies an organization and workspace collision")
    func qualifiesOrgWorkspaceCollision() {
        #expect(
            triggersFor(personal: ["plan"], org: ["test"], workspace: ["test"])
                == ["/plan", "/org/test", "/workspace/test"]
        )
    }

    @Test("qualifies a name found in every source")
    func qualifiesNameInEverySource() {
        #expect(
            triggersFor(personal: ["review"], org: ["review"], workspace: ["review"])
                == ["/personal/review", "/org/review", "/workspace/review"]
        )
    }

    @Test("keeps project names bare unless another source has them")
    func keepsProjectNamesBareUnlessCollision() {
        #expect(
            triggersFor(personal: ["review"], org: [], project: ["review", "deploy"], workspace: [])
                == ["/personal/review", "/project/review", "/deploy"]
        )
    }

    @Test("keeps triggers qualified while a list is unknown")
    func keepsTriggersQualifiedWhileListUnknown() {
        #expect(
            triggersFor(personal: ["review"], workspace: ["test"])
                == ["/personal/review", "/workspace/test"]
        )
    }

    @Test("keeps the qualified alias searchable for bare triggers")
    func keepsQualifiedAliasSearchable() {
        #expect(
            resolveSkillTriggers([
                SkillSourceList(source: .org, skills: [SkillSummary(name: "deploy", description: "deploy description")]),
                list(.personal, []),
            ]) == [
                SkillTrigger(
                    source: .org,
                    name: "deploy",
                    description: "deploy description",
                    triggerText: "/deploy",
                    altTriggerText: "/org/deploy"
                ),
            ]
        )
    }
}

@Suite("resolveChatSlashCommandAvailability")
struct SlashCommandsTests {
    func skillLists(
        _ personal: [String]?,
        _ org: [String]?,
        _ workspace: [String]?
    ) -> [SkillSourceList] {
        [list(.personal, personal), list(.org, org), list(.workspace, workspace)]
    }

    @Test("stays pending until every skill source resolves")
    func staysPendingUntilEverySourceResolves() {
        #expect(chatSlashCommandAvailability(.compact, skillLists: skillLists(nil, [], [])) == .pending)
        #expect(chatSlashCommandAvailability(.compact, skillLists: skillLists([], nil, [])) == .pending)
        #expect(chatSlashCommandAvailability(.compact, skillLists: skillLists([], [], nil)) == .pending)
    }

    @Test("is unavailable when any skill source defines the command")
    func unavailableWhenAnySourceDefinesCommand() {
        #expect(chatSlashCommandAvailability(.compact, skillLists: skillLists(["compact"], [], [])) == .unavailable)
        #expect(chatSlashCommandAvailability(.compact, skillLists: skillLists([], ["compact"], [])) == .unavailable)
        #expect(chatSlashCommandAvailability(.compact, skillLists: skillLists([], [], ["compact"])) == .unavailable)
    }

    @Test("resolves clear availability and skill collisions")
    func resolvesClearAvailabilityAndCollisions() {
        #expect(chatSlashCommandAvailability(.clear, skillLists: skillLists(nil, [], [])) == .pending)
        #expect(chatSlashCommandAvailability(.clear, skillLists: skillLists([], ["clear"], [])) == .unavailable)
        #expect(chatSlashCommandAvailability(.clear, skillLists: skillLists(["review"], ["lint"], ["test"])) == .available)
    }

    @Test("is available when every skill source resolves without a collision")
    func availableWhenEverySourceResolvesWithoutCollision() {
        #expect(chatSlashCommandAvailability(.compact, skillLists: skillLists(["review"], ["lint"], ["test"])) == .available)
    }
}

@Suite("workspaceSkillsFromChat")
struct WorkspaceSkillsFromChatTests {
    func skillResource(_ name: String, overrides: [String: Any] = [:]) -> [String: Any] {
        var object: [String: Any] = [
            "source": "/workspace/.agents/skills/\(name)",
            "kind": "skill",
            "size_bytes": 128,
            "skill_name": name,
            "skill_description": "\(name) description",
            "status": "ok",
        ]
        for (key, value) in overrides { object[key] = value }
        return object
    }

    func instructionResource() -> [String: Any] {
        [
            "source": "/workspace/AGENTS.md",
            "kind": "instruction_file",
            "size_bytes": 64,
            "status": "ok",
        ]
    }

    func chatWithContext(_ context: [String: Any]?) -> Chat {
        guard let context else { return makeChat() }
        return makeChat(extra: ["context": context])
    }

    @Test("returns undefined while the chat detail is unresolved")
    func returnsUndefinedWhileUnresolved() {
        #expect(workspaceSkillsFromChat(nil) == nil)
    }

    @Test("returns an empty authoritative list for a resolved unpinned chat")
    func returnsEmptyListForResolvedUnpinnedChat() {
        #expect(workspaceSkillsFromChat(chatWithContext(nil)) == [])
        #expect(workspaceSkillsFromChat(chatWithContext(["dirty": false])) == [])
    }

    @Test("maps healthy skill resources to workspace skills")
    func mapsHealthySkillResources() {
        let chat = chatWithContext([
            "dirty": false,
            "resources": [
                instructionResource(),
                skillResource("reviewer"),
                skillResource("docs"),
            ],
        ])
        #expect(
            workspaceSkillsFromChat(chat)
                == [
                    SkillSummary(name: "reviewer", description: "reviewer description"),
                    SkillSummary(name: "docs", description: "docs description"),
                ]
        )
    }

    @Test("keeps the first resource for duplicate skill names, matching read_skill")
    func keepsFirstResourceForDuplicates() {
        let chat = chatWithContext([
            "dirty": false,
            "resources": [
                skillResource("reviewer"),
                skillResource("reviewer", overrides: [
                    "source": "/workspace/other/skills/reviewer",
                    "skill_description": "shadowed duplicate",
                ]),
            ],
        ])
        #expect(
            workspaceSkillsFromChat(chat) == [SkillSummary(name: "reviewer", description: "reviewer description")]
        )
    }

    @Test("omits non-ok skill resources")
    func omitsNonOkSkillResources() {
        let chat = chatWithContext([
            "dirty": true,
            "resources": [
                skillResource("reviewer"),
                skillResource("broken", overrides: ["status": "unreadable", "skill_name": ""]),
            ],
        ])
        #expect(
            workspaceSkillsFromChat(chat) == [SkillSummary(name: "reviewer", description: "reviewer description")]
        )
    }

    @Test("returns an empty authoritative list when pinned context has no skills")
    func returnsEmptyListWhenPinnedContextHasNoSkills() {
        let chat = chatWithContext(["dirty": false, "resources": [instructionResource()]])
        #expect(workspaceSkillsFromChat(chat) == [])
    }
}

/// The mock list of `ProjectSkillActions.test.tsx`: "audit" and "check"
/// sort first, so either would take an inline slot if non-action or
/// disabled skills were offered.
private func actionSkill(_ name: String, action: Bool = true, enabled: Bool = true, displayName: String = "") -> SkillMetadata {
    var skill = skill(name, "", 0, enabled: enabled)
    skill.id = "skill-\(name)"
    skill.action = action
    skill.displayName = displayName
    return skill
}

private let mockActionSkills = [
    actionSkill("triage"),
    actionSkill("audit", action: false),
    actionSkill("review"),
    actionSkill("check", enabled: false),
    actionSkill("release"),
    actionSkill("lint"),
    actionSkill("deploy"),
]

@Suite("projectSkillActions")
struct ProjectSkillActionsTests {
    @Test("offers enabled action skills sorted by name")
    func sortsEnabledActionsByName() {
        #expect(projectSkillActions(mockActionSkills).map(\.name) == ["deploy", "lint", "release", "review", "triage"])
    }

    @Test("labels and sorts by display name but keeps the name")
    func sortsByDisplayName() {
        var skills = mockActionSkills
        skills[0].displayName = "Assess issue"
        skills[2].displayName = "Wrap up"
        let actions = projectSkillActions(skills)
        #expect(actions.map(\.actionLabel) == ["Assess issue", "deploy", "lint", "release", "Wrap up"])
        #expect(actions.map(\.name) == ["triage", "deploy", "lint", "release", "review"])
    }

    @Test("sorts case insensitively in English")
    func sortsCaseInsensitively() {
        let skills = [actionSkill("b", displayName: "beta"), actionSkill("a", displayName: "Alpha")]
        #expect(projectSkillActions(skills).map(\.name) == ["a", "b"])
    }
}
