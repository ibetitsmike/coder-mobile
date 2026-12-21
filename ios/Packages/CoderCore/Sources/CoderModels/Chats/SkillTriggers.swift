import Foundation

// Port of the "/" menu's pure logic (docs/07 section 3.13):
// `AP/utils/skills.ts` (`parseSkillTrigger`, `isSkillTriggerToken`,
// `filterSkillsByQuery`, `activeOrganizationSkills`), `AP/utils/skillAliases.ts`,
// `AP/utils/slashCommands.ts`, `workspaceSkillsFromChat`
// (`AP/components/ChatPageContent.tsx:91-116`) and the project usability
// helpers of `api/queries/chatProjectSkills.ts`.

/// A skill as the menu knows it: `{name, description}`.
public struct SkillSummary: Hashable, Sendable {
    public var name: String
    public var description: String

    public init(name: String, description: String) {
        self.name = name
        self.description = description
    }

    public init(_ metadata: SkillMetadata) {
        self.init(name: metadata.name, description: metadata.description)
    }
}

/// `SkillSourceList`: nil skills while the source's list is still unknown.
public struct SkillSourceList: Hashable, Sendable {
    public var source: ChatSkillSource
    public var skills: [SkillSummary]?

    public init(source: ChatSkillSource, skills: [SkillSummary]?) {
        self.source = source
        self.skills = skills
    }
}

/// `SkillTrigger`. The qualified alias stays searchable even when the
/// displayed trigger is bare.
public struct SkillTrigger: Hashable, Sendable {
    public var source: ChatSkillSource
    public var name: String
    public var description: String
    public var triggerText: String
    public var altTriggerText: String

    public init(source: ChatSkillSource, name: String, description: String, triggerText: String, altTriggerText: String) {
        self.source = source
        self.name = name
        self.description = description
        self.triggerText = triggerText
        self.altTriggerText = altTriggerText
    }
}

/// `getSkillAlias`: the source-qualified alias, such as `/project/triage`.
public func skillAlias(source: ChatSkillSource, name: String) -> String {
    "/\(source.rawValue)/\(name)"
}

/// `resolveSkillTriggers`: workspace skills and names in more than one
/// source are qualified, as is every trigger while any list is unknown.
public func resolveSkillTriggers(_ lists: [SkillSourceList]) -> [SkillTrigger] {
    let hasUnknownList = lists.contains { $0.skills == nil }
    var sourceCountByName: [String: Int] = [:]
    for list in lists {
        for name in Set((list.skills ?? []).map(\.name)) {
            sourceCountByName[name, default: 0] += 1
        }
    }
    return lists.flatMap { list in
        (list.skills ?? []).map { skill in
            let qualified = skillAlias(source: list.source, name: skill.name)
            let isQualified = list.source == .workspace || hasUnknownList || (sourceCountByName[skill.name] ?? 0) > 1
            return SkillTrigger(
                source: list.source,
                name: skill.name,
                description: skill.description,
                triggerText: isQualified ? qualified : "/\(skill.name)",
                altTriggerText: qualified
            )
        }
    }
}

/// `SkillTriggerMatch`. `slashOffset` counts characters from the start of
/// the line prefix.
public struct SkillTriggerMatch: Hashable, Sendable {
    public var slashOffset: Int
    public var query: String

    public init(slashOffset: Int, query: String) {
        self.slashOffset = slashOffset
        self.query = query
    }
}

/// `parseSkillTrigger` (`/(?:^|\s)\/(\S*)$/`): the trailing run of
/// non-whitespace must start with the slash.
public func parseSkillTrigger(_ linePrefix: String) -> SkillTriggerMatch? {
    let run = linePrefix.reversed().prefix { !$0.isWhitespace }
    guard run.last == "/" else { return nil }
    let token = String(run.reversed())
    return SkillTriggerMatch(slashOffset: linePrefix.count - token.count, query: String(token.dropFirst()))
}

/// `isSkillTriggerToken` (`/^\/\S*$/`).
public func isSkillTriggerToken(_ token: String) -> Bool {
    token.first == "/" && !token.contains { $0.isWhitespace }
}


/// What `filterSkillsByQuery` searches. An empty trigger text stands for the
/// web's missing one.
public protocol SkillSearchable {
    var name: String { get }
    var description: String { get }
    var triggerText: String { get }
    var altTriggerText: String { get }
}

extension SkillTrigger: SkillSearchable {}

/// `filterSkillsByQuery`: an empty query sorts by name; otherwise rank 0 is
/// a name or trigger prefix match, rank 1 a substring match on those, rank 2
/// a description match, each rank sorted by name.
public func filterSkillsByQuery<T: SkillSearchable>(_ skills: [T], query: String) -> [T] {
    let english = Locale(identifier: "en_US")
    let normalizedQuery = query.lowercased(with: english)
    let indexed = Array(skills.enumerated())
    guard !normalizedQuery.isEmpty else {
        return indexed.sorted { lhs, rhs in
            let order = localeCompare(lhs.element.name, rhs.element.name)
            return order == 0 ? lhs.offset < rhs.offset : order < 0
        }.map(\.element)
    }
    func searchable(_ trigger: String) -> String {
        (trigger.hasPrefix("/") ? String(trigger.dropFirst()) : trigger).lowercased(with: english)
    }
    var ranked: [(skill: T, rank: Int, index: Int)] = []
    for (index, skill) in indexed {
        let name = skill.name.lowercased(with: english)
        let triggers = [searchable(skill.triggerText), searchable(skill.altTriggerText)].filter { !$0.isEmpty }
        let description = skill.description.lowercased(with: english)
        let rank: Int? = if name.hasPrefix(normalizedQuery) || triggers.contains(where: { $0.hasPrefix(normalizedQuery) }) {
            0
        } else if name.contains(normalizedQuery) || triggers.contains(where: { $0.contains(normalizedQuery) }) {
            1
        } else if description.contains(normalizedQuery) {
            2
        } else {
            nil
        }
        if let rank { ranked.append((skill, rank, index)) }
    }
    return ranked.sorted { lhs, rhs in
        if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
        let order = localeCompare(lhs.skill.name, rhs.skill.name)
        return order == 0 ? lhs.index < rhs.index : order < 0
    }.map(\.skill)
}

/// `ChatSlashCommand`: a built-in command of the "/" menu, intercepted at
/// submit instead of sent. `CHAT_SLASH_COMMANDS` order.
public enum ChatSlashCommand: String, CaseIterable, Hashable, Sendable {
    case compact
    case clear

    /// `chatSlashCommandTriggerText`.
    public var triggerText: String { "/\(rawValue)" }
}

/// `ChatSlashCommandResolution`.
public enum ChatSlashCommandAvailability: Hashable, Sendable {
    case pending
    case available
    case unavailable
}

/// `resolveChatSlashCommandAvailability`: a skill from any source with the
/// command's name makes it unavailable; pending until every list is known.
public func chatSlashCommandAvailability(_ command: ChatSlashCommand, skillLists: [SkillSourceList]) -> ChatSlashCommandAvailability {
    if skillLists.contains(where: { $0.skills == nil }) { return .pending }
    let isShadowed = skillLists.contains { list in
        list.skills?.contains { $0.name == command.rawValue } ?? false
    }
    return isShadowed ? .unavailable : .available
}

/// `activeOrganizationSkills`: the organization skills that load into the
/// member's chats. A list with enabled skills stays nil until the
/// preferences load.
public func activeOrganizationSkills(
    _ skills: [SkillMetadata]?,
    preferences: OrganizationSkillPreferences?
) -> [SkillMetadata]? {
    guard let enabled = skills?.filter(\.enabled) else { return nil }
    if enabled.isEmpty { return enabled }
    guard let preferences else { return nil }
    if !preferences.membersCanDisableSkills { return enabled }
    if preferences.allSkillsDisabled { return [] }
    return enabled.filter { !preferences.disabledSkillIDs.contains($0.id) }
}

/// `workspaceSkillsFromChat`: the chat's pinned skills with status `ok`,
/// first wins on duplicate names. Nil only while the chat is unresolved.
public func workspaceSkillsFromChat(_ chat: Chat?) -> [SkillSummary]? {
    guard let chat else { return nil }
    var skills: [SkillSummary] = []
    var seen: Set<String> = []
    for resource in chat.context?.resources ?? [] {
        let name = resource.skillName ?? ""
        guard resource.kind == .skill, resource.status == .ok, !seen.contains(name) else { continue }
        seen.insert(name)
        skills.append(SkillSummary(name: name, description: resource.skillDescription ?? ""))
    }
    return skills
}

/// `ChatProjectUsability`: whether chatd loads a chat project's skills for
/// the caller. Unknown while the caller's project list is unsettled.
public enum ChatProjectUsability: Hashable, Sendable {
    case usable
    case unusable
    case unknown
}

/// `usableChatProjectSkills`.
public func usableChatProjectSkills<T>(_ usability: ChatProjectUsability, _ skills: [T]?) -> [T]? {
    switch usability {
    case .unknown: nil
    case .usable: skills
    case .unusable: []
    }
}

// MARK: Project actions

extension SkillMetadata {
    /// `skillActionLabel` (`ProjectSkillActions.tsx:21-22`).
    public var actionLabel: String { displayName.isEmpty ? name : displayName }
}

/// `MAX_INLINE_ACTIONS` (`ProjectSkillActions.tsx:19`).
public let maxInlineProjectActions = 3

/// The actions `ProjectSkillActions` offers (`ProjectSkillActions.tsx:57-61`):
/// enabled action skills, sorted by label.
public func projectSkillActions(_ skills: [SkillMetadata]) -> [SkillMetadata] {
    skills.enumerated()
        .filter { $0.element.enabled && $0.element.action }
        .sorted { lhs, rhs in
            let order = localeCompare(lhs.element.actionLabel, rhs.element.actionLabel)
            return order == 0 ? lhs.offset < rhs.offset : order < 0
        }
        .map(\.element)
}
