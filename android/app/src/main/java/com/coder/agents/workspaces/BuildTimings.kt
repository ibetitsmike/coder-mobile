package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.delay

// The web reads again without end (WorkspaceReadyPage.tsx:203-226). A build
// whose scripts never report stops after a minute (DECISIONS P25).
internal const val maxTimingReads = 60

// One completed build's timeline.
internal class BuildTimings(private val fetch: suspend () -> BuildTimeline) {
    var timeline by mutableStateOf<BuildTimeline?>(null)
        private set
    var failed by mutableStateOf(false)
        private set
    private var settled by mutableStateOf(false)

    // A stop or delete has no agent to connect, so the web's skeleton never ends.
    val empty get() = settled && timeline?.drawable == false

    // Reads each second until all startup scripts reported, since an agent
    // saves their timings late. A canceled load continues with the next call.
    suspend fun load(scripts: Int) {
        if (settled) return
        failed = false
        repeat(maxTimingReads) { read ->
            if (read > 0) delay(1_000)
            val next = try {
                fetch()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                failed = timeline == null
                settled = !failed
                return
            }
            timeline = next
            if (next.reported >= scripts) {
                settled = true
                return
            }
        }
        settled = true
    }
}
