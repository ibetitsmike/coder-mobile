import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Observation
import QueryCache
import SkillsKit

/// "From your organizations" on the Skills page (docs/06 section 9.3,
/// `AgentSettingsSkillsPage.tsx:48-177`, `OrganizationSkillsMasterSwitch.tsx`,
/// `OrganizationSkillPreferenceSwitch.tsx`).
@MainActor
@Observable
public final class OrganizationSkillsModel {
    public let cache: QueryCache
    @ObservationIgnored let service: AgentSettingsService
    public var toast: CoderToast?
    public private(set) var selectedOrganizationID: String?
    public private(set) var memberOrganizationIDs: [String]?
    /// The master switch value being written.
    public private(set) var pendingAllDisabled: Bool?
    /// Per-skill values being written, by skill ID.
    public private(set) var pendingSkills: [String: Bool] = [:]
    @ObservationIgnored private var lists: [String: SkillsListModel] = [:]
    /// Writes run one at a time and each response replaces the cached
    /// preferences (`queries/organizationSkills.ts:185-202`).
    @ObservationIgnored private var lastWrite: Task<Void, Never>?

    @ObservationIgnored private let queries: QueryObservations

    public init(cache: QueryCache, service: AgentSettingsService) {
        self.cache = cache
        queries = QueryObservations(cache: cache)
        self.service = service
    }

    public func start() {
        if memberOrganizationIDs == nil {
            let fetch = service.memberOrganizationIDs
            Task {
                memberOrganizationIDs = (try? await fetch()) ?? []
                observeSelected()
            }
        }
        observeSelected()
    }

    /// Releases this screen's queries; `start` observes them again.
    public func stop() {
        queries.releaseAll()
    }

    /// Only the selected organization's skills and preferences load
    /// (`AgentSettingsSkillsPage.tsx:58-75`): users can belong to hundreds.
    private func observeSelected() {
        guard let id = selectedOrganization?.id else { return }
        let skills = service.organizationSkills
        queries.observe(QueryDefinition(key: .organizationSkills(organizationID: id)) { try await skills(id) })
        let preferences = service.skillPreferences
        queries.observe(QueryDefinition(key: .organizationSkillPreferences(organizationID: id)) { try await preferences(id) })
    }

    // MARK: Organizations

    /// `getMemberOrganizations`.
    public var memberOrganizations: [Organization] {
        guard let ids = memberOrganizationIDs else { return [] }
        let organizations = cache.data(.organizations, as: [Organization].self) ?? []
        return organizations.filter { ids.contains($0.id) }
    }

    private func skills(_ organizationID: String) -> [SkillMetadata]? {
        cache.data(.organizationSkills(organizationID: organizationID), as: [SkillMetadata].self)
    }

    private func hasEnabledSkills(_ organizationID: String) -> Bool {
        skills(organizationID)?.contains(where: \.enabled) == true
    }

    public var selectedOrganization: Organization? {
        let organizations = memberOrganizations
        return organizations.first { $0.id == selectedOrganizationID }
            ?? organizations.first(where: \.isDefault)
            ?? organizations.first
    }

    public var showsOrganizationPicker: Bool { memberOrganizations.count > 1 }

    /// The picker's options by label, as the web's organization field sorts
    /// them (`OrganizationAutocomplete.tsx:95-102`); the menu marks the pick.
    public var pickerOrganizations: [Organization] {
        let organizations = memberOrganizations
        return organizations.sorted { lhs, rhs in
            label(lhs, among: organizations).localizedCaseInsensitiveCompare(label(rhs, among: organizations)) == .orderedAscending
        }
    }

    public func label(_ organization: Organization) -> String {
        label(organization, among: memberOrganizations)
    }

    private func label(_ organization: Organization, among organizations: [Organization]) -> String {
        AgentSettingsModel.organizationLabel(organization, among: organizations)
    }

    /// `display_name || name`.
    public var organizationName: String { selectedOrganization.map(AgentSettingsModel.displayName) ?? "" }

    public func selectOrganization(_ id: String) {
        if let previous = selectedOrganization?.id, previous != id {
            queries.release(.organizationSkills(organizationID: previous))
            queries.release(.organizationSkillPreferences(organizationID: previous))
        }
        selectedOrganizationID = id
        observeSelected()
    }

    /// The selected organization's list failed with nothing to show.
    public var skillsError: (any Error)? {
        guard let id = selectedOrganization?.id, !hasEnabledSkills(id) else { return nil }
        return cache.state(.organizationSkills(organizationID: id)).error
    }

    public func retrySkills() {
        guard let id = selectedOrganization?.id else { return }
        cache.invalidate(.key(.organizationSkills(organizationID: id)))
    }

    /// The read-only table for one organization, kept per organization.
    public func list(for organization: Organization) -> SkillsListModel {
        if let list = lists[organization.id] { return list }
        let key = QueryKey.organizationSkills(organizationID: organization.id)
        let cache = cache
        let id = organization.id
        let detail = service.organizationSkill
        let list = SkillsListModel(
            kind: .organization,
            scope: SkillsScope(
                list: { @MainActor in
                    await cache.refetch(key)
                    if let skills = cache.data(key, as: [SkillMetadata].self) { return skills }
                    throw cache.state(key).error ?? CancellationError()
                },
                detail: { try await detail(id, $0) },
                create: { _ in throw CancellationError() },
                update: { _, _ in throw CancellationError() },
                remove: { _ in throw CancellationError() }
            ),
            canEdit: false,
            archiveName: "\(organization.name)-skills"
        )
        lists[organization.id] = list
        return list
    }

    // MARK: Preferences

    private var preferencesKey: QueryKey? {
        selectedOrganization.map { .organizationSkillPreferences(organizationID: $0.id) }
    }

    public var preferences: OrganizationSkillPreferences? {
        preferencesKey.flatMap { cache.data($0, as: OrganizationSkillPreferences.self) }
    }

    /// Only when members may turn skills off.
    public var editablePreferences: OrganizationSkillPreferences? {
        preferences.flatMap { $0.membersCanDisableSkills ? $0 : nil }
    }

    public var preferencesError: (any Error)? {
        guard let key = preferencesKey, preferences == nil else { return nil }
        return cache.state(key).error
    }

    public func retryPreferences() {
        guard let key = preferencesKey else { return }
        cache.invalidate(.key(key))
    }

    /// `AgentSettingsSkillsPage.tsx:116-126`.
    public var tableDescription: String {
        if preferences == nil { return L10n.string("skills.org.table.loading") }
        return editablePreferences != nil ? L10n.string("skills.org.table.editable") : L10n.string("skills.org.table.readOnly")
    }

    public var usesOrganizationSkills: Bool {
        !(pendingAllDisabled ?? editablePreferences?.allSkillsDisabled ?? false)
    }

    public var isMasterSwitchDisabled: Bool { pendingAllDisabled != nil }

    public func setUsesOrganizationSkills(_ enabled: Bool) {
        guard let organization = selectedOrganization else { return }
        pendingAllDisabled = !enabled
        write(organization.id, UpdateOrganizationSkillPreferencesRequest(allSkillsDisabled: !enabled),
              failure: L10n.string("skills.org.master.failed")) { [weak self] in self?.pendingAllDisabled = nil }
    }

    public func isSkillOn(_ skill: SkillMetadata) -> Bool {
        if let pending = pendingSkills[skill.id] { return pending }
        return !(editablePreferences?.disabledSkillIDs.contains(skill.id) ?? false)
    }

    /// Locked, not cleared, while the master switch is off.
    public func isSkillLocked(_ skill: SkillMetadata) -> Bool {
        pendingSkills[skill.id] != nil || editablePreferences?.allSkillsDisabled == true
    }

    public func setSkillOn(_ skill: SkillMetadata, _ enabled: Bool) {
        guard let organization = selectedOrganization else { return }
        pendingSkills[skill.id] = enabled
        write(organization.id, UpdateOrganizationSkillPreferencesRequest(skills: [skill.id: enabled]),
              failure: L10n.format("skills.org.skill.failed", skill.name)) { [weak self] in self?.pendingSkills[skill.id] = nil }
    }

    private func write(
        _ organizationID: String,
        _ request: UpdateOrganizationSkillPreferencesRequest,
        failure: String,
        done: @escaping @MainActor () -> Void
    ) {
        let previous = lastWrite
        let update = service.updateSkillPreferences
        let key = QueryKey.organizationSkillPreferences(organizationID: organizationID)
        lastWrite = Task {
            await previous?.value
            do {
                let response = try await update(organizationID, request)
                cache.setData(key, as: OrganizationSkillPreferences.self) { _ in response }
            } catch {
                let apiError = error as? APIError
                toast = CoderToast(style: .error, text: apiError?.message ?? failure, description: apiError?.detail)
                // An admin may have turned the setting off.
                cache.invalidate(.key(key))
            }
            done()
        }
    }

    /// Waits for the queued preference writes, for tests.
    func settle() async { await lastWrite?.value }
}
