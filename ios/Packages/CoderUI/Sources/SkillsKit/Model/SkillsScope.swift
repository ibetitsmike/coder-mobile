import CoderAPI
import CoderModels
import Foundation

/// One owner's skills, as the web's `SkillsScope` (`utils/skills.ts`): the
/// feature that owns the screen supplies the requests.
public struct SkillsScope: Sendable {
    public var list: @Sendable () async throws -> [SkillMetadata]
    public var detail: @Sendable (_ name: String) async throws -> Skill
    public var create: @Sendable (CreateSkillRequest) async throws -> Skill
    public var update: @Sendable (_ name: String, UpdateSkillRequest) async throws -> Skill
    public var remove: @Sendable (_ name: String) async throws -> Void

    public init(
        list: @escaping @Sendable () async throws -> [SkillMetadata],
        detail: @escaping @Sendable (String) async throws -> Skill,
        create: @escaping @Sendable (CreateSkillRequest) async throws -> Skill,
        update: @escaping @Sendable (String, UpdateSkillRequest) async throws -> Skill,
        remove: @escaping @Sendable (String) async throws -> Void
    ) {
        self.list = list
        self.detail = detail
        self.create = create
        self.update = update
        self.remove = remove
    }
}

/// When a mutation refreshes other lists of the same skills: the web's
/// `onSuccess` or `onSettled` invalidation of the list key.
public enum SkillsRefreshTiming: Sendable {
    case success
    case settled
}

extension SkillsScope {
    /// This scope, calling `refresh` after each mutation at the web's timing,
    /// so cached lists of the same skills (the composer's "/" menu) refetch
    /// (`queries/userSkills.ts:22-62`, `queries/chatProjectSkills.ts:44-116`).
    public func refreshing(
        create createTiming: SkillsRefreshTiming,
        update updateTiming: SkillsRefreshTiming,
        remove removeTiming: SkillsRefreshTiming,
        _ refresh: @escaping @MainActor @Sendable () -> Void
    ) -> SkillsScope {
        let base = self
        var scope = self
        scope.create = { request in try await Self.run(createTiming, refresh) { try await base.create(request) } }
        scope.update = { name, request in try await Self.run(updateTiming, refresh) { try await base.update(name, request) } }
        scope.remove = { name in try await Self.run(removeTiming, refresh) { try await base.remove(name) } }
        return scope
    }

    private static func run<Value: Sendable>(
        _ timing: SkillsRefreshTiming,
        _ refresh: @MainActor @Sendable () -> Void,
        _ body: () async throws -> Value
    ) async throws -> Value {
        let value: Value
        do {
            value = try await body()
        } catch {
            if timing == .settled { await refresh() }
            throw error
        }
        await refresh()
        return value
    }
}

/// Whose skills a list shows. Personal skills are the settings page's
/// `SkillsTable`; project skills are `ProjectSkillsDialog`, which adds the
/// action and automatic use settings. Organization skills are the settings
/// page's read-only tables under "From your organizations".
public enum SkillsKind: Sendable {
    case personal
    case project
    case organization

    var noun: String {
        switch self {
        case .personal: L10n.string("noun.personal")
        case .project: L10n.string("noun.project")
        case .organization: L10n.string("noun.organization")
        }
    }
    var lowerNoun: String { noun.lowercased(with: Locale(identifier: "en_US")) }
    var hasProjectSettings: Bool { self == .project }
}

/// An error message and the server detail, as the web's alerts and toasts
/// show them (`skillError` in `SkillsTable.tsx`).
public struct SkillErrorDisplay: Equatable, Sendable {
    public var message: String
    public var detail: String?

    public init(message: String, detail: String? = nil) {
        self.message = message
        self.detail = detail
    }

    /// The server message, else a status-specific text, else `fallback`.
    static func skill(_ error: any Error, fallback: String, kind: SkillsKind) -> SkillErrorDisplay {
        let apiError = error as? APIError
        var statusFallback = fallback
        switch apiError?.status {
        case 400: statusFallback = L10n.string("error.invalid")
        case 403: statusFallback = L10n.format("error.forbidden", kind.lowerNoun)
        case 404: statusFallback = L10n.format("error.notFound", kind.lowerNoun)
        case 409: statusFallback = L10n.string("error.conflict")
        default: break
        }
        return generic(error, fallback: statusFallback)
    }

    /// The server message, else `fallback` (`getErrorMessage`, `getErrorDetail`).
    static func generic(_ error: any Error, fallback: String) -> SkillErrorDisplay {
        let apiError = error as? APIError
        let message = apiError?.message.flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        return SkillErrorDisplay(message: message, detail: apiError?.detail)
    }
}
