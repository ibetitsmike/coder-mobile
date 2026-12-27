import CoderModels
import Foundation
import Observation

@MainActor
@Observable
public final class WorkspaceScheduleModel: Identifiable {
    public let id: String
    public let isPrebuild: Bool
    @ObservationIgnored private let service: WorkspacesService
    @ObservationIgnored private let templateID: String
    @ObservationIgnored private let timeZone: String
    @ObservationIgnored private let update: @MainActor ((inout Workspace) -> Void) -> Void
    private var savedStart: AutostartForm
    private var savedStop: AutostopForm
    public var autostart: AutostartForm
    public var autostop: AutostopForm
    public private(set) var template: Template?
    public private(set) var loadError: (any Error)?
    public private(set) var isSaving = false
    public private(set) var saveError: (any Error)?

    public init(
        workspace: Workspace, service: WorkspacesService,
        timeZone: String = WorkspaceScheduleModel.deviceTimeZone,
        update: @escaping @MainActor ((inout Workspace) -> Void) -> Void
    ) {
        id = workspace.id
        isPrebuild = workspace.isPrebuild
        self.service = service
        templateID = workspace.templateID
        self.timeZone = timeZone
        self.update = update
        let start = AutostartForm(schedule: workspace.autostartSchedule)
        let stop = AutostopForm(ttl: workspace.ttlMs)
        savedStart = start
        savedStop = stop
        autostart = start
        autostop = stop
    }

    public struct Saved: Equatable {
        public let needsRestart: Bool
    }

    public var startProblem: ScheduleProblem? { autostart != savedStart ? autostart.problem : nil }
    public var stopProblem: ScheduleProblem? { autostop != savedStop ? autostop.problem : nil }
    public var canSave: Bool {
        !isSaving && template != nil && (autostart != savedStart || autostop != savedStop) &&
            startProblem == nil && stopProblem == nil
    }

    public func load() async {
        loadError = nil
        do { template = try await service.template(templateID) }
        catch { loadError = error }
    }

    public func setAutostart(on: Bool) {
        guard let template else { return }
        autostart = on ? .suggested(days: template.autostartDays, timeZone: timeZone) : AutostartForm()
    }

    public func setAutostop(on: Bool) {
        guard let template else { return }
        autostop = on ? AutostopForm(isOn: true, hours: AutostopForm(ttl: template.defaultTTLMs).hours) : AutostopForm()
    }

    public func save() async -> Saved? {
        guard canSave else { return nil }
        isSaving = true
        saveError = nil
        let start = autostart
        let stop = autostop
        let startChanged = start != savedStart
        let stopChanged = stop != savedStop
        let needsRestart = stopChanged && stop.isOn
        defer { isSaving = false }
        do {
            if startChanged {
                try await service.setAutostart(id, start.schedule)
                savedStart = start
                update { workspace in
                    workspace.autostartSchedule = start.schedule.isEmpty ? nil : start.schedule
                }
            }
            if stopChanged {
                let ttl = stop.ttl
                try await service.setAutostop(id, ttl)
                savedStop = stop
                update { workspace in
                    workspace.ttlMs = ttl
                    if ttl == nil {
                        workspace.latestBuild.deadline = workspace.latestBuild.maxDeadline
                        workspace.latestBuild.deadlineChange = nil
                    }
                }
            }
            return Saved(needsRestart: needsRestart)
        } catch {
            saveError = error
            return nil
        }
    }

    public nonisolated static let timeZones: [String] = Array(Set(TimeZone.knownTimeZoneIdentifiers + ["UTC"])).sorted()
    public nonisolated static var deviceTimeZone: String {
        let identifier = TimeZone.current.identifier
        return timeZones.contains(identifier) ? identifier : "UTC"
    }
}
