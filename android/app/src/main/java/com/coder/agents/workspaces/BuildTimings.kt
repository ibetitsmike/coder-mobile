package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

// A timing that the server never saves ends the reads after a minute (DECISIONS P74).
internal const val maxTimingReads = 60

/** What a build says about its agents, and so which timings its timeline should have (workspaceBuildTimings, workspaceBuilds.ts). */
internal data class ExpectedTimings(val starting: Boolean, val connections: Int, val scripts: Int) {
    fun missing(timeline: BuildTimeline?) = timeline == null || timeline.connections < connections || timeline.reported < scripts
}

/** Only the latest build's agents can still be starting. */
internal fun List<WorkspaceAgent>.expectedTimings(latest: Boolean) = ExpectedTimings(
    starting = latest && any { it.lifecycle == "starting" },
    connections = count { it.connectedBefore },
    scripts = sumOf { agent -> agent.scripts.count { it.status != null } })

// One completed build's timeline.
internal class BuildTimings(private val fetch: suspend () -> BuildTimeline) {
    var timeline by mutableStateOf<BuildTimeline?>(null)
        private set
    var failed by mutableStateOf(false)
        private set
    private var settled by mutableStateOf<ExpectedTimings?>(null)

    // A stop or delete has no agent to connect, so the web's skeleton never ends.
    val empty get() = settled != null && timeline?.drawable == false

    // Reads each second while an agent is starting, and then until the timeline
    // has every timing that the build reports. An agent saves them late.
    // A canceled load continues with the next call.
    suspend fun load(expected: ExpectedTimings) {
        if (settled == expected) return
        failed = false
        if (settled != null && !expected.starting && !expected.missing(timeline)) {
            settled = expected
            return
        }
        var waits = 0
        while (true) {
            timeline = try {
                fetch()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                failed = timeline == null
                if (!failed) settled = expected
                return
            }
            if (!expected.starting && (!expected.missing(timeline) || ++waits == maxTimingReads)) {
                settled = expected
                return
            }
            delay(1_000)
        }
    }
}
