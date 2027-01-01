package com.coder.agents.chats

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.HttpFailure
import com.coder.agents.auth.Session
import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import org.json.JSONException

// The project summaries query and the pin mutations of
// site/src/api/queries/chatProjects.ts:39-239. One instance serves the
// account session, so a server without the pin routes hides every pin
// control once any of them answers 404.
internal class ProjectPins(private val service: Service) {
    internal class Service(
        val summaries: suspend () -> String,
        val pin: suspend (organization: String, project: String) -> Unit,
        val unpin: suspend (organization: String, project: String) -> Unit,
        val reorder: suspend (projectIDs: List<String>) -> Unit,
    )

    companion object {
        fun service(session: Session) = Service(
            summaries = { session.get(session.account.origin.projectSummaries()) },
            pin = { organization, project -> session.request(session.account.origin.projectPin(organization, project)) },
            unpin = { organization, project -> session.request(session.account.origin.projectUnpin(organization, project)) },
            reorder = { ids -> session.request(session.account.origin.projectPinOrder(ids)) },
        )
    }

    constructor(session: Session) : this(service(session))

    // A pin route answered 404 during this session: the server predates the pins.
    var routesMissing by mutableStateOf(false)
        private set

    // The summaries, or nil while they load and on a server without them.
    var summaries by mutableStateOf<List<ProjectSummary>?>(null)
        private set

    // The summaries load error when the route exists but failed.
    var failure by mutableStateOf<Exception?>(null)
        private set

    // Pin, unpin and reorder in flight, which share the web's
    // projectPinsMutationKey.
    private var pending = 0
    private var unsettled = false

    // An answer from before a later load or change is stale.
    private var loads = 0

    // Projects whose unpin is in flight: a summaries fetch that lands first
    // still shows them unpinned (queries/chatProjects.ts:56-86).
    private val unpinning = mutableMapOf<String, Int>()

    // Pin controls show only once the summaries say what is pinned.
    val canPin: Boolean get() = !routesMissing && summaries != null

    fun isPinned(projectID: String): Boolean =
        summaries?.firstOrNull { it.projectId == projectID }?.pinned == true

    /** useMoveChatToProject (MoveToProjectMenuItems.tsx): not for a pinned chat, and not between unpinned projects. */
    fun offersPin(chat: ChatSummary, projectID: String): Boolean {
        fun unpinned(id: String) = summaries?.any { it.projectId == id && !it.pinned } == true
        return canPin && (chat.pinOrder ?: 0) == 0 && unpinned(projectID) && chat.projectId?.let(::unpinned) != true
    }

    private val changes = Channel<Unit>(Channel.CONFLATED)

    fun invalidate() {
        changes.trySend(Unit)
    }

    // Loads the summaries and reloads them when chats change, at most once per
    // interval. Unlike a debounce, a steady stream of events cannot postpone it.
    suspend fun run(interval: Long = 1_000) {
        load()
        for (change in changes) {
            delay(interval)
            changes.tryReceive()
            load()
        }
    }

    suspend fun load() {
        val load = ++loads
        try {
            val fetched = withContext(Dispatchers.Default) { decodeSummaries(service.summaries()) }
            if (load != loads) return
            failure = null
            summaries = fetched.maskingUnpins(unpinning.keys)
        } catch (e: CancellationException) {
            throw e
        } catch (e: HttpFailure) {
            if (e.status == 404) routesMissing = true else if (load == loads) failure = e
        } catch (e: IOException) {
            if (load == loads) failure = e
        } catch (e: JSONException) {
            if (load == loads) failure = e
        }
    }

    // pinChatProject. Unlike the web the pin shows at once, last in the
    // pinned order, as the server places it.
    suspend fun pin(project: ChatProject) {
        if (!canPin || project.organization == null) return
        val previous = summaries?.firstOrNull { it.projectId == project.id }
        val order = (summaries.orEmpty().filter { it.pinned }).maxOfOrNull { it.pinOrder }?.plus(1) ?: 1
        summaries = summaries.orEmpty().map { summary ->
            when {
                summary.projectId != project.id -> summary
                summary.pinned -> summary
                else -> summary.copy(pinned = true, pinOrder = order)
            }
        }.let { current ->
            if (current.any { it.projectId == project.id }) current
            else current + ProjectSummary(project.id, pinned = true, pinOrder = order)
        }
        run(request = { service.pin(requireNotNull(project.organization), project.id) }) { restorePin(project.id, previous) }
    }

    // unpinChatProject. A failure restores only this project's pin.
    suspend fun unpin(project: ChatProject) {
        if (!canPin || project.organization == null) return
        val previous = summaries?.firstOrNull { it.projectId == project.id }
        unpinning[project.id] = (unpinning[project.id] ?: 0) + 1
        try {
            setPin(project.id, pinned = false, order = 0)
            run(refetchAfterFailure = false, request = { service.unpin(project.organization, project.id) }) {
                restorePin(project.id, previous)
            }
        } finally {
            unpinning[project.id] = (unpinning[project.id] ?: 1) - 1
            if (unpinning[project.id] == 0) unpinning.remove(project.id)
        }
    }

    // reorderChatProjectPins: the listed pins take 1, 2, ... in that order
    // and the others follow in their current order.
    suspend fun reorder(projectIDs: List<String>) {
        if (!canPin) return
        val previous = summaries
        val place = projectIDs.withIndex().associate { (index, id) -> id to index }
        val current = summaries.orEmpty().pinnedIDs()
        val orders = current.withIndex()
            .sortedWith(compareBy({ place[it.value] ?: projectIDs.size }, { it.index }))
            .mapIndexed { index, (_, id) -> id to index + 1 }
            .toMap()
        summaries = summaries?.map { summary ->
            orders[summary.projectId]?.let { summary.copy(pinOrder = it) } ?: summary
        }
        run(request = { service.reorder(projectIDs) }) { if (pending == 1) summaries = previous }
    }

    // Moves a pinned project offset places among the pins the tab shows, for
    // "Move up" and "Move down" (ProjectsListModel.movePinned): the neighbour
    // comes from the visible tab, so a pin in the other tab cannot make the
    // move a no-op in the global order.
    suspend fun movePinned(projectID: String, shown: List<String>, by: Int) {
        val index = shown.indexOf(projectID)
        val target = index + by
        if (index < 0 || target !in shown.indices || target == index) return
        val order = summaries.orEmpty().pinnedIDs().toMutableList()
        val from = order.indexOf(projectID)
        val to = order.indexOf(shown[target])
        if (from < 0 || to < 0) return
        order[from] = order[to].also { order[to] = order[from] }
        reorder(order)
    }

    // Runs a pin request to its end, also when the page that sent it closes.
    // A failure rolls back at once; a 404 marks the routes missing without an
    // error. The last change to settle refetches the summaries, also when an
    // earlier one failed beside it.
    private suspend fun run(refetchAfterFailure: Boolean = true, request: suspend () -> Unit, rollBack: () -> Unit) =
        withContext(NonCancellable) {
            pending += 1
            loads++
            try {
                try {
                    request()
                } catch (e: Exception) {
                    rollBack()
                    if (e !is HttpFailure || e.status != 404) {
                        if (pending > 1) unsettled = true
                        else if (e !is CancellationException) {
                            if (refetchAfterFailure || unsettled) settle() else invalidate()
                        }
                        throw e
                    }
                    routesMissing = true
                    return@withContext
                }
                if (pending == 1) settle()
            } finally {
                pending -= 1
            }
        }

    private suspend fun settle() {
        unsettled = false
        load()
    }

    private fun setPin(projectID: String, pinned: Boolean, order: Int) {
        summaries = summaries?.map { summary ->
            if (summary.projectId == projectID) summary.copy(pinned = pinned, pinOrder = order) else summary
        }
    }

    private fun restorePin(projectID: String, previous: ProjectSummary?) {
        if (previous == null) {
            summaries = summaries.orEmpty().filter { it.projectId != projectID }
            return
        }
        setPin(projectID, pinned = previous.pinned, order = previous.pinOrder)
    }
}
