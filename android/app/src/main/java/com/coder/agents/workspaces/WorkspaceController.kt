package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.R
import com.coder.agents.files.FilesHost
import com.coder.agents.terminal.TerminalHost
import com.coder.agents.terminal.TerminalTarget
import com.coder.agents.terminal.newTerminalToken
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.job
import kotlinx.coroutines.joinAll
import kotlinx.coroutines.launch

// A null action is a delete.
private data class WorkspaceWrite(val id: String, val action: WorkspaceAction?)

internal class WorkspaceFailure(val row: Workspace, val error: Exception, val message: Int = R.string.ws_action_failed)

private class Extend(val buildId: String, val deadline: Instant, val job: Job)

// The chips' counts from the last load of the query without its status chip:
// the server's `count`, and per-status tallies of the loaded rows, which are
// only known once every page is loaded, as a partial tally would show false
// zeroes.
internal class WorkspaceTally(val base: String, val all: Int, val byStatus: Map<BuildStatus, Int>?)

internal class WorkspaceController(
    val userId: String,
    val builds: WorkspaceBuilds,
    private val scope: CoroutineScope,
    // Null in the demo, which has no workspace to connect to.
    private val terminalFor: ((title: String, TerminalTarget) -> TerminalHost)? = null,
    private val filesFor: ((Workspace, WorkspaceAgent) -> FilesHost)? = null,
    private val choicesFor: suspend () -> WorkspaceFilterChoices = { WorkspaceFilterChoices() },
    private val feedFor: (WorkspaceQuery) -> WorkspaceFeed,
) {
    var query by mutableStateOf(WorkspaceQuery())
        private set
    var requestedLog by mutableStateOf<Workspace?>(null)
    var search by mutableStateOf("")
    var feed by mutableStateOf(feedFor(query))
        private set
    var tally by mutableStateOf<WorkspaceTally?>(null)
        private set
    var choices by mutableStateOf(WorkspaceFilterChoices())
        private set
    private val writes = mutableStateMapOf<WorkspaceWrite, Job>()
    private val favorites = mutableMapOf<String, Job>()
    private val extends = mutableStateMapOf<String, Extend>()
    private val schedules = mutableSetOf<Job>()
    private val errors = mutableStateListOf<WorkspaceFailure>()
    val failure get() = errors.firstOrNull()
    var extended by mutableStateOf<Workspace?>(null)
    var scheduled by mutableStateOf<Workspace?>(null)
    val batch = WorkspaceBatch(this, scope)

    fun apply(query: WorkspaceQuery) {
        if (this.query == query) return
        this.query = query
        feed = feedFor(query)
        batch.queryChanged()
    }

    // Called with the page a load just published. Only a query without a
    // status chip can serve the chips' counts.
    fun recordTally(page: WorkspacePage?) {
        if (page == null || query.status != null) return
        tally = WorkspaceTally(query.value, page.total,
            if (page.rows.size == page.total) page.rows.groupingBy { it.build.status }.eachCount() else null)
    }

    // The selected chip shows its own query's count. The others show the last
    // load without a status, unless the selected count proves that one stale.
    fun chipCount(filter: WorkspaceFilter): Int? {
        val total = feed.page?.total
        if (filter.status == query.status) return total
        val known = tally?.takeIf { it.base == query.copy(status = null).value } ?: return null
        val statuses = known.byStatus
        if (total != null && statuses != null && query.status != null && total != (statuses[query.status] ?: 0)) return null
        return if (filter.status == null) known.all else statuses?.let { it[filter.status] ?: 0 }
    }

    // Asks again while a choice is missing. A choice that loaded once stays.
    suspend fun loadChoices() {
        if (!choices.complete) choices = choicesFor().or(choices)
    }

    fun busy(id: String, action: WorkspaceAction? = null): Boolean {
        if (action == WorkspaceAction.Retry && pendingStartClaims.contains(PendingStartClaim(userId, id))) return true
        return writes.keys.any {
            it.id == id && (action != WorkspaceAction.Cancel || it.action == WorkspaceAction.Cancel)
        }
    }

    fun submit(row: Workspace, action: WorkspaceAction, asked: Boolean = false, onResult: (Boolean) -> Unit = {}): Job? {
        if (busy(row.id, action)) return null
        return write(row, action, R.string.ws_action_failed, claimRetry = action == WorkspaceAction.Retry) {
            try {
                builds.run(row, action, asked) { feed.refresh() }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                onResult(false)
                throw e
            }
            onResult(true)
        }
    }

    // Kept here, not in saved state, so rotation keeps the values and the disk
    // never sees them.
    var form by mutableStateOf<ParametersForm?>(null)
        private set

    fun openParameters(row: Workspace, version: String? = null) {
        form?.close()
        form = ParametersForm(row, version, builds, scope).also { it.load() }
    }

    fun closeParameters() {
        form?.close()
        form = null
    }

    var terminal by mutableStateOf<TerminalHost?>(null)
        private set
    val hasTerminal get() = terminalFor != null

    // Each open starts a new session, like the web's terminal page.
    fun openTerminal(row: Workspace, agent: WorkspaceAgent, title: String, command: String? = null) {
        terminal?.close()
        terminal = terminalFor?.invoke(title, TerminalTarget(row.id, agent.id, newTerminalToken(), command))
    }

    fun closeTerminal() {
        terminal?.close()
        terminal = null
    }

    var files by mutableStateOf<FilesHost?>(null)
        private set
    val hasFiles get() = filesFor != null

    fun openFiles(row: Workspace, agent: WorkspaceAgent) {
        files?.close()
        files = filesFor?.invoke(row, agent)
    }

    fun closeFiles() {
        files?.close()
        files = null
    }

    // The build goes on when the form closes; its failure then shows like any
    // other action's.
    fun submitParameters(form: ParametersForm, restart: Boolean): Job? {
        val row = form.row
        val version = form.version
        if (busy(row.id) || version == null || !form.canSubmit) return null
        val action = if (restart) WorkspaceAction.Restart else WorkspaceAction.Start
        return write(row, action, R.string.ws_action_failed) {
            val values = form.submit(action) ?: return@write
            var stopped = false
            try {
                builds.start(row, version, values, restart) { stopped = true; feed.refresh() }
                if (this.form === form) closeParameters()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (this.form !== form) throw e
                form.failed(e, stopped)
            }
        }
    }

    // The returned build shows at once, so the row and its page follow the
    // delete until the list no longer has the workspace.
    fun submitDelete(row: Workspace, orphan: Boolean): Job? {
        if (busy(row.id)) return null
        return write(row, null, R.string.ws_delete_failed) {
            val build = builds.delete(row, orphan)
            feed.patch(row.id) { it.copy(build = build) }
        }
    }

    /** Goes on with the restarts, retries and updates that a closed app left between their stop and their start. */
    fun resume() {
        for (pending in builds.interrupted()) {
            if (busy(pending.workspace)) continue
            var row: Workspace? = null
            val job = write(pending.workspace, pending.action, R.string.ws_action_failed, { row },
                claimRetry = pending.action == WorkspaceAction.Retry) {
                builds.resume(pending, found = { row = it }) { feed.refresh() }
            } ?: continue
        }
    }

    private fun acquireRetryClaim(workspace: String): PendingStartClaim? {
        val claim = PendingStartClaim(userId, workspace)
        return if (pendingStartClaims.add(claim)) claim else null
    }

    private fun write(row: Workspace, action: WorkspaceAction?, message: Int, claimRetry: Boolean = false,
        send: suspend () -> Unit) = write(row.id, action, message, { row }, claimRetry, send)

    // A failure without a workspace has nowhere to show.
    private fun write(id: String, action: WorkspaceAction?, message: Int, row: () -> Workspace?,
        claimRetry: Boolean = false, send: suspend () -> Unit): Job? {
        val claim = if (claimRetry) acquireRetryClaim(id) else null
        if (claimRetry && claim == null) return null
        val write = WorkspaceWrite(id, action)
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                send()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                row()?.let { errors.add(WorkspaceFailure(it, e, message)) }
            } finally {
                writes.remove(write)
                changed()
            }
        }
        writes[write] = job
        job.start()
        if (claim != null) job.invokeOnCompletion { pendingStartClaims.remove(claim) }
        return job
    }

    fun changed() {
        if (query.status != null) tally = null
        feed.refresh()
    }

    // Marks a workspace busy for a batch, which reports its own failures.
    suspend fun <T> tracked(row: Workspace, action: WorkspaceAction?, send: suspend () -> T): T {
        check(!busy(row.id, action))
        val claim = if (action == WorkspaceAction.Retry) acquireRetryClaim(row.id) else null
        check(action != WorkspaceAction.Retry || claim != null)
        val write = WorkspaceWrite(row.id, action)
        writes[write] = currentCoroutineContext().job
        try {
            return send()
        } finally {
            writes.remove(write)
            if (claim != null) pendingStartClaims.remove(claim)
        }
    }

    // toggleFavorite (site/src/api/queries/workspaces.ts:485-508). Only the owner
    // may favorite a workspace, so callers check that first. The star flips at
    // once and flips back if the request fails.
    fun submitFavorite(row: Workspace, detail: WorkspaceDetailFeed? = null): Job? {
        if (row.id in favorites) return null
        fun show(on: Boolean) {
            feed.patch(row.id) { it.copy(favorite = on) }
            detail?.patch(row.id) { it.copy(favorite = on) }
        }
        show(!row.favorite)
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                builds.setFavorite(row, !row.favorite)
                feed.refresh()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                show(row.favorite)
                errors.add(WorkspaceFailure(row, e))
            } finally {
                favorites.remove(row.id)
            }
        }
        favorites[row.id] = job
        job.start()
        return job
    }

    fun dismiss(error: WorkspaceFailure) {
        errors.remove(error)
    }

    // The row with the deadline the user chose, until the server confirms or
    // refuses it. The feeds keep the server's own value underneath.
    fun withPendingDeadline(row: Workspace): Workspace =
        extends[row.id]?.takeIf { it.buildId == row.build.id }?.let { row.withDeadline(it.deadline) } ?: row

    // WorkspaceScheduleControls.tsx:147-176. Each press moves the shown deadline
    // and restarts the wait, so quick presses send one request. The job does not
    // belong to the page, so leaving it loses no press.
    fun submitExtend(row: Workspace, hours: Long, detail: WorkspaceDetailFeed? = null): Job? {
        val next = WorkspaceSchedule.deadline(withPendingDeadline(row))?.plusSeconds(hours * 3600) ?: return null
        extends[row.id]?.job?.cancel()
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                delay(500)
                builds.extend(row.id, next)
                val confirm = { it: Workspace -> if (it.build.id == row.build.id) it.withDeadline(next) else it }
                feed.patch(row.id, confirm)
                detail?.patch(row.id, confirm)
                extended = row
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                errors.add(WorkspaceFailure(row, e, R.string.ws_extend_failed))
            } finally {
                // A newer press may have replaced this one.
                if (extends[row.id]?.job === coroutineContext[Job]) {
                    extends.remove(row.id)
                    feed.refresh()
                }
            }
        }
        extends[row.id] = Extend(row.build.id, next, job)
        job.start()
        return job
    }

    // Runs here, so rotating the phone does not stop a save.
    fun submitSchedule(model: ScheduleModel, row: Workspace, detail: WorkspaceDetailFeed? = null): Job {
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                model.save { update ->
                    feed.patch(row.id, update)
                    detail?.patch(row.id, update)
                }
                if (model.saved != null) scheduled = row
                changed()
            } finally {
                schedules.remove(coroutineContext.job)
            }
        }
        schedules += job
        job.start()
        return job
    }

    /** Closes what a window shows, and returns once what it started is done, such as a restart. */
    suspend fun finish() {
        closeTerminal()
        closeFiles()
        closeParameters()
        batch.join()
        do {
            val jobs = writes.values + favorites.values + extends.values.map { it.job } + schedules
            jobs.joinAll()
        } while (jobs.isNotEmpty())
    }

    fun cancel() {
        closeTerminal()
        closeFiles()
        closeParameters()
        batch.cancel()
        writes.values.toList().forEach { it.cancel() }
        writes.clear()
        favorites.values.toList().forEach { it.cancel() }
        favorites.clear()
        schedules.toList().forEach { it.cancel() }
        val waiting = extends.values.map { it.job }
        extends.clear()
        waiting.forEach { it.cancel() }
    }
}
