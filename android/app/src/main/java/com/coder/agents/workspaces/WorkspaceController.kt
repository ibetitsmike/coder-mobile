package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

private data class WorkspaceWrite(val id: String, val action: WorkspaceAction)

internal class WorkspaceFailure(val row: Workspace, val error: Exception)

internal class WorkspaceController(
    val userId: String,
    val builds: WorkspaceBuilds,
    private val scope: CoroutineScope,
    private val feedFor: (WorkspaceQuery) -> WorkspaceFeed,
) {
    var query by mutableStateOf(WorkspaceQuery())
        private set
    var requestedLog by mutableStateOf<Workspace?>(null)
    var search by mutableStateOf("")
    var filter by mutableStateOf(WorkspaceFilter.All)
    var feed by mutableStateOf(feedFor(query))
        private set
    private val writes = mutableStateMapOf<WorkspaceWrite, Job>()
    private val favorites = mutableMapOf<String, Job>()
    private val errors = mutableStateListOf<WorkspaceFailure>()
    val failure get() = errors.firstOrNull()

    fun apply(query: WorkspaceQuery) {
        if (this.query == query) return
        this.query = query
        feed = feedFor(query)
    }

    fun busy(id: String, action: WorkspaceAction? = null) = writes.keys.any {
        it.id == id && (action != WorkspaceAction.Cancel || it.action == WorkspaceAction.Cancel)
    }

    fun submit(row: Workspace, action: WorkspaceAction): Job? {
        if (busy(row.id, action)) return null
        val write = WorkspaceWrite(row.id, action)
        val job = scope.launch(start = CoroutineStart.LAZY) {
            try {
                builds.run(row, action) { feed.refresh() }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                errors.add(WorkspaceFailure(row, e))
            } finally {
                writes.remove(write)
                feed.refresh()
            }
        }
        writes[write] = job
        job.start()
        return job
    }

    // toggleFavorite (site/src/api/queries/workspaces.ts:485-508). Only the owner
    // may favorite a workspace, so callers check that first. The star flips at
    // once and flips back if the request fails.
    fun submitFavorite(row: Workspace, detail: WorkspaceDetailFeed? = null): Job? {
        if (row.id in favorites) return null
        fun show(on: Boolean) {
            feed.patch(row.id) { it.copy(favorite = on) }
            detail?.patchFavorite(row.id, on)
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

    fun cancel() {
        writes.values.toList().forEach { it.cancel() }
        writes.clear()
        favorites.values.toList().forEach { it.cancel() }
        favorites.clear()
    }
}
