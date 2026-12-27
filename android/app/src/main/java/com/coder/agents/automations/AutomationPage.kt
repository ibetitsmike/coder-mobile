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
    var automation by mutableStateOf<Automation?>(feed.rows.firstOrNull {
        it.organizationId == ref.organization && it.id == ref.id
    })
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    var gone by mutableStateOf(false)
        private set
    var unavailable by mutableStateOf(false)
        private set
    var model by mutableStateOf<Named?>(null)
        private set
    var project by mutableStateOf<Named?>(null)
        private set

    internal val organizations: List<Organization>
        get() = feed.organizations

    private val lock = Mutex()
    private var namesTarget: AutomationTarget? = null
    private var modelDone = false
    private var projectDone = false

    private fun resetNames(target: AutomationTarget) {
        namesTarget = target
        model = null
        project = null
        modelDone = false
        projectDone = false
    }

    private suspend fun resolveNames(target: AutomationTarget) {
        val previous = namesTarget
        if (previous != target) {
            if (previous is AutomationTarget.NewChat && target is AutomationTarget.NewChat) {
                namesTarget = target
                if (previous.model != target.model) {
                    model = null
                    modelDone = false
                }
                if (previous.project != target.project) {
                    project = null
                    projectDone = false
                }
            } else resetNames(target)
        }
        if (target !is AutomationTarget.NewChat) {
            modelDone = true
            projectDone = true
            return
        }
        if (!modelDone) {
            val id = target.model
            if (id == null) {
                model = Named.Missing
                modelDone = true
            } else try {
                model = models(ref.organization).model(id)?.let { Named.Name(it.label) } ?: Named.Missing
                modelDone = true
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // A failed lookup stays unknown and is retried on the next round.
            }
        }
        if (!projectDone) {
            val id = target.project
            if (id == null) {
                // The target distinguishes an absent optional project from a missing one.
                project = Named.Missing
                projectDone = true
            } else try {
                project = projects().firstOrNull { it.id == id }?.let { Named.Name(it.name) } ?: Named.Missing
                projectDone = true
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // A failed lookup stays unknown and is retried on the next round.
            }
        }
    }

    private suspend fun round() {
        if (gone) return
        val found = try {
            feed.find(ref.organization, ref.id)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            failure = e
            gone = false
            unavailable = false
            return
        }
        failure = null
        when (found) {
            is AutomationFeed.Found.Row -> {
                gone = false
                unavailable = false
                automation = found.automation
                resolveNames(found.automation.target)
            }
            AutomationFeed.Found.Deleted -> {
                gone = true
                unavailable = false
            }
            AutomationFeed.Found.Unavailable -> {
                gone = false
                unavailable = true
            }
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
