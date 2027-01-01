import CoderAPI
import CoderModels
import DesignKit
import Foundation
import Observation

public struct DefaultScheduleService: Sendable {
    public var schedule: @Sendable () async throws -> [String: JSONValue]
    public var save: @Sendable ([String: JSONValue]) async throws -> [String: JSONValue]
    public var workspaces: @Sendable () async throws -> [Workspace]

    public init(
        schedule: @escaping @Sendable () async throws -> [String: JSONValue],
        save: @escaping @Sendable ([String: JSONValue]) async throws -> [String: JSONValue],
        workspaces: @escaping @Sendable () async throws -> [Workspace]
    ) {
        self.schedule = schedule
        self.save = save
        self.workspaces = workspaces
    }

    public static func live(client: APIClient) -> DefaultScheduleService {
        DefaultScheduleService(
            schedule: { try await client.send(API.getUserDefaultWorkspaceSchedule()) },
            save: { try await client.send(API.updateUserDefaultWorkspaceSchedule($0)) },
            workspaces: { try await client.send(API.getWorkspaces(q: "owner:me", limit: 0, offset: 0)).workspaces }
        )
    }
}

@MainActor
@Observable
public final class DefaultScheduleModel {
    @ObservationIgnored private let service: DefaultScheduleService
    @ObservationIgnored private let timeZone: String
    @ObservationIgnored private let delay: @Sendable () async throws -> Void
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var last: Task<Void, Never>?
    @ObservationIgnored private var failedBody: [String: JSONValue]?
    public private(set) var isOffered: Bool?
    public private(set) var saved: SavedDefaultSchedule?
    public private(set) var form: DefaultSchedule?
    public private(set) var workspaces: [Workspace]?
    public private(set) var loadError: (any Error)?
    public private(set) var workspacesError: (any Error)?
    public private(set) var saveError: (any Error)?
    public private(set) var changedElsewhere = false
    public var isShown = false {
        didSet {
            if !isShown {
                changedElsewhere = false
            }
        }
    }
    public var toast: CoderToast?

    public init(
        service: DefaultScheduleService, timeZone: String,
        delay: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(1)) }
    ) {
        self.service = service
        self.timeZone = timeZone
        self.delay = delay
    }

    public var startProblem: ScheduleProblem? {
        guard let form, form.autostart != saved?.form.autostart else { return nil }
        return form.autostart.problem
    }

    public var allExcluded: Bool {
        guard let form, let workspaces, !workspaces.isEmpty else { return false }
        return form.appliesToExisting && workspaces.allSatisfy { form.excludedWorkspaceIDs.contains($0.id) }
    }

    private func enqueue(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = last
        let task = Task {
            await previous?.value
            await work()
        }
        last = task
        return task
    }

    @discardableResult
    public func refresh() -> Task<Void, Never> {
        let before = form
        return enqueue {
            do {
                let body = try await self.service.schedule()
                self.isOffered = true
                self.loadError = nil
                if self.form == before, self.form == self.saved?.form, self.waiting == nil, self.saveError == nil {
                    let answer = try SavedDefaultSchedule(body: body, timeZone: self.timeZone)
                    self.saved = answer
                    self.form = answer.form
                }
            } catch {
                if self.saved == nil {
                    self.loadError = error
                    if (error as? APIError)?.status == 404 {
                        self.isOffered = false
                    }
                }
            }
        }
    }

    public func loadWorkspaces() async {
        workspacesError = nil
        do {
            workspaces = try await service.workspaces()
        } catch {
            workspacesError = error
        }
    }

    public func edit(_ change: (inout DefaultSchedule) -> Void) {
        guard var next = form else { return }
        changedElsewhere = false
        change(&next)
        form = next
        waiting?.cancel()
        let delay = delay
        waiting = Task { [weak self] in
            do {
                try await delay()
            } catch {
                return
            }
            guard let self, !Task.isCancelled else { return }
            waiting = nil
            _ = save()
        }
    }

    @discardableResult
    public func flush() -> Task<Void, Never>? {
        guard let waiting else { return nil }
        waiting.cancel()
        self.waiting = nil
        return save()
    }

    /// Saves what still waits for its delay, and returns once no request runs.
    public func finishSaving() async {
        flush()
        await last?.value
    }

    @discardableResult
    public func save() -> Task<Void, Never>? {
        guard let next = form else { return nil }
        return enqueue { await self.send(next) }
    }

    private func send(_ next: DefaultSchedule) async {
        guard let before = saved, form == next, startProblem == nil, !allExcluded else { return }
        if next == before.form && saveError == nil {
            return
        }
        do {
            let current = try SavedDefaultSchedule(body: try await service.schedule(), timeZone: timeZone)
            guard form == next else { return }
            let recovered = failedBody != nil && failedBody == current.body
            if current != before && !recovered {
                saved = current
                form = current.form
                saveError = nil
                failedBody = nil
                changedElsewhere = isShown
                if !isShown {
                    toast = CoderToast(style: .error, text: L10n.string("schedule.default.changedElsewhere"))
                }
                return
            }
            saved = current
            if startProblem != nil || allExcluded {
                return
            }
            let body = current.request(for: next)
            if body == current.body {
                saveError = nil
                failedBody = nil
                toast = CoderToast(style: .success, text: L10n.string("schedule.default.saved"))
                return
            }
            failedBody = body
            let answer = try SavedDefaultSchedule(body: try await service.save(body), timeZone: timeZone)
            saved = answer
            if form == next {
                form = answer.form
            }
            saveError = nil
            failedBody = nil
            toast = CoderToast(style: .success, text: L10n.string("schedule.default.saved"))
        } catch {
            saveError = error
            if !isShown {
                toast = CoderToast(style: .error, text: L10n.string("schedule.default.failed"))
            }
        }
    }
}
