import CoderAPI
import CoderModels
import CoderTestSupport
import Foundation
import QueryCache
import Testing
@testable import WorkspacesFeature

@Suite("Batch eligibility")
struct WorkspaceBatchEligibilityTests {
    func eligible(_ action: WorkspaceBatchAction, _ workspaces: [Workspace], busy: Set<String> = []) -> [String] {
        WorkspaceBatchEligibility.eligible(action, in: workspaces, isOwner: false, currentUserID: batchOwner, busy: busy).map(\.id)
    }

    @Test("Start takes stopped workspaces that need no update first and have nothing running")
    func start() throws {
        let workspaces = [
            try batchWorkspace("stopped", .stopped),
            try batchWorkspace("must-update", .stopped) { $0.outdated = true; $0.templateRequireActiveVersion = true },
            try batchWorkspace("busy", .stopped),
            try batchWorkspace("failed", .failed),
            try batchWorkspace("running", .running),
        ]
        #expect(eligible(.start, workspaces, busy: ["busy"]) == ["stopped"])
    }

    @Test("Stop takes running workspaces only")
    func stop() throws {
        let workspaces = try [WorkspaceStatus.running, .stopped, .starting, .failed].map { try batchWorkspace("\($0)", $0) }
        #expect(eligible(.stop, workspaces + [try batchWorkspace("busy", .running)], busy: ["busy"]) == ["running"])
    }

    @Test("Update takes outdated workspaces that are not dormant")
    func update() throws {
        let workspaces = [
            try batchWorkspace("outdated", .stopped) { $0.outdated = true },
            try batchWorkspace("current", .stopped),
            try batchWorkspace("dormant", .stopped) { $0.outdated = true; $0.dormantAt = timestamp(referenceNow) },
        ]
        #expect(eligible(.update, workspaces) == ["outdated"])
    }

    @Test("A workspace whose template is unavailable cannot be checked; without the field it can")
    func templateUnavailable() throws {
        #expect(!WorkspaceBatchEligibility.canCheck(try batchWorkspace("hidden", .running) { $0.templateLoaded = false }))
        #expect(WorkspaceBatchEligibility.canCheck(try batchWorkspace("loaded", .running) { $0.templateLoaded = true }))
        #expect(WorkspaceBatchEligibility.canCheck(try batchWorkspace("older-server", .running)))
    }

    @Test("Favorite and Unfavorite take the user's own workspaces in the other state")
    func favorites() throws {
        let workspaces = [
            try batchWorkspace("plain", .running),
            try batchWorkspace("starred", .running) { $0.favorite = true },
            try batchWorkspace("theirs", .running) { $0.ownerID = "someone-else" },
        ]
        #expect(eligible(.favorite, workspaces) == ["plain"])
        #expect(eligible(.unfavorite, workspaces) == ["starred"])
    }
}

@MainActor
@Suite("Batch selection")
struct WorkspaceSelectionTests {
    @Test("Pending and deleting rows cannot be checked, and Select All checks the rest")
    func checkable() async throws {
        let fleet = Fleet([
            try batchWorkspace("a", .running), try batchWorkspace("pending", .pending),
            try batchWorkspace("deleting", .deleting), try batchWorkspace("b", .stopped),
        ])
        let batch = await makeBatch(fleet)
        batch.begin()
        batch.setSelection(["a", "pending", "deleting"])
        #expect(batch.selection == ["a"])
        batch.toggleSelectAll()
        #expect(batch.selection == ["a", "b"])
        #expect(batch.allSelected)
        #expect(batch.title == "2 Selected")
        batch.toggleSelectAll()
        #expect(batch.selection.isEmpty)
    }

    @Test("A new search or segment clears the checks", arguments: [false, true])
    func queryChange(segment: Bool) async throws {
        let fleet = Fleet([try batchWorkspace("a", .running), try batchWorkspace("b", .stopped)])
        let batch = await makeBatch(fleet)
        batch.begin(selecting: "a")
        if segment { batch.list.selectSegment(.running) } else { batch.list.setSearchText("a") }
        batch.listChanged(query: batch.list.query, ids: batch.list.workspaces?.map(\.id))
        #expect(batch.selection.isEmpty)
        #expect(batch.isSelecting)
    }

    @Test("A next page keeps the checks; a refresh drops rows no longer listed")
    func pagesAndRefresh() async throws {
        let fleet = Fleet([try batchWorkspace("a", .running), try batchWorkspace("b", .stopped)])
        let batch = await makeBatch(fleet)
        batch.begin()
        batch.setSelection(["a", "b"])
        batch.listChanged(query: batch.list.query, ids: ["a", "b", "c"])
        #expect(batch.selection == ["a", "b"])
        batch.listChanged(query: batch.list.query, ids: ["b", "c"])
        #expect(batch.selection == ["b"])
    }

    @Test("What an action applies to follows the rows as the list refreshes")
    func liveEligibility() async throws {
        let fleet = Fleet([try batchWorkspace("a", .running)])
        let batch = await makeBatch(fleet)
        batch.begin(selecting: "a")
        #expect(batch.eligible(.stop).map(\.id) == ["a"])
        #expect(batch.label(.start) == "Start")

        _ = try await fleet.service.stop("a")
        await batch.list.refresh()
        #expect(batch.eligible(.stop).isEmpty)
        #expect(batch.eligible(.start).isEmpty)
        #expect(batch.accessibilityLabel(.stop) == L10n.string("batch.a11y.stop.none"))
    }

    @Test("The count on an action shows when fewer than the selection qualify")
    func countedLabel() async throws {
        let fleet = Fleet([try batchWorkspace("a", .running), try batchWorkspace("b", .stopped)])
        let batch = await makeBatch(fleet)
        batch.begin()
        batch.toggleSelectAll()
        #expect(batch.label(.stop) == "Stop (1)")
        #expect(batch.label(.favorite) == "Favorite")
    }

    @Test("Done clears the checks and the last run's results")
    func done() async throws {
        let fleet = Fleet([try batchWorkspace("a", .stopped)])
        fleet.fail(["a"])
        let batch = await makeBatch(fleet)
        batch.begin(selecting: "a")
        batch.perform(.start)
        await until { batch.summary != nil }
        batch.end()
        #expect(!batch.isSelecting)
        #expect(batch.selection.isEmpty)
        #expect(batch.outcomes.isEmpty)
        #expect(batch.summary == nil)
    }
}

@MainActor
@Suite("Batch runs")
struct WorkspaceBatchRunnerTests {
    func stopped(_ count: Int) throws -> [Workspace] {
        try (1...count).map { try batchWorkspace("ws-\($0)", .stopped) }
    }

    func selectAll(_ batch: WorkspaceBatchModel) {
        batch.begin()
        batch.toggleSelectAll()
    }

    @Test("No more than four requests are in flight, and progress counts the finished ones")
    func concurrencyAndProgress() async throws {
        let fleet = Fleet(try stopped(6))
        fleet.hold()
        let batch = await makeBatch(fleet)
        selectAll(batch)
        batch.perform(.start)
        await until { fleet.inFlight == 4 }
        try await Task.sleep(for: .milliseconds(20))
        #expect(fleet.inFlight == 4)
        #expect(batch.progressText == "Starting 1 of 6…")
        batch.setSelection([])
        #expect(batch.selection.count == 6)

        fleet.allow(2)
        await until { batch.progress?.completed == 2 }
        #expect(batch.progressText == "Starting 3 of 6…")
        fleet.open()
        await until { !batch.isRunning }
        #expect(fleet.maxInFlight == 4)
        #expect(fleet.log.calls.filter { $0.hasPrefix("start") }.count == 6)
    }

    @Test("Start sends each workspace's latest build version")
    func startVersion() async throws {
        let fleet = Fleet([try batchWorkspace("a", .stopped) { $0.templateActiveVersionID = "newer" }])
        let batch = await makeBatch(fleet)
        batch.begin(selecting: "a")
        batch.perform(.start)
        await until { !batch.isRunning }
        #expect(fleet.log.calls.contains("start a version-a"))
    }

    @Test("All done: one refetch, a toast, and Select mode ends")
    func allSucceeded() async throws {
        let fleet = Fleet(try stopped(3))
        let batch = await makeBatch(fleet)
        let lists = fleet.log.calls.filter { $0 == "list" }.count
        selectAll(batch)
        batch.perform(.start)
        await until { !batch.isRunning && fleet.log.calls.filter { $0 == "list" }.count == lists + 1 }
        try await Task.sleep(for: .milliseconds(20))
        #expect(fleet.log.calls.filter { $0 == "list" }.count == lists + 1)
        #expect(batch.actions.toast?.text == "Started 3 workspaces.")
        #expect(batch.actions.toast?.style == .success)
        #expect(!batch.isSelecting)
        #expect(batch.summary == nil)
    }

    @Test("Stop asks first, for the running workspaces only")
    func stopConfirmation() async throws {
        let fleet = Fleet([try batchWorkspace("a", .running), try batchWorkspace("b", .stopped), try batchWorkspace("c", .running)])
        let batch = await makeBatch(fleet)
        selectAll(batch)
        batch.perform(.stop)
        #expect(batch.isConfirmingStop)
        #expect(batch.stopTitle == "Stop 2 workspaces")
        #expect(!fleet.log.calls.contains { $0.hasPrefix("stop") })
        batch.confirmStop()
        await until { !batch.isRunning }
        #expect(Set(fleet.log.calls.filter { $0.hasPrefix("stop") }) == ["stop a", "stop c"])
    }

    @Test func offlineNothingIsEligible() async throws {
        let fleet = Fleet([try batchWorkspace("a", .running), try batchWorkspace("b", .running)])
        let batch = await makeBatch(fleet)
        selectAll(batch)
        #expect(batch.eligible(.stop).count == 2)
        let selected = batch.selection

        batch.actions.isServerUnreachable = { true }
        #expect(batch.eligible(.stop).isEmpty)
        #expect(batch.eligible(.favorite).isEmpty)
        #expect(batch.eligible(.delete).isEmpty)
        batch.confirmStop()
        #expect(!fleet.log.calls.contains { $0.hasPrefix("stop") })

        batch.actions.isServerUnreachable = { false }
        #expect(batch.eligible(.stop).count == 2)
        #expect(batch.selection == selected)
    }

    @Test("A partial failure keeps the failed rows checked, with their errors and a summary")
    func partialFailure() async throws {
        let fleet = Fleet(try stopped(3))
        fleet.fail(["ws-2"])
        let batch = await makeBatch(fleet)
        selectAll(batch)
        batch.perform(.start)
        await until { !batch.isRunning }
        let summary = try #require(batch.summary)
        #expect(summary.succeeded == 2)
        #expect(summary.failed.map(\.name) == ["ws-2"])
        #expect(batch.summaryText(summary) == "Started 2 of 3 workspaces. 1 failed.")
        #expect(batch.outcomes["ws-1"] == .succeeded)
        #expect(batch.outcomes["ws-2"] == .failed(message: "Internal error.", detail: "boom ws-2"))
        #expect(batch.selection == ["ws-2"])
        #expect(batch.isSelecting)
        #expect(batch.actions.toast == nil)
    }

    @Test("A failed row that lost its template during the run is not left checked")
    func templateLostDuringRun() async throws {
        let fleet = Fleet(try stopped(2))
        fleet.fail(["ws-1", "ws-2"])
        fleet.hold()
        let batch = await makeBatch(fleet)
        selectAll(batch)
        batch.perform(.start)
        await until { fleet.inFlight == 2 }
        fleet.change("ws-2") { $0.templateLoaded = false }
        await batch.list.refresh()
        fleet.open()
        await until { !batch.isRunning }
        let summary = try #require(batch.summary)
        #expect(Set(summary.failed.map(\.id)) == ["ws-1", "ws-2"])
        #expect(batch.selection == ["ws-1"])
        #expect(batch.retryTargets(summary).map(\.id) == ["ws-1"])
    }

    @Test("Retry sends only the failed rows that still qualify")
    func retry() async throws {
        let fleet = Fleet(try stopped(3))
        fleet.fail(["ws-2", "ws-3"])
        let batch = await makeBatch(fleet)
        selectAll(batch)
        batch.perform(.start)
        await until { !batch.isRunning }
        fleet.fail([])
        // ws-3 started elsewhere meanwhile.
        _ = try await fleet.service.start("ws-3", "x")
        await batch.list.refresh()

        let before = fleet.log.calls.count
        batch.retry()
        await until { !batch.isRunning }
        #expect(fleet.log.calls.dropFirst(before).filter { $0.hasPrefix("start") } == ["start ws-2 version-ws-2"])
        #expect(batch.actions.toast?.text == "Started 1 workspace.")
    }

    @Test("Cancel Remaining sends nothing more; the unsent rows show as not started")
    func cancelRemaining() async throws {
        let fleet = Fleet(try stopped(6))
        fleet.hold()
        let batch = await makeBatch(fleet)
        selectAll(batch)
        batch.perform(.start)
        await until { fleet.inFlight == 4 }
        batch.cancelRemaining()
        fleet.open()
        await until { !batch.isRunning }
        #expect(fleet.log.calls.filter { $0.hasPrefix("start") }.count == 4)
        let summary = try #require(batch.summary)
        #expect(summary.succeeded == 4)
        #expect(summary.notStarted.map(\.id) == ["ws-5", "ws-6"])
        #expect(batch.outcomes["ws-6"] == .notStarted)
        #expect(batch.selection == ["ws-5", "ws-6"])
    }

    @Test("Running out of background time leaves the queued rows not started, and ends the background task once")
    func backgroundExpiry() async throws {
        let fleet = Fleet(try stopped(6))
        fleet.hold()
        let time = FakeBackgroundTime()
        let batch = await makeBatch(fleet, background: time)
        selectAll(batch)
        batch.perform(.start)
        await until { fleet.inFlight == 4 }
        #expect(time.names == ["workspace.batch"])
        time.expire()
        fleet.open()
        await until { !batch.isRunning }
        #expect(time.ended == 1)
        let summary = try #require(batch.summary)
        #expect(summary.notStarted.count == 2)
        #expect(batch.summaryText(summary) == "Started 4 of 6 workspaces. 2 not started.")

        batch.retry()
        await until { !batch.isRunning }
        #expect(fleet.log.calls.filter { $0.hasPrefix("start") }.count == 6)
        #expect(time.ended == 2)
    }

    @Test("Favorite sends only the user's own unfavorited workspaces")
    func favorite() async throws {
        let fleet = Fleet([
            try batchWorkspace("a", .running), try batchWorkspace("b", .running) { $0.favorite = true },
            try batchWorkspace("c", .running) { $0.ownerID = "someone-else" },
        ])
        let batch = await makeBatch(fleet)
        selectAll(batch)
        batch.perform(.favorite)
        await until { !batch.isRunning }
        #expect(fleet.log.calls.filter { $0.hasPrefix("favorite") } == ["favorite a true"])
        #expect(batch.actions.toast?.text == "Favorited 1 workspace.")
    }
}

@MainActor
@Suite("Batch update")
struct WorkspaceBatchUpdateTests {
    let offline = APIError.transport(code: NSURLErrorNotConnectedToInternet, description: "The Internet connection appears to be offline.")

    @Test("The review separates ready, up-to-date and dormant workspaces")
    func review() throws {
        let review = WorkspaceBatchUpdateReview([
            try batchWorkspace("ready", .running) { $0.outdated = true },
            try batchWorkspace("current", .stopped),
            try batchWorkspace("dormant", .stopped) { $0.outdated = true; $0.dormantAt = timestamp(referenceNow) },
        ])
        #expect(review.ready.map(\.id) == ["ready"])
        #expect(review.upToDate.map(\.id) == ["current"])
        #expect(review.dormant.map(\.id) == ["dormant"])
        #expect(review.hasRunning)
    }

    @Test("Updating a running workspace needs the acknowledgement; nothing to update cannot submit")
    func acknowledgement() async throws {
        let fleet = Fleet([try batchWorkspace("a", .running) { $0.outdated = true }, try batchWorkspace("b", .stopped)])
        let batch = await makeBatch(fleet)
        batch.begin(selecting: "b")
        batch.perform(.update)
        #expect(batch.isReviewingUpdate)
        #expect(!batch.canSubmitUpdate)

        batch.setSelection(["a", "b"])
        #expect(!batch.canSubmitUpdate)
        batch.acknowledgesRisks = true
        #expect(batch.canSubmitUpdate)
    }

    @Test("A ready workspace still building blocks the update")
    func transitioning() async throws {
        let fleet = Fleet([try batchWorkspace("a", .starting) { $0.outdated = true }])
        let batch = await makeBatch(fleet)
        batch.begin(selecting: "a")
        batch.perform(.update)
        #expect(batch.updateReview.transitioning.map(\.id) == ["a"])
        #expect(!batch.canSubmitUpdate)
        batch.confirmUpdate()
        #expect(!batch.isRunning)
    }

    @Test("An update stops a running workspace, says which it waits for, then builds the active version")
    func waitsForStop() async throws {
        let fleet = Fleet([
            try batchWorkspace("docs-site", .running) { $0.outdated = true },
            try batchWorkspace("api", .stopped) { $0.outdated = true },
        ])
        fleet.holdPolls(true)
        let batch = await makeBatch(fleet)
        batch.begin()
        batch.toggleSelectAll()
        batch.perform(.update)
        batch.acknowledgesRisks = true
        batch.confirmUpdate()
        await until { batch.progress?.waiting == ["docs-site"] && batch.progress?.completed == 1 }
        #expect(batch.progressText == "Updating 2 of 2… waiting for docs-site to stop")

        fleet.holdPolls(false)
        await until { !batch.isRunning }
        let calls = fleet.log.calls.filter { $0.contains("docs-site") }
        #expect(calls.prefix(3) == ["stop docs-site", "poll docs-site \(fleet.workspaces[0].latestBuild.buildNumber - 1)", "change docs-site active-version"])
        #expect(fleet.log.calls.contains("change api active-version"))
        #expect(batch.actions.toast?.text == "Updated 2 workspaces.")
    }

    @Test("An update cut off by the network is kept for the next resume and says so")
    func resumes() async throws {
        let fleet = Fleet([try batchWorkspace("a", .stopped) { $0.outdated = true }])
        let store = WorkspaceSequenceStore.memory()
        var service = fleet.service
        service.changeVersion = { [offline] _, _ in throw offline }
        let actions = makeActions(service, registry: WorkspaceSequenceRegistry(store: store), currentUserID: batchOwner)
        let list = WorkspacesListModel(cache: actions.cache, service: service, canUseAgents: false, sleep: { _ in try await Task.sleep(for: .seconds(3600)) })
        list.start()
        await until { list.workspaces != nil }
        let batch = WorkspaceBatchModel(list: list, actions: actions)
        batch.begin(selecting: "a")
        batch.perform(.update)
        batch.confirmUpdate()
        await until { !batch.isRunning }
        #expect(batch.outcomes["a"] == .resumes)
        #expect(batch.summary?.resumes.map(\.id) == ["a"])
        #expect(store.load().map(\.workspaceID) == ["a"])
        #expect(store.load().first?.templateVersionID == "active-version")
        #expect(actions.sequences.isEmpty)
    }
}

@MainActor
@Suite("Workspaces bar")
struct WorkspacesBarTests {
    @Test("Select keeps its place on a phone: the query label goes first when the bar is tight")
    func queryLabelGivesWaySelect() {
        // iPhone 17e, with the Demo badge: no room for the label beside Select.
        #expect(WorkspacesListView.queryLabelWidth(barWidth: 390, hasBadge: true, hasSelect: true) == nil)
        #expect(WorkspacesListView.queryLabelWidth(barWidth: 390, hasBadge: false, hasSelect: true) == 74)
        #expect(WorkspacesListView.queryLabelWidth(barWidth: 390, hasBadge: true, hasSelect: false) == 66)
        #expect(WorkspacesListView.queryLabelWidth(barWidth: 440, hasBadge: true, hasSelect: true) == nil)
        #expect(WorkspacesListView.queryLabelWidth(barWidth: 1000, hasBadge: true, hasSelect: true) == 220)
        #expect(WorkspacesListView.queryLabelWidth(barWidth: 1000, hasBadge: false, hasSelect: true, isAccessibilitySize: true) == nil)
    }
}
