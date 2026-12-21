import CoderAPI
import CoderModels
import Foundation
import Observation

/// The Workspaces list's Select mode (`WorkspacesPage.tsx`,
/// `batchActions.ts`): the checked rows, what each action applies to, the
/// confirmations, and the run, at most `concurrency` workspaces at a time,
/// with a result for each row.
@MainActor
@Observable
public final class WorkspaceBatchModel {
    /// Begins background time named `name`; `onExpire` runs when the system
    /// takes it back. Returns the call that ends it.
    public typealias BeginBackgroundTask = @MainActor (_ name: String, _ onExpire: @escaping @MainActor () -> Void) -> @MainActor () -> Void

    public struct Progress: Equatable, Sendable {
        public var action: WorkspaceBatchAction
        public var total: Int
        public var completed: Int
        /// Updates waiting for a running workspace's stop, by ID, in the
        /// order they began.
        public var waiting: [String]
    }

    public struct Entry: Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
    }

    /// A run that did not do everything: the banner above the list.
    public struct Summary: Equatable, Sendable {
        public var action: WorkspaceBatchAction
        public var total: Int
        public var succeeded: Int
        public var failed: [Entry]
        public var notStarted: [Entry]
        public var resumes: [Entry]
    }

    public struct Announcement: Equatable, Sendable {
        public let id = UUID()
        public var text: String
    }

    public let list: WorkspacesListModel
    public let actions: WorkspaceActionsModel
    @ObservationIgnored private let concurrency: Int
    @ObservationIgnored private let beginBackgroundTask: BeginBackgroundTask

    public private(set) var isSelecting = false
    public private(set) var selection: Set<String> = []
    public private(set) var progress: Progress?
    public private(set) var summary: Summary?
    /// The last run's result for each of its rows.
    public private(set) var outcomes: [String: WorkspaceBatchOutcome] = [:]
    public var isConfirmingStop = false
    public var isReviewingUpdate = false
    public let allowsDelete: Bool
    public private(set) var deleteReview: WorkspaceBatchDeleteReview?
    public var acknowledgesRisks = false
    /// Template version names by ID, for the update review.
    public private(set) var versionNames: [String: String] = [:]
    /// What VoiceOver should say; the view posts each new one.
    public private(set) var announcement: Announcement?

    @ObservationIgnored private var lastQuery: String?
    @ObservationIgnored private var cancelsRemaining = false
    @ObservationIgnored private var names: [String: String] = [:]
    @ObservationIgnored private var pending: ArraySlice<Workspace> = []

    public init(
        list: WorkspacesListModel,
        actions: WorkspaceActionsModel,
        concurrency: Int = 4,
        allowsDelete: Bool = true,
        beginBackgroundTask: @escaping BeginBackgroundTask = { _, _ in {} }
    ) {
        self.list = list
        self.actions = actions
        self.concurrency = concurrency
        self.allowsDelete = allowsDelete
        self.beginBackgroundTask = beginBackgroundTask
    }

    // MARK: Selection

    public var isRunning: Bool { progress != nil }

    /// The checked rows in list order, as they are now.
    public var selectedWorkspaces: [Workspace] {
        (list.workspaces ?? []).filter { selection.contains($0.id) }
    }

    public var title: String {
        selection.isEmpty ? L10n.string("batch.title.none") : L10n.format("batch.title.count", selection.count)
    }

    public var checkableIDs: [String] {
        (list.workspaces ?? []).filter(WorkspaceBatchEligibility.canCheck).map(\.id)
    }

    public var allSelected: Bool {
        let ids = checkableIDs
        return !ids.isEmpty && ids.allSatisfy(selection.contains)
    }

    /// Select mode, with `workspaceID` checked (the row's "Select").
    public func begin(selecting workspaceID: String? = nil) {
        guard !isSelecting else { return }
        isSelecting = true
        lastQuery = list.query
        if let workspaceID { setSelection([workspaceID]) }
    }

    /// Done. A run keeps going; its results then show nowhere.
    public func end() {
        guard !isRunning else { return }
        cancelDelete()
        isSelecting = false
        selection = []
        outcomes = [:]
        summary = nil
        isConfirmingStop = false
        isReviewingUpdate = false
    }

    /// The checks the list sets. Locked while a batch runs; deleting and
    /// pending rows never take one.
    public func setSelection(_ ids: Set<String>) {
        guard !isRunning else { return }
        let checkable = Set(checkableIDs)
        let next = ids.filter(checkable.contains)
        if selection != next { cancelDelete() }
        selection = next
    }

    public func toggleSelectAll() {
        setSelection(allSelected ? [] : Set(checkableIDs))
    }

    /// A new query starts over (`WorkspacesPage.tsx:55-65`); a next page or
    /// a refresh keeps the checks of the rows still listed.
    public func listChanged(query: String, ids: [String]?) {
        defer { lastQuery = query }
        guard isSelecting, !isRunning else { return }
        if let lastQuery, lastQuery != query {
            cancelDelete()
            selection = []
            outcomes = [:]
            summary = nil
            return
        }
        if let ids {
            selection.formIntersection(ids)
            if let deleteReview, selection != deleteReview.selection { cancelDelete() }
        }
    }

    // MARK: Actions

    private var busy: Set<String> {
        Set(actions.inFlight.keys).union(actions.sequences.keys)
    }

    public func eligible(_ action: WorkspaceBatchAction) -> [Workspace] {
        if action == .delete && !allowsDelete { return [] }
        return WorkspaceBatchEligibility.eligible(
            action, in: selectedWorkspaces, isOwner: actions.isOwner, currentUserID: actions.currentUserID, busy: busy
        )
    }

    public func label(_ action: WorkspaceBatchAction) -> String {
        action.label(eligible: eligible(action).count, selected: selection.count)
    }

    /// The count in `label(_:)`, for the icon-only bar.
    public func shownCount(_ action: WorkspaceBatchAction) -> Int? {
        action.shownCount(eligible: eligible(action).count, selected: selection.count)
    }

    public func accessibilityLabel(_ action: WorkspaceBatchAction) -> String {
        action.accessibilityLabel(eligible: eligible(action).count)
    }

    public func perform(_ action: WorkspaceBatchAction) {
        guard !isRunning, deleteReview == nil else { return }
        switch action {
        case .delete:
            reviewDeletion(of: eligible(.delete))
        case .stop:
            if !eligible(.stop).isEmpty { isConfirmingStop = true }
        case .update:
            acknowledgesRisks = false
            isReviewingUpdate = true
            loadVersionNames()
        case .start, .favorite, .unfavorite:
            execute(action, eligible(action))
        }
    }

    /// `BatchStopConfirmation.tsx:19-32`, for the running workspaces only.
    public var stopTitle: String { L10n.plural("batch.stop.title", eligible(.stop).count) }
    public var stopMessage: String { L10n.plural("batch.stop.message", eligible(.stop).count) }
    /// `stopMessage` at accessibility sizes, where the dialog is a narrow
    /// column and the long copy ran past Cancel.
    public var stopShortMessage: String { L10n.string("batch.stop.shortMessage") }

    public func confirmStop() {
        isConfirmingStop = false
        execute(.stop, eligible(.stop))
    }

    public var updateReview: WorkspaceBatchUpdateReview { WorkspaceBatchUpdateReview(selectedWorkspaces) }

    public var canSubmitUpdate: Bool {
        let review = updateReview
        return !eligible(.update).isEmpty && review.transitioning.isEmpty && (!review.hasRunning || acknowledgesRisks)
    }

    public func confirmUpdate() {
        guard canSubmitUpdate else { return }
        isReviewingUpdate = false
        execute(.update, eligible(.update))
    }

    /// The new version of each ready workspace (`WorkspacesPage.tsx:186-205`).
    private func loadVersionNames() {
        let service = actions.service
        for id in Set(updateReview.ready.map(\.templateActiveVersionID)) where versionNames[id] == nil {
            Task {
                guard let version = try? await service.templateVersion(id) else { return }
                versionNames[id] = version.name
            }
        }
    }

    func canReviewDelete(_ workspace: Workspace) -> Bool {
        allowsDelete && !isSelecting && !WorkspaceBatchEligibility.eligible(
            .delete, in: [workspace], isOwner: actions.isOwner, currentUserID: actions.currentUserID, busy: busy
        ).isEmpty
    }

    func reviewDelete(_ workspace: Workspace) {
        guard let current = list.workspaces?.first(where: { $0.id == workspace.id }), canReviewDelete(current) else { return }
        begin(selecting: current.id)
        perform(.delete)
    }

    private func reviewDeletion(of targets: [Workspace]) {
        guard isSelecting, deleteReview == nil, !targets.isEmpty else { return }
        deleteReview = WorkspaceBatchDeleteReview(targets: targets, selection: selection, query: list.query)
    }

    func cancelDelete() {
        deleteReview = nil
    }

    func isCurrent(_ review: WorkspaceBatchDeleteReview) -> Bool {
        guard review.query == list.query, review.selection == selection else { return false }
        let current = Dictionary(uniqueKeysWithValues: eligible(.delete).map { ($0.id, $0) })
        return review.targets.allSatisfy { target in
            guard let workspace = current[target.id] else { return false }
            return WorkspaceBatchDeleteReview.matches(target, workspace)
        }
    }

    public func proceedDelete(_ review: WorkspaceBatchDeleteReview) {
        guard !isRunning, deleteReview?.id == review.id, deleteReview?.step == review.step, isCurrent(review) else { return }
        switch review.step {
        case .consequences: deleteReview?.step = .workspaces
        case .workspaces: deleteReview?.step = .resources
        case .resources:
            deleteReview = nil
            execute(.delete, review.targets)
        }
    }

    /// Sends nothing more; requests already sent finish.
    public func cancelRemaining() {
        cancelsRemaining = true
    }

    /// The failed and unsent rows of the last run that still qualify.
    func retryTargets(_ summary: Summary) -> [Workspace] {
        let ids = Set((summary.failed + summary.notStarted).map(\.id))
        return eligible(summary.action).filter { ids.contains($0.id) }
    }

    public func retry() {
        guard let summary, !isRunning else { return }
        let targets = retryTargets(summary)
        if summary.action == .delete {
            reviewDeletion(of: targets)
        } else {
            execute(summary.action, targets)
        }
    }

    public func dismissSummary() {
        summary = nil
    }

    // MARK: Running

    public var progressText: String? {
        guard let progress else { return nil }
        let text = progress.action.progress(min(progress.completed + 1, progress.total), of: progress.total)
        guard let first = progress.waiting.first else { return text }
        let name = names[first] ?? ""
        let waiting = progress.waiting.count == 1
            ? L10n.format("batch.progress.waiting", name)
            : L10n.format("batch.progress.waitingMore", name, progress.waiting.count - 1)
        return "\(text) \(waiting)"
    }

    private func execute(_ action: WorkspaceBatchAction, _ targets: [Workspace]) {
        guard !isRunning, deleteReview == nil, !targets.isEmpty else { return }
        summary = nil
        cancelsRemaining = false
        for workspace in targets {
            outcomes[workspace.id] = nil
            names[workspace.id] = workspace.name
        }
        progress = Progress(action: action, total: targets.count, completed: 0, waiting: [])
        announce(L10n.plural("batch.announce.\(action.rawValue)", targets.count))
        // Out of background time, nothing more is sent; what was sent
        // finishes when the app runs again, and the rest shows as not
        // started.
        let end = beginBackgroundTask("workspace.batch") { [weak self] in self?.cancelsRemaining = true }
        let query = list.query
        pending = targets[...]
        Task {
            // `concurrency` workers take the next workspace as each finishes.
            let workers = (0..<min(concurrency, targets.count)).map { _ in
                Task { @MainActor [self] in
                    while !cancelsRemaining, let next = pending.popFirst() {
                        outcomes[next.id] = await run(action, next, query: query)
                        progress?.completed += 1
                    }
                }
            }
            for worker in workers { await worker.value }
            for workspace in pending { outcomes[workspace.id] = .notStarted }
            pending = []
            finish(action, targets)
            end()
        }
    }

    private func run(_ action: WorkspaceBatchAction, _ workspace: Workspace, query: String) async -> WorkspaceBatchOutcome {
        do {
            switch action {
            case .delete:
                // A target may have changed while waiting behind other
                // workers, or since the last list poll. Recheck both copies.
                let fresh: Workspace
                do {
                    fresh = try await actions.service.workspace(workspace.ownerName, workspace.name)
                } catch {
                    return cancelsRemaining ? .notStarted : Self.failure(error)
                }
                guard !cancelsRemaining, query == list.query,
                      let current = eligible(.delete).first(where: { $0.id == workspace.id }),
                      WorkspaceBatchDeleteReview.matches(workspace, current),
                      WorkspaceBatchDeleteReview.matches(workspace, fresh),
                      WorkspaceBatchEligibility.canCheck(fresh), fresh.latestBuild.status != .deleted else { return .notStarted }
                try await actions.batchDelete(workspace)
            case .start: try await actions.batchBuild(.start, workspace)
            case .stop: try await actions.batchBuild(.stop, workspace)
            case .favorite: try await actions.batchSetFavorite(workspace, true)
            case .unfavorite: try await actions.batchSetFavorite(workspace, false)
            case .update: return await update(workspace)
            }
            return .succeeded
        } catch {
            return Self.failure(error)
        }
    }

    private func update(_ workspace: Workspace) async -> WorkspaceBatchOutcome {
        let outcome = await actions.batchUpdate(workspace) { [weak self] in
            self?.progress?.waiting.append(workspace.id)
        }
        progress?.waiting.removeAll { $0 == workspace.id }
        switch outcome {
        case .started:
            return .succeeded
        case .superseded:
            return .failed(message: L10n.string("batch.outcome.superseded"), detail: nil)
        case .suspended:
            return .resumes
        case .needsParameters:
            return .failed(message: L10n.string("batch.outcome.parameters"), detail: nil)
        case .failed(let error, let leftStopped):
            guard case .failed(let message, let detail) = Self.failure(error) else { return .succeeded }
            let stopped = L10n.string("error.leftStopped")
            return .failed(message: message, detail: leftStopped ? [detail, stopped].compactMap { $0 }.joined(separator: "\n") : detail)
        }
    }

    static func failure(_ error: any Error) -> WorkspaceBatchOutcome {
        switch error {
        case WorkspaceActionsModel.SequenceError.stopCanceled:
            .failed(message: L10n.string("error.stopCanceled"), detail: nil)
        default:
            .failed(message: errorMessage(error, fallback: L10n.string("error.list")), detail: errorDetail(error))
        }
    }

    /// One refetch for the whole run (`WorkspacesPage.tsx:154-163`). All
    /// done: a toast and the end of Select mode, as the web resets its
    /// checks. Otherwise the banner, with what is left still checked.
    private func finish(_ action: WorkspaceBatchAction, _ targets: [Workspace]) {
        progress = nil
        actions.cache.invalidateWorkspaceListQueries()
        func entries(_ match: (WorkspaceBatchOutcome) -> Bool) -> [Entry] {
            targets.filter { outcomes[$0.id].map(match) ?? false }.map { Entry(id: $0.id, name: $0.name) }
        }
        let failed = entries { if case .failed = $0 { true } else { false } }
        let notStarted = entries { $0 == .notStarted }
        let resumes = entries { $0 == .resumes }
        let succeeded = targets.count - failed.count - notStarted.count - resumes.count
        guard succeeded < targets.count else {
            let text = action.finished(succeeded)
            actions.showBatchToast(text)
            announce(text)
            end()
            return
        }
        let summary = Summary(
            action: action, total: targets.count, succeeded: succeeded, failed: failed, notStarted: notStarted, resumes: resumes
        )
        self.summary = summary
        selection = Set((failed + notStarted + resumes).map(\.id))
        announce(summaryText(summary))
    }

    /// "Stopped 3 of 5 workspaces. 1 failed. 1 not started."
    public func summaryText(_ summary: Summary) -> String {
        var parts = [summary.action.summary(succeeded: summary.succeeded, of: summary.total)]
        if !summary.failed.isEmpty { parts.append(L10n.format("batch.summary.failed", summary.failed.count)) }
        if !summary.notStarted.isEmpty { parts.append(L10n.format("batch.summary.notStarted", summary.notStarted.count)) }
        if !summary.resumes.isEmpty { parts.append(L10n.format("batch.summary.resumes", summary.resumes.count)) }
        return parts.joined(separator: " ")
    }

    private func announce(_ text: String) {
        announcement = Announcement(text: text)
    }
}
