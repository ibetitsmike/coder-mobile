package com.coder.agents.automations

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.HttpFailure
import java.io.IOException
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
    data object MayHaveRun : ActResult
    data class Did(val act: Act) : ActResult
    data class NotDone(
        val act: Act,
        val message: String? = null,
        val detail: String? = null,
    ) : ActResult
    data class Lost(val act: Act) : ActResult
    data object Gone : ActResult
    data object Unavailable : ActResult
}

internal class AutomationActs(
    private val feed: AutomationFeed,
    private val send: suspend (Request) -> String,
    private val scope: CoroutineScope,
) {
    var running by mutableStateOf<Map<AutomationRef, Act>>(emptyMap())
        private set
    var results by mutableStateOf<Map<AutomationRef, ActResult>>(emptyMap())
        private set

    private fun ref(automation: Automation) = AutomationRef(automation.organizationId, automation.id)

    private fun publish(automation: Automation, result: ActResult) {
        results = results + (ref(automation) to result)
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
        notFound: Boolean,
    ): ActResult {
        val found = read(automation)
        when (found) {
            AutomationFeed.Found.Deleted -> feed.remove(ref(automation))
            is AutomationFeed.Found.Row -> feed.replace(found.automation)
            null, AutomationFeed.Found.Unavailable -> Unit
        }
        if (!notFound) return ActResult.NotDone(act, failure.apiMessage, failure.detail)
        if (found == null) return ActResult.Lost(act)
        return when (found) {
            AutomationFeed.Found.Deleted -> if (act == Act.Delete) ActResult.Did(act) else ActResult.Gone
            AutomationFeed.Found.Unavailable -> ActResult.Unavailable
            is AutomationFeed.Found.Row -> ActResult.NotDone(act, failure.apiMessage, failure.detail)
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
                    ActResult.Ran(last)
                } else ActResult.MayHaveRun
            }
            Act.Pause, Act.Resume -> when (found) {
                is AutomationFeed.Found.Row -> {
                    feed.replace(found.automation)
                    val wanted = act == Act.Resume
                    if (found.automation.enabled == wanted) ActResult.Did(act)
                    else ActResult.NotDone(act, null, null)
                }
                AutomationFeed.Found.Deleted -> {
                    feed.remove(ref)
                    ActResult.NotDone(act, null, null)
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
                    ActResult.NotDone(act, null, null)
                }
                null, AutomationFeed.Found.Unavailable -> ActResult.Lost(act)
            }
        }
    }

    private suspend fun httpFailure(automation: Automation, act: Act, failure: HttpFailure): ActResult = when {
        failure.status == 404 -> rejected(automation, act, failure, notFound = true)
        failure.status in 400..499 -> rejected(automation, act, failure, notFound = false)
        else -> uncertain(automation, act)
    }

    private suspend fun perform(automation: Automation, act: Act) {
        val requests = AutomationRequests(feed.origin, automation.organizationId)
        val request = when (act) {
            Act.Pause -> requests.setEnabled(automation.id, false)
            Act.Resume -> requests.setEnabled(automation.id, true)
            Act.Run -> requests.run(automation.id)
            Act.Delete -> requests.delete(automation.id)
        }
        try {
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
        } catch (e: IOException) {
            publish(automation, uncertain(automation, act))
        } catch (e: JSONException) {
            publish(automation, uncertain(automation, act))
        }
    }
}
