import CoderAPI
import CoderModels
import DesignKit
import Foundation
import QueryCache

// The composer's "/" menu (docs/07 section 3.13): the skill lists of
// `AgentChatPage.tsx:308-337` and `ChatMessageInput.tsx:800-1120`, the
// trigger of `SkillsTriggerPlugin.tsx` and the built-in commands of
// `submitChatTurn.ts:138-192`.

/// An unknown project skill list keeps `/clear` and `/compact` pending, so
/// failures other than an access error retry up to three times
/// (`queries/chatProjectSkills.ts:26-29`, `123-126`).
@Sendable func retriesProjectSkills(_ failureCount: Int, _ error: any Error) -> Bool {
    failureCount < 3 && !isProjectAccessError(error)
}

func isProjectAccessError(_ error: (any Error)?) -> Bool {
    guard let status = (error as? APIError)?.status else { return false }
    return status == 403 || status == 404
}

/// `ActiveSkillsTrigger`. Offsets count characters of the whole text, which
/// the composer keeps as one run beside its chips.
struct SlashTrigger: Hashable, Sendable {
    var slashOffset: Int
    var query: String
    var caretOffset: Int
    /// The text when the trigger was read.
    var text: String
}

/// A caret position the view applies to its selection.
public struct ComposerCaretRequest: Hashable, Sendable {
    public let id = UUID()
    public var offset: Int
}

/// A text replacement the editor makes itself, with the chips it changed,
/// so one undo takes both back, as Lexical's history does for a menu pick.
/// Setting the text view's text would clear its undo stack instead.
public struct ComposerUndoableEdit: Hashable, Sendable {
    public let id = UUID()
    /// The text the edit applies to.
    var textBefore: String
    /// In characters.
    var range: Range<Int>
    var replacement: String
    var chipsBefore: [ComposerChip]
    var chipsAfter: [ComposerChip]
}

/// `SkillMenuItem`: a built-in command or a skill trigger.
public struct SlashMenuItem: Hashable, Sendable, SkillSearchable {
    public enum Kind: Hashable, Sendable {
        case command(ChatSlashCommand)
        case skill(ChatSkillSource)
    }

    public var kind: Kind
    public var name: String
    public var description: String
    public var triggerText: String
    public var altTriggerText: String

    /// `createCommandMenuItem`: a command's trigger is never qualified.
    init(command: ChatSlashCommand) {
        kind = .command(command)
        name = command.rawValue
        description = command.menuDescription
        triggerText = command.triggerText
        altTriggerText = command.triggerText
    }

    init(trigger: SkillTrigger) {
        kind = .skill(trigger.source)
        name = trigger.name
        description = trigger.description
        triggerText = trigger.triggerText
        altTriggerText = trigger.altTriggerText
    }
}

/// What `SkillsTriggerMenu` shows. Groups follow selection order.
public struct SlashMenu: Equatable, Sendable {
    public struct Group: Equatable, Sendable, Identifiable {
        public var heading: String
        public var items: [SlashMenuItem]
        public var startIndex: Int
        public var id: String { heading }
    }

    public var groups: [Group]
    public var statusRows: [String]
    public var emptyMessage: String?
    /// -1 when nothing is selectable.
    public var selectedIndex: Int
}

extension ChatSlashCommand {
    /// `COMPACT_SLASH_COMMAND` and `CLEAR_SLASH_COMMAND` (`slashCommands.ts:14-23`).
    var menuDescription: String {
        switch self {
        case .compact: L10n.string("composer.slash.compact.description")
        case .clear: L10n.string("composer.slash.clear.description")
        }
    }
}

/// `MAX_SKILL_INVOCATIONS_PER_MESSAGE` (`SkillInvocationNode.tsx:133`).
let maxSkillInvocationsPerMessage = 8

/// Thrown when a command is sent before every skill list is known, so the
/// editor gets its text back (`BuiltInCommandPendingError`).
struct BuiltInCommandPendingError: Error {}

/// The loading and error flags of the skill sources.
private struct SourceStatus {
    var isPersonalLoading = false
    var isPersonalError = false
    var isOrganizationLoading = false
    var isOrganizationError = false
    var isProjectLoading = false
    var isProjectError = false
    var isWorkspaceLoading = false

    var isLoading: Bool { isPersonalLoading || isOrganizationLoading || isProjectLoading || isWorkspaceLoading }
}

/// What the "/" menu reads and writes. The conversation composer and the
/// new chat page both host it; only the composer offers commands.
@MainActor
protocol SlashMenuHost: AnyObject {
    var text: String { get set }
    var chips: [ComposerChip] { get set }
    var caretRequest: ComposerCaretRequest? { get set }
    var undoableEdit: ComposerUndoableEdit? { get set }
    var slashTrigger: SlashTrigger? { get set }
    var slashMenuSelectedIndex: Int { get set }
    var dismissedSlashOffset: Int? { get set }
    var skillsObservedSince: Date? { get set }
    var cache: QueryCache { get }
    var slashService: ComposerSlashService { get }
    var organizationID: String? { get }
    /// The project whose skills the menu offers.
    var skillProjectID: String? { get }
    var hasSkillWorkspace: Bool { get }
    /// The workspace's skills, nil until they are known.
    var workspaceSkills: [SkillSummary]? { get }
    /// The built-in commands the menu may offer ahead of the skills.
    var slashCommands: [ChatSlashCommand] { get }
    var isInputDisabled: Bool { get }
    /// `showProjectActions`: the host offers its project's action skills.
    var offersProjectActions: Bool { get }
    /// `isLoading` of the input: a send is in flight.
    var isSendPending: Bool { get }
    func showNotice(_ text: String, style: CoderToast.Style)
    func requestFocus()
}

extension ComposerModel: SlashMenuHost {
    var slashService: ComposerSlashService { service.slash }
    var skillProjectID: String? { chat?.projectID }
    var hasSkillWorkspace: Bool { chat?.workspaceID != nil }
    var workspaceSkills: [SkillSummary]? { workspaceSkillsFromChat(chat) ?? (hasSkillWorkspace ? nil : []) }
    /// Commands act on the whole chat, so an edit offers none
    /// (`ChatPageContent.tsx:927-929`).
    var slashCommands: [ChatSlashCommand] { target == nil ? ChatSlashCommand.allCases : [] }
    /// `ChatPageContent.tsx:909`.
    var offersProjectActions: Bool { true }
    var isSendPending: Bool { isSubmissionPending }

    /// Puts the caret at a character offset, as after typing there.
    public func requestCaret(at offset: Int) {
        caretRequest = ComposerCaretRequest(offset: offset)
    }
}

extension SlashMenuHost {
    // MARK: Skill lists

    private var projectID: String? { skillProjectID }
    private var hasProject: Bool { organizationID != nil && projectID != nil }
    private var hasWorkspace: Bool { hasSkillWorkspace }

    /// Keeps the skill lists observed while the page shows, with the 60 s
    /// stale time of `AgentChatPage.tsx:308-332`.
    func observeSlashQueries() async {
        let slash = slashService
        let staleTime = QueryOptions(staleTime: .seconds(60))
        var keys: [QueryKey] = [.userSkills]
        skillsObservedSince = Date()
        cache.observe(QueryDefinition(key: .userSkills, options: staleTime, fetch: slash.userSkills))
        if let organizationID {
            let skillsKey = QueryKey.organizationSkills(organizationID: organizationID)
            let preferencesKey = QueryKey.organizationSkillPreferences(organizationID: organizationID)
            cache.observe(QueryDefinition(key: skillsKey, options: staleTime) { try await slash.organizationSkills(organizationID) })
            cache.observe(QueryDefinition(key: preferencesKey, options: staleTime) { try await slash.skillPreferences(organizationID) })
            keys += [skillsKey, preferencesKey]
            if let projectID {
                let projectKey = QueryKey.chatProjectSkills(projectID: projectID)
                // The actions refetch on focus, since another device may
                // change them (`ProjectSkillActions.tsx:53-56`).
                let projectOptions = QueryOptions(
                    shouldRetry: retriesProjectSkills,
                    staleTime: .seconds(60),
                    refetchOnForeground: offersProjectActions
                )
                cache.observe(QueryDefinition(key: projectKey, options: projectOptions) { try await slash.projectSkills(organizationID, projectID) })
                cache.observe(QueryDefinition(key: .chatProjects, fetch: slash.projects))
                keys += [projectKey, .chatProjects]
            }
        }
        defer { keys.forEach(cache.release) }
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
    }

    /// chatd skips disabled skills, so they never offer or collide.
    private var personalSkills: [SkillMetadata]? {
        cache.data(.userSkills, as: [SkillMetadata].self)?.filter(\.enabled)
    }

    private var organizationSkillList: [SkillMetadata]? {
        guard let organizationID else { return [] }
        return activeOrganizationSkills(
            cache.data(.organizationSkills(organizationID: organizationID), as: [SkillMetadata].self),
            preferences: cache.data(.organizationSkillPreferences(organizationID: organizationID), as: OrganizationSkillPreferences.self)
        )
    }

    private var projectSkillsState: QueryState {
        cache.state(.chatProjectSkills(projectID: projectID ?? ""))
    }

    private var projectSkillsData: [SkillMetadata]? {
        guard hasProject, let projectID else { return [] }
        return cache.data(.chatProjectSkills(projectID: projectID), as: [SkillMetadata].self)?.filter(\.enabled)
    }

    /// `chatProjectUsability` (`queries/chatProjectSkills.ts:138-156`): a
    /// 403 or 404 on the skills means the caller lost the project; the
    /// project list counts once fetched this visit, or once it settled
    /// without an error.
    var projectUsability: ChatProjectUsability {
        if isProjectAccessError(projectSkillsState.error) { return .unusable }
        let state = cache.state(.chatProjects)
        let isFetchedThisVisit = if let updated = state.dataUpdatedAt, let since = skillsObservedSince { updated >= since } else { false }
        let isListCurrent = isFetchedThisVisit || (!state.isFetching && state.error == nil)
        guard let projects = cache.data(.chatProjects, as: [ChatProject].self), isListCurrent else { return .unknown }
        return projects.contains { $0.id == projectID } ? .usable : .unusable
    }

    private var projectSkillList: [SkillMetadata]? {
        hasProject ? usableChatProjectSkills(projectUsability, projectSkillsData) : []
    }

    private var workspaceSkillList: [SkillSummary]? { workspaceSkills }

    /// A list stays nil until its source loads, even after an error, which
    /// keeps triggers qualified and built-in commands hidden.
    var skillLists: [SkillSourceList] {
        [
            SkillSourceList(source: .personal, skills: personalSkills?.map(SkillSummary.init)),
            SkillSourceList(source: .org, skills: organizationSkillList?.map(SkillSummary.init)),
            SkillSourceList(source: .project, skills: projectSkillList?.map(SkillSummary.init)),
            SkillSourceList(source: .workspace, skills: workspaceSkillList),
        ]
    }

    // MARK: Menu state

    private var availableCommands: [ChatSlashCommand] {
        let lists = skillLists
        return slashCommands.filter { chatSlashCommandAvailability($0, skillLists: lists) == .available }
    }

    /// The loading and error flags of `ChatMessageInput.tsx:915-1026`.
    private var sourceStatus: SourceStatus {
        var status = SourceStatus()
        let personal = cache.state(.userSkills)
        let hasPersonalData = cache.hasData(.userSkills)
        status.isPersonalLoading = personal.isFetching && !hasPersonalData
        status.isPersonalError = personal.error != nil && !hasPersonalData
        if let organizationID, organizationSkillList == nil {
            let skills = cache.state(.organizationSkills(organizationID: organizationID))
            let preferences = cache.state(.organizationSkillPreferences(organizationID: organizationID))
            status.isOrganizationError = skills.error != nil || preferences.error != nil
            status.isOrganizationLoading = !status.isOrganizationError && (skills.isFetching || preferences.isFetching)
        }
        if hasProject {
            let usability = projectUsability
            let skills = projectSkillsState
            let projects = cache.state(.chatProjects)
            let isUnresolved = projectSkillsData == nil
            if usability != .unusable {
                status.isProjectLoading = (isUnresolved && skills.isFetching) || (usability == .unknown && projects.isFetching)
                status.isProjectError = (isUnresolved && skills.error != nil) || (usability == .unknown && projects.error != nil)
            }
        }
        status.isWorkspaceLoading = workspaceSkillList == nil
        return status
    }

    /// Unknown skills, or an empty list with a refetch in flight, keep the
    /// menu open (`ChatMessageInput.tsx:990-1001`).
    private var isResolvedEmptySkills: Bool {
        let organizationFetching = organizationID.map { cache.state(.organizationSkills(organizationID: $0)).isFetching } ?? false
        let isProjectResolvedEmpty = !hasProject || projectUsability == .unusable
            || (projectUsability == .usable && projectSkillsData?.isEmpty == true && !projectSkillsState.isFetching)
        return personalSkills?.isEmpty == true && !cache.state(.userSkills).isFetching
            && organizationSkillList?.isEmpty == true && !organizationFetching
            && isProjectResolvedEmpty
            && workspaceSkillList?.isEmpty == true
    }

    /// Without commands, "/" is plain text once every list resolves empty.
    var isSlashMenuOpen: Bool {
        slashTrigger != nil && (!availableCommands.isEmpty || !isResolvedEmptySkills)
    }

    /// The items in selection order: commands, then personal, organization,
    /// project and workspace skills.
    private var slashMenuGroups: [(heading: String, items: [SlashMenuItem])] {
        let query = slashTrigger?.query ?? ""
        let commands = filterSkillsByQuery(availableCommands.map(SlashMenuItem.init(command:)), query: query)
        let triggers = resolveSkillTriggers(skillLists)
        func items(_ source: ChatSkillSource) -> [SlashMenuItem] {
            filterSkillsByQuery(triggers.filter { $0.source == source }, query: query).map(SlashMenuItem.init(trigger:))
        }
        return [
            (L10n.string("composer.slash.group.commands"), commands),
            (L10n.string("composer.slash.group.personal"), items(.personal)),
            (L10n.string("composer.slash.group.organization"), items(.org)),
            (L10n.string("composer.slash.group.project"), items(.project)),
            (L10n.string("composer.slash.group.workspace"), items(.workspace)),
        ]
    }

    private var slashMenuItems: [SlashMenuItem] { slashMenuGroups.flatMap(\.items) }

    private func selectedSlashIndex(count: Int) -> Int {
        count == 0 ? -1 : min(slashMenuSelectedIndex, count - 1)
    }

    /// `SkillsTriggerMenu`'s groups, status rows and empty text.
    var slashMenu: SlashMenu? {
        guard isSlashMenuOpen else { return nil }
        let sourceGroups = slashMenuGroups
        var groups: [SlashMenu.Group] = []
        var next = 0
        for (heading, items) in sourceGroups {
            if !items.isEmpty { groups.append(SlashMenu.Group(heading: heading, items: items, startIndex: next)) }
            next += items.count
        }
        let status = sourceStatus
        // Indexes 1 to 4 are the personal, organization, project and
        // workspace groups.
        let personalCount = sourceGroups[1].items.count
        let organizationCount = sourceGroups[2].items.count
        let projectCount = sourceGroups[3].items.count
        let workspaceCount = sourceGroups[4].items.count
        let rows: [(Bool, String)] = [
            (status.isPersonalLoading && personalCount == 0, "composer.slash.loading.personal"),
            (status.isPersonalError && personalCount == 0, "composer.slash.error.personal"),
            (status.isOrganizationLoading && organizationCount == 0, "composer.slash.loading.organization"),
            (status.isOrganizationError && organizationCount == 0, "composer.slash.error.organization"),
            (status.isProjectLoading && projectCount == 0, "composer.slash.loading.project"),
            (status.isProjectError && projectCount == 0, "composer.slash.error.project"),
            (status.isWorkspaceLoading && workspaceCount == 0, "composer.slash.loading.workspace"),
        ]
        let statusRows = rows.filter(\.0).map { L10n.string($0.1) }
        let emptyMessage = next == 0 && statusRows.isEmpty ? slashEmptyMessage(query: slashTrigger?.query ?? "") : nil
        return SlashMenu(groups: groups, statusRows: statusRows, emptyMessage: emptyMessage, selectedIndex: selectedSlashIndex(count: next))
    }

    /// `getEmptyMessage` (`SkillsTriggerMenu.tsx:69-93`).
    private func slashEmptyMessage(query: String) -> String {
        let hasOtherSources = organizationID != nil || hasProject || hasWorkspace
        if !query.isEmpty {
            return L10n.string(hasOtherSources ? "composer.slash.empty.query" : "composer.slash.empty.queryPersonal")
        }
        var sources = [L10n.string("composer.slash.source.personal")]
        if organizationID != nil { sources.append(L10n.string("composer.slash.source.organization")) }
        if hasProject { sources.append(L10n.string("composer.slash.source.project")) }
        if hasWorkspace { sources.append(L10n.string("composer.slash.source.workspace")) }
        return L10n.format("composer.slash.empty.none", disjunction(sources))
    }

    /// `Intl.ListFormat("en-US", {type: "disjunction"})`.
    private func disjunction(_ words: [String]) -> String {
        switch words.count {
        case 0: ""
        case 1: words[0]
        case 2: L10n.format("composer.slash.or.two", words[0], words[1])
        default: L10n.format("composer.slash.or.many", words.dropLast().joined(separator: ", "), words[words.count - 1])
        }
    }

    // MARK: Trigger

    /// `refreshTrigger` (`SkillsTriggerPlugin.tsx:105-122`): reads the trigger
    /// before the caret. Nil `caret` is a range selection.
    func refreshSlashTrigger(caret: Int?) {
#if DEBUG
        let span = StreamPerfSpans.begin()
        defer { StreamPerfSpans.end("composer.slashTrigger", span) }
#endif
        guard !isInputDisabled, let caret, let trigger = Self.slashTrigger(in: text, caret: caret) else {
            dismissedSlashOffset = nil
            setSlashTrigger(nil, caret: caret)
            return
        }
        if trigger.slashOffset == dismissedSlashOffset {
            setSlashTrigger(nil, caret: caret)
            return
        }
        setSlashTrigger(trigger, caret: caret)
    }

    /// `activeTriggerFromSelection`: `parseSkillTrigger` on the line before
    /// the caret. That reads only the run of non-whitespace ending at the
    /// caret, and a line break is whitespace, so this walks back over that
    /// run alone rather than copying the text on every keystroke.
    static func slashTrigger(in text: String, caret: Int) -> SlashTrigger? {
        guard caret >= 0, let caretIndex = text.index(text.startIndex, offsetBy: caret, limitedBy: text.endIndex) else {
            return nil
        }
        var start = caretIndex
        var length = 0
        while start > text.startIndex {
            let previous = text.index(before: start)
            guard !text[previous].isWhitespace else { break }
            start = previous
            length += 1
        }
        guard start < caretIndex, text[start] == "/" else { return nil }
        let query = String(text[text.index(after: start)..<caretIndex])
        return SlashTrigger(slashOffset: caret - length, query: query, caretOffset: caret, text: text)
    }

    /// `handleSkillsTriggerChange` (`ChatMessageInput.tsx:1054-1073`).
    private func setSlashTrigger(_ trigger: SlashTrigger?, caret: Int?) {
        guard trigger != slashTrigger else { return }
        if let closed = slashTrigger, trigger == nil, let caret {
            convertTypedSkillAlias(closed, caret: caret)
        }
        if trigger?.query != slashTrigger?.query { slashMenuSelectedIndex = 0 }
        if slashTrigger == nil, trigger != nil { retryFailedSkillLists() }
        slashTrigger = trigger
    }

    /// The web's lists load while a trigger is open, so a failed one runs
    /// again on the next "/" ("Close and type / again to retry").
    private func retryFailedSkillLists() {
        var keys: [QueryKey] = [.userSkills]
        if let organizationID {
            keys += [.organizationSkills(organizationID: organizationID), .organizationSkillPreferences(organizationID: organizationID)]
            if let projectID { keys += [.chatProjectSkills(projectID: projectID), .chatProjects] }
        }
        for key in keys where cache.state(key).error != nil && !cache.hasData(key) {
            Task { await cache.refetch(key) }
        }
    }

    /// Closes the menu where the caret is, as Escape and an outside tap do.
    func dismissSlashMenu() {
        guard let slashTrigger else { return }
        dismissedSlashOffset = slashTrigger.slashOffset
        self.slashTrigger = nil
        slashMenuSelectedIndex = 0
    }

    /// `convertTypedSkillAlias` and `$replaceTypedSkillAlias`
    /// (`ChatMessageInput.tsx:753-798`, `ChatMessageInput.tsx:1041-1052`): a
    /// full alias closed by typing one whitespace character becomes a chip.
    private func convertTypedSkillAlias(_ closed: SlashTrigger, caret: Int) {
        let alias = "/\(closed.query)"
        let aliasEnd = closed.slashOffset + alias.count
        let characters = Array(text)
        let before = Array(closed.text)
        guard caret == aliasEnd + 1, aliasEnd < characters.count, aliasEnd <= before.count else { return }
        let inserted = characters[aliasEnd]
        guard inserted.isWhitespace,
              characters == Array(before[..<aliasEnd]) + [inserted] + Array(before[aliasEnd...]) else { return }
        guard let skill = resolveSkillTriggers(skillLists).first(where: { $0.triggerText == alias || $0.altTriggerText == alias }) else {
            return
        }
        // Unlike a menu pick, typed text stays when no chip can replace it.
        guard !chips.contains(.skill(source: skill.source, name: skill.name)) else { return }
        guard skillChipCount < maxSkillInvocationsPerMessage else {
            warnSkillLimit()
            return
        }
        // The chip sits beside the text, so the space that closed the
        // alias goes with it.
        let removedEnd = inserted == " " ? aliasEnd + 1 : aliasEnd
        appendSkillChip(source: skill.source, name: skill.name, replacing: closed.slashOffset..<removedEnd)
    }

    private var skillChipCount: Int {
        chips.count { if case .skill = $0 { true } else { false } }
    }

    private func warnSkillLimit() {
        showNotice(L10n.format("composer.slash.skillLimit", maxSkillInvocationsPerMessage), style: .error)
    }

    private func replaceText(_ range: Range<Int>, with replacement: String, chipsBefore: [ComposerChip]? = nil) {
        let textBefore = text
        var characters = Array(text)
        characters.replaceSubrange(range, with: Array(replacement))
        text = String(characters)
        caretRequest = ComposerCaretRequest(offset: range.lowerBound + replacement.count)
        undoableEdit = ComposerUndoableEdit(
            textBefore: textBefore, range: range, replacement: replacement, chipsBefore: chipsBefore ?? chips, chipsAfter: chips
        )
    }

    private func appendSkillChip(source: ChatSkillSource, name: String, replacing range: Range<Int>) {
        let chipsBefore = chips
        chips.append(.skill(source: source, name: name))
        replaceText(range, with: "", chipsBefore: chipsBefore)
    }

    // MARK: Picking

    /// `replaceActiveSkillsTrigger` (`ChatMessageInput.tsx:1075-1120`): a
    /// command becomes its text, a skill a chip. A skill already in the
    /// message, or one past the limit, only removes the typed token.
    func selectSlashItem(_ item: SlashMenuItem) {
        guard let trigger = slashTrigger else { return }
        dismissedSlashOffset = trigger.slashOffset
        slashTrigger = nil
        slashMenuSelectedIndex = 0
        let characters = Array(text)
        guard text == trigger.text, trigger.caretOffset >= trigger.slashOffset, trigger.caretOffset <= characters.count,
              isSkillTriggerToken(String(characters[trigger.slashOffset..<trigger.caretOffset])) else { return }
        let range = trigger.slashOffset..<trigger.caretOffset
        switch item.kind {
        case .command:
            replaceText(range, with: item.triggerText)
        case .skill(let source):
            if chips.contains(.skill(source: source, name: item.name)) {
                replaceText(range, with: "")
            } else if skillChipCount >= maxSkillInvocationsPerMessage {
                replaceText(range, with: "")
                warnSkillLimit()
            } else {
                appendSkillChip(source: source, name: item.name, replacing: range)
            }
        }
    }

    // MARK: Project actions

    /// `ProjectSkillActions` behind `canShowProjectActions`
    /// (`AgentChatInput.tsx:955-961`). Empty until the skills load, so the
    /// composer never waits on them.
    var projectActions: [SkillMetadata] {
        guard offersProjectActions, !isInputDisabled, !isSendPending, organizationID != nil, let projectID = skillProjectID else {
            return []
        }
        return projectSkillActions(cache.data(.chatProjectSkills(projectID: projectID), as: [SkillMetadata].self) ?? [])
    }

    /// `insertSkill("project", name)` (`ChatMessageInput.tsx:1226-1243`): a
    /// skill already in the message, or one past the limit, adds no chip.
    func invokeProjectAction(_ name: String) {
        defer { requestFocus() }
        let chip = ComposerChip.skill(source: .project, name: name)
        guard !chips.contains(chip) else { return }
        guard skillChipCount < maxSkillInvocationsPerMessage else { return warnSkillLimit() }
        chips.append(chip)
    }

    /// `SkillsTriggerPlugin`'s key commands, ahead of the composer's own.
    /// Nil leaves the key to the composer.
    func handleSlashMenuKey(_ key: ComposerKey) -> Bool? {
        guard isSlashMenuOpen else { return nil }
        let items = slashMenuItems
        let selected = selectedSlashIndex(count: items.count)
        switch key {
        case .upArrow, .downArrow:
            guard !items.isEmpty else { return true }
            let delta = key == .downArrow ? 1 : -1
            slashMenuSelectedIndex = selected < 0
                ? (delta > 0 ? 0 : items.count - 1)
                : (selected + delta + items.count) % items.count
            return true
        case .returnKey:
            if selected >= 0 {
                selectSlashItem(items[selected])
                return true
            }
            // A still-loading source may yet match; otherwise the key sends.
            if sourceStatus.isLoading { return true }
            dismissSlashMenu()
            return nil
        case .tab:
            guard selected >= 0 else { return nil }
            selectSlashItem(items[selected])
            return true
        case .escape:
            dismissSlashMenu()
            return true
        }
    }

}

extension ComposerModel {
    // MARK: Built-in commands

    /// `findBuiltInChatCommand` (`submitChatTurn.ts:138-155`): only a new
    /// send of exactly one text part.
    func builtInChatCommand(_ content: [ChatInputPart], target: ComposerTarget?) -> ChatSlashCommand? {
        guard target == nil, content.count == 1, let part = content.first, part.type == .text else { return nil }
        let trigger = part.text?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ChatSlashCommand.allCases.first { $0.triggerText == trigger }
    }

    /// `runBuiltInChatCommand` (`submitChatTurn.ts:157-192`) with the
    /// `compactChat` and `clearChat` mutations (`queries/chats.ts:2480-2495`).
    func runBuiltInChatCommand(_ command: ChatSlashCommand, on store: ChatStore) -> Task<Void, any Error> {
        let slash = service.slash
        return trackSubmission {
            do {
                switch command {
                case .compact:
                    try await self.requestCompaction(on: store)
                case .clear:
                    _ = try await slash.clear()
                }
            } catch {
                let fallback = L10n.string(command == .compact ? "composer.slash.compact.failed" : "composer.slash.clear.failed")
                self.showNotice(errorMessage(error, fallback: fallback), style: .error)
                throw error
            }
            self.cache.invalidateChatEntity(self.chatID)
        } onError: {}
    }

    /// Compacting clears the chat's error first (`submitChatTurn.ts:166-170`).
    func requestCompaction(on store: ChatStore) async throws {
        store.cachedErrorReason = nil
        store.batch { $0.clientError = nil }
        _ = try await service.slash.compact()
    }
}
