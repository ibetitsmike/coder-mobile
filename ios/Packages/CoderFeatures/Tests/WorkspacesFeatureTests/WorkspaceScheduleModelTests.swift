import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import WorkspacesFeature

private let scheduleStopAt = Timestamp(rfc3339: "2026-12-26T20:00:00Z")!
private let scheduleLimit = Timestamp(rfc3339: "2026-12-27T20:00:00Z")!

private final class ScheduleServer: @unchecked Sendable {
    let log = CallLog()
    private let lock = NSLock()
    private var row: Workspace
    private let template: Template
    private var failingPart: String?
    private var templateShouldFail = false
    var model: WorkspaceScheduleModel?
    var editDuringSave = false

    init(_ overrides: (inout Workspace) -> Void = { _ in }) throws {
        row = try Fixture.workspace { workspace in
            workspace.id = "w"
            workspace.templateID = "t"
            workspace.autostartSchedule = "CRON_TZ=UTC 30 9 * * 1-5"
            workspace.ttlMs = 5_400_000
            workspace.latestBuild.deadline = scheduleStopAt
            workspace.latestBuild.maxDeadline = scheduleLimit
            overrides(&workspace)
        }
        template = Template(
            id: "t", organizationID: "o", organizationName: "coder", name: "t", activeVersionID: "v",
            allowUserAutostart: true, allowUserAutostop: true,
            autostartRequirement: TemplateAutostartRequirement(daysOfWeek: ["monday", "friday", "saturday"]),
            defaultTTLMs: 28_800_000
        )
    }

    var workspace: Workspace { lock.withLock { row } }

    func update(_ change: (inout Workspace) -> Void) {
        lock.withLock { change(&row) }
    }

    func fail(_ part: String?) {
        lock.withLock { failingPart = part }
    }

    func failNextTemplateRead() {
        lock.withLock { templateShouldFail = true }
    }

    private func readTemplate() throws -> Template {
        try lock.withLock {
            if templateShouldFail {
                templateShouldFail = false
                throw URLError(.badServerResponse)
            }
            return template
        }
    }

    private func putAutostart(_ schedule: String) throws {
        try lock.withLock {
            if failingPart == "autostart" { throw URLError(.badServerResponse) }
            log.append("autostart \(schedule)")
        }
    }

    private func putAutostop(_ ttl: Int64?) throws {
        try lock.withLock {
            if failingPart == "ttl" { throw URLError(.badServerResponse) }
            log.append("ttl \(ttl.map { String($0) } ?? "nil")")
        }
    }

    var service: WorkspacesService {
        var service = WorkspacesService(
            workspaces: { _, _, _ in WorkspacesResponse(workspaces: [], count: 0) },
            workspace: { _, _ in throw URLError(.unsupportedURL) },
            template: { _ in try self.readTemplate() }
        )
        service.setAutostart = { _, schedule in
            try self.putAutostart(schedule)
            if self.editDuringSave, let model = self.model {
                await MainActor.run {
                    model.autostop = AutostopForm(isOn: true, hours: "3")
                }
            }
        }
        service.setAutostop = { _, ttl in try self.putAutostop(ttl) }
        return service
    }
}

@MainActor
@Suite("Workspace schedule")
struct WorkspaceScheduleModelTests {
    private func makeModel(_ server: ScheduleServer) -> WorkspaceScheduleModel {
        let model = WorkspaceScheduleModel(
            workspace: server.workspace, service: server.service, timeZone: "Europe/Berlin",
            update: { change in server.update(change) }
        )
        server.model = model
        return model
    }

    @Test func savesOnlyWhatChanged() async throws {
        let server = try ScheduleServer()
        let model = makeModel(server)
        await model.load()
        #expect(!model.canSave)
        model.autostart.time = ClockTime(hour: 7, minute: 5)
        let saved = await model.save()
        #expect(server.log.calls == ["autostart CRON_TZ=UTC 05 07 * * 1-5"])
        #expect(server.workspace.autostartSchedule == "CRON_TZ=UTC 05 07 * * 1-5")
        #expect(saved?.needsRestart == false)
        #expect(!model.canSave)
    }

    @Test func newHoursNeedARestart() async throws {
        let server = try ScheduleServer()
        let model = makeModel(server)
        await model.load()
        model.autostop = AutostopForm(isOn: true, hours: "2")
        let saved = await model.save()
        #expect(server.log.calls == ["ttl 7200000"])
        #expect(saved?.needsRestart == true)
        #expect(server.workspace.latestBuild.deadline == scheduleStopAt)
    }

    @Test func turningOffClearsBoth() async throws {
        let server = try ScheduleServer()
        let model = makeModel(server)
        await model.load()
        model.setAutostart(on: false)
        model.setAutostop(on: false)
        let saved = await model.save()
        #expect(server.log.calls == ["autostart ", "ttl nil"])
        #expect(saved?.needsRestart == false)
        #expect(server.workspace.autostartSchedule == nil)
        #expect(server.workspace.ttlMs == nil)
        #expect(server.workspace.latestBuild.deadline == scheduleLimit)
    }

    @Test func turningAutostopOffDropsTheReason() async throws {
        let object: [String: Any] = [
            "reason": "user_changed",
            "changed_at": scheduleStopAt.rawValue,
            "changed_by": ["username": "ada"],
            "sources": [],
        ]
        let change = try decodeJSON(WorkspaceDeadlineChange.self, object)
        let server = try ScheduleServer { workspace in
            workspace.latestBuild.deadlineChange = change
        }
        let model = makeModel(server)
        await model.load()
        model.setAutostop(on: false)
        let saved = await model.save()
        #expect(saved != nil)
        #expect(server.workspace.latestBuild.deadlineChange == nil)
    }

    @Test func aRetrySendsOnlyTheFailedPart() async throws {
        let server = try ScheduleServer()
        let model = makeModel(server)
        await model.load()
        model.setAutostart(on: false)
        model.autostop = AutostopForm(isOn: true, hours: "2")
        server.fail("ttl")
        let failed = await model.save()
        #expect(failed == nil)
        #expect(model.saveError is URLError)
        server.fail(nil)
        let saved = await model.save()
        #expect(server.log.calls == ["autostart ", "ttl 7200000"])
        #expect(model.saveError == nil)
        #expect(saved != nil)
    }

    @Test func switchingOnFillsTheDefaults() async throws {
        let server = try ScheduleServer { workspace in
            workspace.autostartSchedule = nil
            workspace.ttlMs = nil
        }
        let model = makeModel(server)
        await model.load()
        model.setAutostart(on: true)
        model.setAutostop(on: true)
        #expect(model.autostart == AutostartForm(
            isOn: true, days: [.monday, .friday], time: ClockTime(hour: 9, minute: 30), timeZone: "Europe/Berlin"
        ))
        #expect(model.autostop == AutostopForm(isOn: true, hours: "8"))
    }

    @Test func anUntouchedPartNeverBlocksSaving() async throws {
        let server = try ScheduleServer { workspace in
            workspace.autostartSchedule = "CRON_TZ=UTC 0 9,17 * * 1"
        }
        let model = makeModel(server)
        await model.load()
        #expect(model.startProblem == nil)
        model.autostop = AutostopForm(isOn: true, hours: "2")
        #expect(model.canSave)
        model.autostart.days = [.monday, .friday]
        #expect(model.startProblem == .time)
        #expect(!model.canSave)
    }

    @Test func anEditDuringASaveSurvives() async throws {
        let server = try ScheduleServer()
        let model = makeModel(server)
        await model.load()
        server.editDuringSave = true
        model.autostart.time = ClockTime(hour: 7, minute: 5)
        _ = await model.save()
        #expect(model.autostop.hours == "3")
        #expect(server.log.calls == ["autostart CRON_TZ=UTC 05 07 * * 1-5"])
        #expect(model.canSave)
    }

    @Test func aFailedLoadCanBeRepeated() async throws {
        let server = try ScheduleServer()
        server.failNextTemplateRead()
        let model = makeModel(server)
        await model.load()
        #expect(model.loadError != nil)
        await model.load()
        #expect(model.loadError == nil)
        #expect(model.template != nil)
    }
}
