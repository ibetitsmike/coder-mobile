package com.coder.agents.automations

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.chats.ChatProject
import com.coder.agents.conversation.ModelCatalog
import com.coder.agents.wire.Organization
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

internal sealed interface Named {
    data class Name(val text: String) : Named
    data object Missing : Named
}

internal class AutomationPage(
    val ref: AutomationRef,
    private val feed: AutomationFeed,
    private val models: suspend (organization: String) -> ModelCatalog,
    private val projects: suspend () -> List<ChatProject>,
) {
    val automation: Automation?
        get() = feed.version(ref)
    var failure by mutableStateOf<Exception?>(null)
        private set
    val gone: Boolean
        get() = feed.removed(ref)
    var unavailable by mutableStateOf(false)
        private set
    var model by mutableStateOf<Named?>(null)
        private set
    var project by mutableStateOf<Named?>(null)
        private set

    internal val organizations: List<Organization>
        get() = feed.organizations

    internal val revision: Long
        get() = feed.revision(ref.organization)

    val access: AutomationAccess?
        get() = automation?.let { feed.access[feed.pair(it)] }

    val accessFailure: Boolean
        get() = feed.accessFailure != null

    private val lock = Mutex()
    private var namesTarget: AutomationTarget? = null

    private suspend fun resolveNames(target: AutomationTarget) {
        if (namesTarget != target) {
            namesTarget = target
            model = null
            project = null
        }
        if (target !is AutomationTarget.NewChat) return
        if (model == null) {
            val id = target.model
            if (id == null) {
                model = Named.Missing
            } else try {
                model = models(ref.organization).model(id)?.let { Named.Name(it.label) } ?: Named.Missing
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // A failed lookup stays unknown and is retried on the next round.
            }
        }
        val projectId = target.project
        if (project == null && projectId != null) {
            try {
                project = projects().firstOrNull { it.id == projectId }?.let { Named.Name(it.name) } ?: Named.Missing
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // A failed lookup stays unknown and is retried on the next round.
            }
        }
    }

    private suspend fun findStable(): AutomationFeed.Found {
        while (true) {
            val snapshot = feed.revision(ref.organization)
            try {
                val found = feed.find(ref.organization, ref.id)
                if (feed.revision(ref.organization) == snapshot) return found
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                if (feed.revision(ref.organization) == snapshot) throw e
            }
        }
    }

    private suspend fun round() {
        if (gone) return
        val found = try {
            findStable()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = e
            null
        }
        unavailable = found is AutomationFeed.Found.Unavailable
        if (found == null) return
        failure = null
        when (found) {
            is AutomationFeed.Found.Row -> {
                // A direct read must not advance the revision that schedules another read.
                feed.show(found.automation)
                feed.checkAccess(found.automation)
                resolveNames(found.automation.target)
            }
            AutomationFeed.Found.Deleted -> feed.remove(ref)
            AutomationFeed.Found.Unavailable -> Unit
        }
    }

    suspend fun retry() {
        if (gone) return
        lock.withLock { round() }
    }

    suspend fun poll() {
        while (!gone) {
            lock.withLock { round() }
            if (gone) return
            delay(30_000L)
        }
    }
}
