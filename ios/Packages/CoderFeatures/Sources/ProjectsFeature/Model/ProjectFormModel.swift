import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Observation
import QueryCache

/// The create and edit project form (`ChatProjectDialog.tsx`, docs/06
/// section 7.4).
@MainActor
@Observable
public final class ProjectFormModel: Identifiable, DraftForm {
    public enum Mode {
        case create(organizations: [Organization], defaultOrganizationID: String?)
        case edit(ChatProject)
    }

    public enum Field: String, Hashable, Sendable {
        case name, description, icon
        case organizationID = "organization_id"
    }

    /// The limits mirror the server (`ChatProjectDialog.tsx:39-42`).
    public static let nameMaxCharacters = 64
    public static let descriptionMaxCharacters = 1024
    public static let iconMaxCharacters = 256
    /// The counter shows within this many characters of the limit (`formUtils.ts`).
    static let lengthCounterMargin = 30

    public nonisolated let id = UUID()
    public let mode: Mode
    public var name: String
    public var description: String
    public var icon: String
    public var organizationID: String
    public private(set) var touched: Set<Field> = []
    public private(set) var isSaving = false
    /// Saved or discarded; the sheet closes.
    public private(set) var isDone = false
    public private(set) var error: (any Error)?
    /// Fields whose server error no longer applies because the user picked
    /// a new value; cleared by the next save.
    private var clearedAPIErrors: Set<Field> = []

    @ObservationIgnored private let initial: (name: String, description: String, icon: String, organizationID: String)
    @ObservationIgnored private let service: ProjectsService
    @ObservationIgnored private let cache: QueryCache

    init(mode: Mode, service: ProjectsService, cache: QueryCache) {
        self.mode = mode
        self.service = service
        self.cache = cache
        switch mode {
        case .create(_, let defaultOrganizationID):
            initial = ("", "", "", defaultOrganizationID ?? "")
        case .edit(let project):
            initial = (project.name, project.description, project.icon, project.organizationID)
        }
        name = initial.name
        description = initial.description
        icon = initial.icon
        organizationID = initial.organizationID
    }

    public var keepsDraft: Bool { !isDone && (isDirty || isSaving) }

    public func discard() { isDone = true }

    public var isCreate: Bool { if case .create = mode { true } else { false } }

    public var organizations: [Organization] {
        if case .create(let organizations, _) = mode { organizations } else { [] }
    }

    public var title: String { L10n.string(isCreate ? "form.create.title" : "form.edit.title") }
    public var nameLabel: String { L10n.string(isCreate ? "form.name.create" : "form.name.edit") }
    public var submitLabel: String { L10n.string(isCreate ? "form.create.submit" : "form.save") }

    public func touch(_ field: Field) { touched.insert(field) }

    /// The icon picker's choice replaces the field (`ChatProjectDialog.tsx:286-292`).
    public func pickIcon(_ value: String) {
        icon = value
        clearedAPIErrors.insert(.icon)
    }

    // MARK: Validation

    /// Code points of the trimmed value, as Go's `utf8.RuneCountInString`
    /// (`countCharacters`, `formUtils.ts:97-98`).
    static func countCharacters(_ value: String) -> Int {
        value.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
    }

    private func value(_ field: Field) -> String {
        switch field {
        case .name: name
        case .description: description
        case .icon: icon
        case .organizationID: organizationID
        }
    }

    private static func maxCharacters(_ field: Field) -> Int? {
        switch field {
        case .name: nameMaxCharacters
        case .description: descriptionMaxCharacters
        case .icon: iconMaxCharacters
        case .organizationID: nil
        }
    }

    /// The Yup schema's errors, whether or not the field was touched.
    var validationErrors: [Field: String] {
        var errors: [Field: String] = [:]
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors[.name] = L10n.string("form.name.required")
        } else if Self.countCharacters(name) > Self.nameMaxCharacters {
            errors[.name] = L10n.format("form.name.tooLong", Self.nameMaxCharacters)
        }
        if Self.countCharacters(description) > Self.descriptionMaxCharacters {
            errors[.description] = L10n.format("form.description.tooLong", Self.descriptionMaxCharacters)
        }
        if Self.countCharacters(icon) > Self.iconMaxCharacters {
            errors[.icon] = L10n.format("form.icon.tooLong", Self.iconMaxCharacters)
        }
        if isCreate {
            if organizationID.isEmpty {
                errors[.organizationID] = L10n.string("form.organization.required")
            } else if selectedOrganization == nil {
                errors[.organizationID] = L10n.string("form.organization.unavailable")
            }
        }
        return errors
    }

    /// The server's field errors, when the save failed validation.
    private var apiFieldErrors: [Field: String] {
        guard case .http(_, let response?, _) = error as? APIError, let validations = response.validations else { return [:] }
        var errors: [Field: String] = [:]
        for validation in validations {
            if let field = Field(rawValue: validation.field), !clearedAPIErrors.contains(field) { errors[field] = validation.detail }
        }
        return errors
    }

    /// `getFormHelpers`: a touched field's server or schema error, or a
    /// length error as soon as the value is too long.
    public func error(for field: Field) -> String? {
        let isTouched = touched.contains(field)
        if isTouched, let apiError = apiFieldErrors[field] { return apiError }
        if let lengthError = lengthCounter(for: field), let max = Self.maxCharacters(field), Self.countCharacters(value(field)) > max {
            return lengthError
        }
        return isTouched ? validationErrors[field] : nil
    }

    /// "This cannot be longer than {max} characters. ({n}/{max})" within 30
    /// characters of the limit.
    public func lengthCounter(for field: Field) -> String? {
        guard let max = Self.maxCharacters(field) else { return nil }
        let length = Self.countCharacters(value(field))
        guard length > max - Self.lengthCounterMargin else { return nil }
        return L10n.format("form.lengthCounter", max, length, max)
    }

    public var selectedOrganization: Organization? {
        organizations.first { $0.id == organizationID }
    }

    /// The organization field's helper text (`:259-266`).
    public var organizationHelp: String? {
        if organizations.isEmpty { return L10n.string("form.organization.none") }
        if selectedOrganization == nil, !organizationID.isEmpty { return L10n.string("form.organization.vanished") }
        return nil
    }

    private var trimmed: (name: String, description: String, icon: String) {
        (
            name.trimmingCharacters(in: .whitespacesAndNewlines),
            description.trimmingCharacters(in: .whitespacesAndNewlines),
            icon.trimmingCharacters(in: .whitespacesAndNewlines)
        )
    }

    public var isDirty: Bool {
        name != initial.name || description != initial.description || icon != initial.icon
            || organizationID != initial.organizationID
    }

    /// `isUnchangedEdit`: equal after trimming.
    private var isUnchangedEdit: Bool {
        guard !isCreate else { return false }
        let values = trimmed
        let trim = { (value: String) in value.trimmingCharacters(in: .whitespacesAndNewlines) }
        return values.name == trim(initial.name) && values.description == trim(initial.description)
            && values.icon == trim(initial.icon)
    }

    public var canSave: Bool {
        validationErrors.isEmpty && !isUnchangedEdit && !isSaving && (!isCreate || (isDirty && selectedOrganization != nil))
    }

    /// The alert for an error that is not a field validation (`:293-295`).
    public var alertError: (message: String, detail: String?)? {
        guard let error else { return nil }
        if case .http(_, let response?, _) = error as? APIError, !(response.validations ?? []).isEmpty { return nil }
        return (errorMessage(error, fallback: L10n.string("error.generic")), errorDetail(error))
    }

    // MARK: Submit

    /// Saves the trimmed values. Returns the created or updated project.
    public func submit() async -> ChatProject? {
        touched.formUnion([.name, .description, .icon, .organizationID])
        guard canSave else { return nil }
        isSaving = true
        error = nil
        clearedAPIErrors = []
        defer { isSaving = false }
        let values = trimmed
        do {
            let project: ChatProject
            switch mode {
            case .create:
                project = try await service.create(
                    organizationID,
                    CreateChatProjectRequest(name: values.name, description: values.description, icon: values.icon)
                )
            case .edit(let existing):
                project = try await service.update(
                    existing,
                    UpdateChatProjectRequest(name: values.name, description: values.description, icon: values.icon)
                )
            }
            cache.invalidate(.chatProjectFamily)
            isDone = true
            return project
        } catch {
            self.error = error
            cache.invalidate(.chatProjectFamily)
            return nil
        }
    }
}
