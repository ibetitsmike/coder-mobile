package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

// The bulk actions of the workspaces list (WorkspacesPageView.tsx:131-189).
internal enum class BatchAction(val build: WorkspaceAction? = null) {
    Start(WorkspaceAction.Start), Stop(WorkspaceAction.Stop), Update(WorkspaceAction.Update), Favorite, Unfavorite, Delete
}

internal sealed interface BatchOutcome {
    data object Done : BatchOutcome
    // The user canceled the rest before it was sent.
    data object NotStarted : BatchOutcome
    class Failed(val error: Exception) : BatchOutcome
}

internal data class BatchProgress(val action: BatchAction, val total: Int, val completed: Int = 0)

internal data class BatchSummary(val action: BatchAction, val total: Int, val failed: Int = 0, val notStarted: Int = 0) {
    val done get() = total - failed - notStarted
}

// What the user confirms before a run.
internal sealed interface BatchReview {
    data object Stop : BatchReview
    data object Update : BatchReview
    // BatchDeleteConfirmation.tsx:23-60: consequences, workspaces, then resources.
    data class Delete(val rows: List<Workspace>, val step: Int = 0) : BatchReview {
        val resources get() = rows.flatMap { it.resources }.groupingBy { it.type }.eachCount()
    }
}

// separateWorkspacesByUpdateType (BatchUpdateModalForm.tsx:56-86). Submitting
// waits until no workspace is changing (BatchUpdateModalForm.tsx:407-423).
internal class UpdateGroups(rows: List<Workspace>) {
    val current = rows.filter { !it.outdated }
    val dormant = rows.filter { it.outdated && it.dormant }
    val changing = rows.filter { it.outdated && !it.dormant && it.build.active }
    val ready = rows.filter { it.can(BatchAction.Update) || it in changing }
    val other = rows - (current + dormant + ready).toSet()
    val running = ready.any { it.build.status == BuildStatus.Running }
}

// The server decides on permissions; these are the actions a status allows.
private val anyAccess = WorkspaceAccess(start = true, stop = true, update = true, siteOwner = false)

internal val Workspace.selectable get() =
    templateLoaded && build.status != BuildStatus.Deleting && build.status != BuildStatus.Pending && build.status != BuildStatus.Deleted

private fun Workspace.can(action: BatchAction) = when (action) {
    BatchAction.Start -> build.status == BuildStatus.Stopped && WorkspaceAction.Start in actions(anyAccess)
    BatchAction.Stop -> build.status == BuildStatus.Running && WorkspaceAction.Stop in actions(anyAccess)
    BatchAction.Update -> WorkspaceAction.Update in actions(anyAccess)
    BatchAction.Favorite -> !favorite
    BatchAction.Unfavorite -> favorite
    BatchAction.Delete -> canDelete
}

// What the user reviewed is what gets deleted.
private fun Workspace.sameAs(other: Workspace) = id == other.id && name == other.name && ownerId == other.ownerId &&
    ownerName == other.ownerName && build.id == other.build.id && resources == other.resources

private const val batchConcurrency = 4

// Selection mode of the workspaces list and its runs. It lives in the
// controller, so a run goes on when the screen closes or rotates.
internal class WorkspaceBatch(private val controller: WorkspaceController, private val scope: CoroutineScope) {
    var selecting by mutableStateOf(false)
        private set
    private var checked by mutableStateOf(emptySet<String>())
    var progress by mutableStateOf<BatchProgress?>(null)
        private set
    var summary by mutableStateOf<BatchSummary?>(null)
        private set
    // A run that did everything, for its message.
    var finished by mutableStateOf<BatchSummary?>(null)
    var review by mutableStateOf<BatchReview?>(null)
        private set
    val outcomes = mutableStateMapOf<String, BatchOutcome>()
    var canceling by mutableStateOf(false)
        private set
    private var job: Job? = null

    private val listed get() = controller.feed.page?.rows.orEmpty()
    val rows get() = listed.filter { it.id in checked }
    val running get() = progress != null
    val allSelected get() = listed.filter { it.selectable }.let { all -> all.isNotEmpty() && all.all { it.id in checked } }

    operator fun contains(row: Workspace) = row.id in checked

    fun begin(row: Workspace? = null) {
        if (selecting) return
        selecting = true
        if (row != null) toggle(row)
    }

    fun end() {
        if (!running) reset(selecting = false)
    }

    private fun reset(selecting: Boolean) {
        this.selecting = selecting
        checked = emptySet()
        review = null
        summary = null
        outcomes.clear()
    }

    fun toggle(row: Workspace) {
        if (running || !row.selectable) return
        checked = if (row.id in checked) checked - row.id else checked + row.id
    }

    fun toggleAll() {
        if (running) return
        checked = if (allSelected) emptySet() else listed.filter { it.selectable }.mapTo(HashSet()) { it.id }
    }

    // A new query starts over (WorkspacesPage.tsx:55-65).
    fun queryChanged() {
        if (selecting && !running) reset(selecting = true)
    }

    // A row that left the list or lost its template loses its check.
    fun listChanged() {
        if (!running && controller.feed.page != null) checked = checked intersect listed.filter { it.templateLoaded }.mapTo(HashSet()) { it.id }
    }

    fun eligible(action: BatchAction): List<Workspace> = rows.filter { row ->
        row.can(action) && if (action == BatchAction.Favorite || action == BatchAction.Unfavorite) row.ownerId == controller.userId
            else !controller.busy(row.id, action.build)
    }

    fun choose(action: BatchAction) = choose(action, eligible(action))

    private fun choose(action: BatchAction, targets: List<Workspace>) {
        if (running) return
        when (action) {
            BatchAction.Update -> review = BatchReview.Update
            BatchAction.Stop -> if (targets.isNotEmpty()) review = BatchReview.Stop
            BatchAction.Delete -> if (targets.isNotEmpty()) review = BatchReview.Delete(targets)
            else -> run(action, targets)
        }
    }

    suspend fun versionName(id: String) = controller.builds.versionName(id)

    fun dismissReview() {
        review = null
    }

    // The reviewed workspaces are still selected and unchanged.
    fun current(review: BatchReview.Delete): Boolean {
        val now = eligible(BatchAction.Delete).associateBy { it.id }
        return review.rows.all { row -> now[row.id]?.sameAs(row) == true }
    }

    // `shown` is the review the button belonged to, so a late tap confirms nothing else.
    fun confirm(shown: BatchReview) {
        if (running || review != shown) return
        when (shown) {
            BatchReview.Stop -> run(BatchAction.Stop, eligible(BatchAction.Stop))
            BatchReview.Update -> if (UpdateGroups(rows).changing.isEmpty()) run(BatchAction.Update, eligible(BatchAction.Update))
            is BatchReview.Delete -> when {
                !current(shown) -> Unit
                shown.step < 2 -> review = shown.copy(step = shown.step + 1)
                else -> run(BatchAction.Delete, shown.rows)
            }
        }
    }

    // The unfinished workspaces of the last run that still qualify.
    val retryable get() = summary?.let { last -> eligible(last.action).filter { it.id in outcomes && outcomes[it.id] != BatchOutcome.Done } }.orEmpty()

    fun retry() {
        val action = summary?.action ?: return
        val targets = retryable
        if (action == BatchAction.Delete) choose(action, targets) else run(action, targets)
    }

    fun dismissSummary() {
        summary = null
    }

    // Requests that were sent finish; nothing more is sent.
    fun cancelRest() {
        canceling = true
    }

    suspend fun join() {
        job?.join()
    }

    fun cancel() {
        job?.cancel()
    }

    private fun run(action: BatchAction, targets: List<Workspace>) {
        if (running || targets.isEmpty()) return
        review = null
        summary = null
        canceling = false
        targets.forEach { outcomes.remove(it.id) }
        progress = BatchProgress(action, targets.size)
        job = scope.launch {
            val pending = ArrayDeque(targets)
            coroutineScope {
                repeat(minOf(batchConcurrency, targets.size)) {
                    launch {
                        while (!canceling) {
                            val row = pending.removeFirstOrNull() ?: break
                            outcomes[row.id] = send(action, row)
                            progress = progress?.let { it.copy(completed = it.completed + 1) }
                        }
                    }
                }
            }
            pending.forEach { outcomes[it.id] = BatchOutcome.NotStarted }
            finish(action, targets)
        }
    }

    private suspend fun send(action: BatchAction, row: Workspace): BatchOutcome = try {
        when (action) {
            BatchAction.Favorite, BatchAction.Unfavorite -> {
                val on = action == BatchAction.Favorite
                controller.builds.setFavorite(row, on)
                controller.feed.patch(row.id) { it.copy(favorite = on) }
                BatchOutcome.Done
            }
            else -> controller.tracked(row, action.build) { build(action, row) }
        }
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        BatchOutcome.Failed(e)
    }

    // A workspace can change while it waits its turn, so each is read again.
    private suspend fun build(action: BatchAction, row: Workspace): BatchOutcome {
        val fresh = controller.builds.current(row)
        check(fresh.build.id == row.build.id && fresh.can(action))
        if (canceling) return BatchOutcome.NotStarted
        if (action.build != null) controller.builds.run(fresh, action.build, asked = true) { controller.feed.refresh() }
        else {
            check(fresh.sameAs(row))
            val build = controller.builds.delete(row, orphan = false)
            controller.feed.patch(row.id) { it.copy(build = build) }
        }
        return BatchOutcome.Done
    }

    // One refresh for the whole run (WorkspacesPage.tsx:154-163).
    private fun finish(action: BatchAction, targets: List<Workspace>) {
        progress = null
        controller.changed()
        val left = targets.filter { outcomes[it.id] != BatchOutcome.Done }
        val notStarted = left.count { outcomes[it.id] == BatchOutcome.NotStarted }
        val result = BatchSummary(action, targets.size, left.size - notStarted, notStarted)
        if (left.isEmpty()) {
            finished = result
            end()
        } else {
            summary = result
            checked = left.mapTo(HashSet()) { it.id }
        }
    }
}
