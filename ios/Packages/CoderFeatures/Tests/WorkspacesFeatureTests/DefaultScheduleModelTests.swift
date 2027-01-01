import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import Testing
@testable import WorkspacesFeature

private func scheduleBody(_ ttl: Int64? = 28_800_000, autostart: String = "") -> [String: JSONValue] {
    var body: [String: JSONValue] = ["autostart_schedule": .string(autostart)]
    if let ttl { body["ttl_ms"] = .number(Double(ttl)) }
    return body
}

private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    private var continuations: [CheckedContinuation<Void, any Error>] = []

    func wait() async throws {
        try Task.checkCancellation()
        try await withTaskCancellationHandler(
            operation: {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    self.lock.withLock {
                        if Task.isCancelled {
                            continuation.resume(throwing: CancellationError())
                        } else if self.opened {
                            continuation.resume()
                        } else {
                            self.continuations.append(continuation)
                        }
                    }
                }
            },
            onCancel: {
                self.lock.withLock {
                    let pending = self.continuations
                    self.continuations.removeAll()
                    for continuation in pending { continuation.resume(throwing: CancellationError()) }
                }
            }
        )
        try Task.checkCancellation()
    }

    func open() {
        lock.withLock {
            opened = true
            let pending = continuations
            continuations.removeAll()
            for continuation in pending { continuation.resume() }
        }
    }
}

private final class DefaultScheduleServer: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String: JSONValue]
    private var putBodies: [[String: JSONValue]] = []
    private var readCount = 0
    private var readFailure: (any Error)?
    private var putFailure: (any Error)?
    private var rows: [Workspace]
    private var gate: Gate?

    init(body: [String: JSONValue] = scheduleBody(), workspaces: [Workspace] = []) {
        stored = body
        rows = workspaces
    }

    var body: [String: JSONValue] {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
    var puts: [[String: JSONValue]] { lock.withLock { putBodies } }
    var reads: Int { lock.withLock { readCount } }
    var readError: (any Error)? {
        get { lock.withLock { readFailure } }
        set { lock.withLock { readFailure = newValue } }
    }
    var putError: (any Error)? {
        get { lock.withLock { putFailure } }
        set { lock.withLock { putFailure = newValue } }
    }
    var putGate: Gate? {
        get { lock.withLock { gate } }
        set { lock.withLock { gate = newValue } }
    }
    var workspaces: [Workspace] {
        get { lock.withLock { rows } }
        set { lock.withLock { rows = newValue } }
    }

    var service: DefaultScheduleService {
        DefaultScheduleService(
            schedule: { try self.read() },
            save: { try await self.write($0) },
            workspaces: { self.workspaces }
        )
    }

    private func read() throws -> [String: JSONValue] {
        try lock.withLock {
            readCount += 1
            if let readFailure { throw readFailure }
            return stored
        }
    }

    private func write(_ body: [String: JSONValue]) async throws -> [String: JSONValue] {
        let failure = lock.withLock {
            stored = body
            putBodies.append(body)
            return putFailure
        }
        if let gate = putGate { try await gate.wait() }
        if let failure { throw failure }
        return body
    }
}

@MainActor
@Suite("Default workspace schedule")
struct DefaultScheduleModelTests {
    private func makeModel(
        _ server: DefaultScheduleServer,
        delay: @escaping @Sendable () async throws -> Void = {}
    ) -> DefaultScheduleModel {
        DefaultScheduleModel(service: server.service, timeZone: "Europe/Berlin", delay: delay)
    }

    @Test("A schedule that was cut is not sent back")
    func nestedTooDeeply() async throws {
        let deep = Data((#"{"a":"# + String(repeating: "[", count: 100) + String(repeating: "]", count: 100) + "}").utf8)
        let cut = try WireJSON.decoder.decode([String: JSONValue].self, from: deep)
        let unread = DefaultScheduleServer(body: scheduleBody().merging(cut) { $1 })
        let first = makeModel(unread)
        await first.refresh().value
        #expect(first.form == nil && first.loadError != nil)

        let server = DefaultScheduleServer()
        let model = makeModel(server)
        await model.refresh().value
        server.body.merge(cut) { $1 }
        model.edit { $0.autostop.hours = "9" }
        await model.flush()?.value
        #expect(model.saveError != nil)
        #expect(server.puts.isEmpty)
    }

    private func workspace(_ id: String) throws -> Workspace {
        try Fixture.workspace { $0.id = id; $0.name = id }
    }

    private func setHours(_ model: DefaultScheduleModel, _ hours: String) {
        model.edit { $0.autostop = AutostopForm(isOn: true, hours: hours) }
    }

    @Test func quickEditsAreSavedOnce() async throws {
        let server = DefaultScheduleServer()
        let gate = Gate()
        let model = makeModel(server, delay: { try await gate.wait() })
        await model.refresh().value
        setHours(model, "4")
        setHours(model, "5")
        #expect(server.puts.isEmpty)
        gate.open()
        await until { server.puts.count == 1 }
        await until {
            model.saved?.form.autostop.hours == "5" && model.toast?.text == "Workspace schedule saved."
        }
        #expect(server.puts.count == 1)
    }

    @Test func anEditTakenBackIsNotSaved() async throws {
        let server = DefaultScheduleServer()
        let model = makeModel(server)
        await model.refresh().value
        model.edit { $0.appliesToExisting = true }
        model.edit { $0.appliesToExisting = false }
        await model.flush()?.value
        #expect(server.puts.isEmpty)
    }

    @Test func closingThePageSavesAtOnce() async throws {
        let server = DefaultScheduleServer()
        let gate = Gate()
        let model = makeModel(server, delay: { try await gate.wait() })
        await model.refresh().value
        setHours(model, "4")
        let save = try #require(model.flush())
        await save.value
        #expect(server.puts.count == 1)
        await model.refresh().value
        #expect(model.form?.autostop.hours == "4")
        #expect(model.flush() == nil)
    }

    @Test func finishSavingWaitsForARunningSave() async throws {
        let server = DefaultScheduleServer()
        let gate = Gate()
        server.putGate = gate
        let model = makeModel(server)
        await model.refresh().value
        setHours(model, "4")
        model.flush()
        await until { server.puts.count == 1 }
        var finished = false
        let task = Task {
            await model.finishSaving()
            finished = true
        }
        for _ in 0..<50 {
            await Task.yield()
        }
        #expect(finished == false)
        gate.open()
        await task.value
        #expect(model.saved?.form.autostop.hours == "4")
        #expect(finished == true)
    }

    @Test func aFailedSaveCanBeTriedAgain() async throws {
        let server = DefaultScheduleServer()
        let model = makeModel(server)
        await model.refresh().value
        model.isShown = true
        server.readError = APIError.http(status: 500, response: nil, body: nil)
        setHours(model, "4")
        await model.flush()?.value
        #expect(model.saveError != nil)
        #expect(model.form?.autostop.hours == "4")
        #expect(model.toast == nil)
        server.readError = nil
        await model.save()?.value
        #expect(model.saved != nil)
        #expect(model.saveError == nil)
        server.readError = APIError.http(status: 500, response: nil, body: nil)
        model.isShown = false
        setHours(model, "5")
        await model.flush()?.value
        #expect(model.toast?.text == "The workspace schedule was not saved.")
    }

    @Test func reopeningKeepsAFailedEdit() async throws {
        let server = DefaultScheduleServer()
        let model = makeModel(server)
        await model.refresh().value
        server.putError = APIError.http(status: 500, response: nil, body: nil)
        setHours(model, "4")
        await model.flush()?.value
        #expect(model.saveError != nil)
        #expect(server.puts.count == 1)
        server.body = scheduleBody()
        server.putError = nil
        await model.refresh().value
        #expect(model.form?.autostop.hours == "4")
        #expect(model.saveError != nil)
        await model.save()?.value
        #expect(server.puts.count == 2)
        #expect(model.saved?.form.autostop.hours == "4")
        #expect(model.saveError == nil)
    }

    @Test func anOlderDeploymentDoesNotOfferIt() async throws {
        let server = DefaultScheduleServer()
        let model = makeModel(server)
        server.readError = APIError.http(status: 500, response: nil, body: nil)
        await model.refresh().value
        #expect(model.isOffered == nil)
        #expect(model.loadError != nil)
        server.readError = APIError.http(status: 404, response: nil, body: nil)
        await model.refresh().value
        #expect(model.isOffered == false)
        server.readError = nil
        await model.refresh().value
        #expect(model.isOffered == true)
        #expect(model.loadError == nil)
    }

    @Test func noDayAndNoWorkspaceAreNotSaved() async throws {
        let first = try workspace("w1")
        let second = try workspace("w2")
        let server = DefaultScheduleServer(workspaces: [first, second])
        let model = makeModel(server)
        await model.refresh().value
        await model.loadWorkspaces()
        let originalStart = try #require(model.saved?.form.autostart)
        model.edit {
            $0.autostart = AutostartForm(isOn: true, days: [], time: ClockTime(hour: 9, minute: 0), timeZone: "UTC")
        }
        await model.flush()?.value
        #expect(model.startProblem == .days)
        model.edit {
            $0.autostart = originalStart
            $0.appliesToExisting = true
            $0.excludedWorkspaceIDs = ["w1", "w2"]
        }
        await model.flush()?.value
        #expect(model.allExcluded)
        #expect(server.puts.isEmpty)
    }

    @Test func aChangeElsewhereBlocksThePut() async throws {
        let server = DefaultScheduleServer()
        let model = makeModel(server)
        await model.refresh().value
        model.isShown = true
        server.body = scheduleBody(43_200_000)
        setHours(model, "4")
        await model.flush()?.value
        #expect(server.puts.isEmpty)
        #expect(model.changedElsewhere)
        #expect(model.form?.autostop.hours == "12")
        setHours(model, "6")
        await model.flush()?.value
        #expect(server.puts.count == 1)
        #expect(server.puts.last?["ttl_ms"]?.doubleValue == 21_600_000)
        #expect(!model.changedElsewhere)

        let otherServer = DefaultScheduleServer()
        let other = makeModel(otherServer)
        await other.refresh().value
        otherServer.body = scheduleBody(43_200_000)
        setHours(other, "4")
        await other.flush()?.value
        #expect(otherServer.puts.isEmpty)
        #expect(!other.changedElsewhere)
        #expect(other.toast?.text == "The schedule was changed somewhere else, so your change was not saved.")
    }

    @Test func aLostAnswerIsNotSentTwice() async throws {
        let server = DefaultScheduleServer()
        let model = makeModel(server)
        await model.refresh().value
        model.isShown = true
        server.putError = APIError.http(status: 500, response: nil, body: nil)
        setHours(model, "4")
        await model.flush()?.value
        #expect(model.saveError != nil)
        #expect(server.puts.count == 1)
        server.putError = nil
        await model.save()?.value
        #expect(server.puts.count == 1)
        #expect(model.saveError == nil)
    }

    @Test func anEditAfterALostAnswerIsSaved() async throws {
        let server = DefaultScheduleServer()
        let model = makeModel(server)
        await model.refresh().value
        model.isShown = true
        server.putError = APIError.http(status: 500, response: nil, body: nil)
        setHours(model, "4")
        await model.flush()?.value
        #expect(model.saveError != nil)
        server.putError = nil
        setHours(model, "6")
        await model.flush()?.value
        #expect(server.puts.count == 2)
        #expect(server.puts.last?["ttl_ms"]?.doubleValue == 21_600_000)
        #expect(model.saveError == nil)
    }

    @Test func aRefreshShowsNewValues() async throws {
        let server = DefaultScheduleServer()
        let model = makeModel(server)
        await model.refresh().value
        server.body = scheduleBody(43_200_000)
        await model.refresh().value
        #expect(model.form?.autostop.hours == "12")
        #expect(model.saved?.form.autostop.hours == "12")
        #expect(!model.changedElsewhere)
    }

    @Test func aRefreshKeepsAnInvalidEdit() async throws {
        let cron = "CRON_TZ=UTC 0 9 * * 1"
        let server = DefaultScheduleServer(body: scheduleBody(autostart: cron))
        let model = makeModel(server)
        await model.refresh().value
        model.edit { $0.autostart.days = [] }
        await model.flush()?.value
        #expect(model.startProblem == .days)
        server.body = scheduleBody(43_200_000, autostart: cron)
        await model.refresh().value
        #expect(model.form?.autostart.days.isEmpty == true)
        #expect(model.startProblem == .days)
    }

    @Test func anEditDuringASaveIsKept() async throws {
        let server = DefaultScheduleServer()
        let gate = Gate()
        server.putGate = gate
        let model = makeModel(server)
        await model.refresh().value
        setHours(model, "5")
        let first = try #require(model.flush())
        await until { server.puts.count == 1 }
        setHours(model, "6")
        let second = try #require(model.flush())
        gate.open()
        await first.value
        await second.value
        #expect(server.puts.count == 2)
        #expect(server.puts.last?["ttl_ms"]?.doubleValue == 21_600_000)
        #expect(model.form?.autostop.hours == "6")
        #expect(model.saved?.form.autostop.hours == "6")
    }
}
