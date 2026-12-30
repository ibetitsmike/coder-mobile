package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.deploymentUnreachable
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull

// One chip per key in the web's order, then the search text
// (site/src/components/Filter/FilterCombobox/filterQuery.ts). The owner
// scope is `owner:{value}` or, with shared workspaces included, `user:{value}`;
// a null owner means everyone and adds no token.
internal data class WorkspaceQuery(
    val owner: String? = "me",
    val shared: Boolean = false,
    val status: BuildStatus? = null,
    val template: String? = null,
    val organization: String? = null,
    val outdated: Boolean = false,
    val dormant: Boolean = false,
    val search: String = "",
) {
    val value = listOfNotNull(
        owner?.let { (if (shared) "user:" else "owner:") + quoted(it) },
        status?.let { "status:${quoted(it.wire)}" },
        template?.let { "template:${quoted(it)}" },
        organization?.let { "organization:${quoted(it)}" },
        "outdated:true".takeIf { outdated },
        "dormant:true".takeIf { dormant },
        search.trim().ifEmpty { null },
    ).joinToString(" ")

    // The attributes are mutually exclusive in the UI
    // (WorkspacesFilter.tsx inlineOptionsExclusive).
    fun withOutdated(on: Boolean) = copy(outdated = on, dormant = if (on) false else dormant)
    fun withDormant(on: Boolean) = copy(dormant = on, outdated = if (on) false else outdated)

    // needsQuotes: the backend splits unquoted elements on ':'.
    private fun quoted(value: String) = if (value.contains(' ') || value.contains(':')) "\"$value\"" else value
}

// The status options the filter sheet offers (categoryOptions.tsx:11-16). The
// chips row is a view of the same value.
internal val workspaceStatuses = listOf(BuildStatus.Running, BuildStatus.Stopped, BuildStatus.Failed, BuildStatus.Pending)

internal enum class WorkspaceFilter(val status: BuildStatus?) {
    All(null), Running(BuildStatus.Running), Stopped(BuildStatus.Stopped), Failed(BuildStatus.Failed)
}

internal class WorkspaceFeed(
    private val saved: suspend () -> SavedWorkspacePage? = { null },
    private val links: suspend (List<String>) -> Map<String, String>? = { emptyMap() },
    private val fetch: suspend (offset: Int) -> WorkspacePage,
) {
    var page by mutableStateOf<WorkspacePage?>(null)
        private set
    /** When the server last confirmed the page. */
    var confirmedAt by mutableStateOf<Instant?>(null)
        private set
    /** The page came from the phone and the server has not answered yet. */
    var stale by mutableStateOf(false)
        private set
    var nextOffset by mutableStateOf<Int?>(null)
        private set
    var refreshing by mutableStateOf(false)
        private set
    var loading by mutableStateOf(false)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    val pollMillis: Long? get() = when {
        failure != null -> null
        page?.rows?.any { it.build.active } != false -> 5_000L
        else -> 30_000L
    }

    private val request = MutableStateFlow<Int?>(null)
    private var pages = emptyMap<Int, WorkspacePage>()
    private var rotation = 0

    fun pull() {
        refreshing = true
        refresh()
    }

    fun refresh() {
        request.value = 0
    }

    fun more() {
        if (!loading && failure == null) request.compareAndSet(null, nextOffset ?: return)
    }

    // A local change to the published page. The next load replaces it with the server's rows.
    fun patch(id: String, update: (Workspace) -> Workspace) {
        page = page?.let { current -> current.copy(rows = current.rows.map { if (it.id == id) update(it) else it }) }
    }

    suspend fun run(focus: () -> String? = { null }) {
        if (page == null) showSaved()
        refresh()
        while (true) {
            val interval = pollMillis
            if (interval == null) request.first { it != null }
            else withTimeoutOrNull(interval) { request.first { it != null } }
            val offset = request.value
            request.value = null
            load(offset, focus())
        }
    }

    private suspend fun showSaved() {
        if (page != null) return
        val savedPage = saved() ?: return
        stale = true
        page = savedPage.page
        confirmedAt = savedPage.confirmedAt
    }

    private fun pollOffsets(focus: String?): List<Int> {
        if (pages.size < 2) return listOf(0)
        val visible = pages.entries.firstOrNull { (_, page) -> page.rows.any { it.id == focus } }?.key ?: 0
        val other = pages.keys.filterNot { it == visible }
        val background = other[rotation % other.size]
        rotation = (rotation + 1) % other.size
        return listOf(visible, background)
    }

    private suspend fun reload(sample: Map<Int, WorkspacePage>): Map<Int, WorkspacePage> {
        val changes = mutableMapOf<Int, WorkspacePage>()
        var offset = 0
        do {
            val batch = sample[offset] ?: fetch(offset)
            changes[offset] = batch
            offset += batch.rows.size
            if (batch.rows.isEmpty() || offset >= batch.total) break
        } while (changes.size < pages.size)
        return changes
    }

    private suspend fun poll(focus: String?) {
        val sample = mutableMapOf<Int, WorkspacePage>()
        for (offset in pollOffsets(focus)) {
            val fresh = fetch(offset)
            sample[offset] = fresh
            val old = pages.getValue(offset)
            if (fresh.total != old.total || fresh.rows.map { it.id } != old.rows.map { it.id }) {
                publish(reload(sample), replace = true)
                return
            }
        }
        publish(sample, replace = false)
    }

    private suspend fun publish(changed: Map<Int, WorkspacePage>, replace: Boolean) {
        val next = if (replace) changed else pages + changed
        val ids = changed.values.flatMap { batch -> batch.rows.map { it.id } }.toSet()
        val fetched = links(ids.toList())
        val retained = if (replace || fetched == null) emptyMap() else page?.rows.orEmpty().associateBy { it.id }
        val rows = next.values.flatMap { it.rows }.distinctBy { it.id }.map { row ->
            if (row.id in ids) fetched?.get(row.id)?.let { row.copy(chatId = it) } ?: row
            else retained[row.id] ?: row
        }
        val last = next.values.last()
        val end = next.keys.last() + last.rows.size
        pages = next
        page = WorkspacePage(rows, last.total)
        nextOffset = end.takeIf { last.rows.isNotEmpty() && end < last.total }
        stale = false
        confirmedAt = Instant.now()
    }

    private suspend fun load(start: Int?, focus: String?) {
        loading = true
        failure = null
        try {
            when (start) {
                null -> poll(focus)
                0 -> publish(reload(emptyMap()), replace = true)
                else -> publish(mapOf(start to fetch(start)), replace = false)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = e
            if (page == null && e.deploymentUnreachable) showSaved()
        } finally {
            loading = false
            if (start == 0 && request.value != 0) refreshing = false
        }
    }
}
