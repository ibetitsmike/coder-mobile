package com.coder.agents.automations

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.HttpFailure
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.launch
import okhttp3.Request
import org.json.JSONException
import org.json.JSONObject

internal enum class Act { Pause, Resume, Run, Delete }

internal sealed interface ActResult {
    data class Ran(val run: AutomationRun) : ActResult
    data class SeenRun(val run: AutomationRun) : ActResult
    data object MayHaveRun : ActResult
    data class Did(val act: Act) : ActResult
    data class NotDone(
        val act: Act,
        val message: String? = null,
        val detail: String? = null,
    ) : ActResult
    data class StillAs(val act: Act) : ActResult
    data class Lost(val act: Act) : ActResult
    data object Gone : ActResult
    data object Unavailable : ActResult
}

internal data class ActReport(val name: String, val result: ActResult)

internal class AutomationActs(
    private val feed: AutomationFeed,
    private val send: suspend (Request) -> String,
    private val scope: CoroutineScope,
) {
    var running by mutableStateOf<Map<AutomationRef, Act>>(emptyMap())
        private set
    var results by mutableStateOf<Map<AutomationRef, ActReport>>(emptyMap())
        private set
    var unsureRuns by mutableStateOf<Set<AutomationRef>>(emptySet())
        private set

    private fun ref(automation: Automation) = AutomationRef(automation.organizationId, automation.id)

    internal fun publish(automation: Automation, result: ActResult) {
        val ref = ref(automation)
        when (result) {
            is ActResult.Ran -> unsureRuns = unsureRuns - ref
            ActResult.MayHaveRun, is ActResult.SeenRun -> unsureRuns = unsureRuns + ref
            else -> Unit
        }
        val omitted = result is ActResult.Did &&
            (result.act == Act.Pause || result.act == Act.Resume)
        results = if (omitted) results - ref else results + (ref to ActReport(automation.name, result))
    }

    fun dismiss(ref: AutomationRef) {
        results = results - ref
    }

    fun start(automation: Automation, act: Act) {
        val ref = ref(automation)
        if (ref in running) return
        running = running + (ref to act)
        results = results - ref
        val job = scope.launch(start = CoroutineStart.LAZY) { perform(automation, act) }
        job.invokeOnCompletion { running = running - ref }
        job.start()
    }

    private suspend fun read(automation: Automation): AutomationFeed.Found? = try {
        feed.find(automation.organizationId, automation.id)
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        null
    }

    private suspend fun rejected(
        automation: Automation,
        act: Act,
        failure: HttpFailure,
    ): ActResult {
        val found = read(automation)
        val notFound = failure.status == 404
        val notDone = ActResult.NotDone(act, failure.apiMessage, failure.detail)
        return when (found) {
            AutomationFeed.Found.Deleted -> {
                feed.remove(ref(automation))
                if (!notFound) notDone
                else if (act == Act.Delete) ActResult.Did(act)
                else ActResult.Gone
            }
            is AutomationFeed.Found.Row -> {
                feed.replace(found.automation)
                notDone
            }
            null -> if (notFound) ActResult.Lost(act) else notDone
            AutomationFeed.Found.Unavailable -> if (notFound) ActResult.Unavailable else notDone
        }
    }

    private fun newer(candidate: AutomationRun, previous: AutomationRun): Boolean {
        val at = candidate.at ?: return false
        val old = previous.at
        return old == null || at.isAfter(old)
    }

    private suspend fun uncertain(automation: Automation, act: Act): ActResult {
        val found = read(automation)
        val ref = ref(automation)
        return when (act) {
            Act.Run -> {
                val row = found as? AutomationFeed.Found.Row
                if (row != null) feed.replace(row.automation)
                else if (found == AutomationFeed.Found.Deleted) feed.remove(ref)
                val last = row?.automation?.lastRun
                if (last != null && (automation.lastRun == null || newer(last, automation.lastRun))) {
                    ActResult.SeenRun(last)
                } else ActResult.MayHaveRun
            }
            Act.Pause, Act.Resume -> when (found) {
                is AutomationFeed.Found.Row -> {
                    feed.replace(found.automation)
                    val wanted = act == Act.Resume
                    if (found.automation.enabled == wanted) ActResult.Did(act)
                    else ActResult.StillAs(act)
                }
                AutomationFeed.Found.Deleted -> {
                    feed.remove(ref)
                    ActResult.Gone
                }
                null, AutomationFeed.Found.Unavailable -> ActResult.Lost(act)
            }
            Act.Delete -> when (found) {
                AutomationFeed.Found.Deleted -> {
                    feed.remove(ref)
                    ActResult.Did(act)
                }
                is AutomationFeed.Found.Row -> {
                    feed.replace(found.automation)
                    ActResult.StillAs(act)
                }
                null, AutomationFeed.Found.Unavailable -> ActResult.Lost(act)
            }
        }
    }

    private suspend fun httpFailure(automation: Automation, act: Act, failure: HttpFailure): ActResult {
        if (failure.status == 403) feed.forgetAccess(automation)
        return when {
            failure.status in 400..499 -> rejected(automation, act, failure)
            else -> uncertain(automation, act)
        }
    }

    private suspend fun perform(automation: Automation, act: Act) {
        try {
            val requests = AutomationRequests(feed.origin, automation.organizationId)
            val request = when (act) {
                Act.Pause -> requests.setEnabled(automation.id, false)
                Act.Resume -> requests.setEnabled(automation.id, true)
                Act.Run -> requests.run(automation.id)
                Act.Delete -> requests.delete(automation.id)
            }
            val body = send(request)
            when (act) {
                Act.Pause, Act.Resume -> {
                    val updated = decodeAutomation(JSONObject(body)) ?: throw JSONException("Invalid automation")
                    feed.replace(updated)
                    val wanted = act == Act.Resume
                    publish(automation, if (updated.enabled == wanted) ActResult.Did(act)
                    else ActResult.NotDone(act, null, null))
                }
                Act.Run -> {
                    val run = decodeRun(JSONObject(body))
                    publish(automation, ActResult.Ran(run))
                    try {
                        when (val found = feed.find(automation.organizationId, automation.id)) {
                            is AutomationFeed.Found.Row -> feed.replace(found.automation)
                            AutomationFeed.Found.Deleted, AutomationFeed.Found.Unavailable -> Unit
                        }
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Exception) {
                        // The accepted run is still the result when the confirmation read fails.
                    }
                }
                Act.Delete -> {
                    feed.remove(ref(automation))
                    publish(automation, ActResult.Did(act))
                }
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: HttpFailure) {
            publish(automation, httpFailure(automation, act, e))
        } catch (_: Exception) {
            publish(automation, uncertain(automation, act))
        }
    }
}
