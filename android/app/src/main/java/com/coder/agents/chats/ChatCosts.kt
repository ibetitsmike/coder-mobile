package com.coder.agents.chats

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.SessionExpired
import java.time.Instant
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit

// staleTime of the web's cost query (site/src/api/queries/chats.ts).
private const val staleMillis = 30_000L

// GET /api/v2/chats/{root}/cost for the project chat rows on screen and the chat overview, a few at a time.
internal class ChatCosts(
    private val fetch: suspend (root: String) -> ChatCost?,
    parallel: Int = 4,
    private val now: () -> Long = System::currentTimeMillis,
) {
    inner class Entry internal constructor(private val root: String) {
        // Null until the server prices the chat: a row shows no cost, never $0.00.
        var cost by mutableStateOf<ChatCost?>(null)
            private set
        var loaded by mutableStateOf(false)
            private set
        var failed by mutableStateOf(false)
            private set
        private var fetched: Long? = null
        private var version: Instant? = null

        // Fetches unless the cost is recent and belongs to this version of the
        // chat. A working chat has no version yet, so its cost waits for the
        // turn to end or to grow stale. A failure keeps the last cost.
        suspend fun load(idleSince: Instant?) = gate.withPermit {
            val recent = fetched?.let { now() - it < staleMillis } == true
            if (recent && (idleSince == null || idleSince == version)) return@withPermit
            try {
                cost = fetch(root)
                loaded = true
                failed = false
                fetched = now()
                version = idleSince
            } catch (e: CancellationException) {
                throw e
            } catch (e: SessionExpired) {
                throw e
            } catch (_: Exception) {
                failed = true
            }
        }
    }

    private val gate = Semaphore(parallel)
    private val entries = HashMap<String, Entry>()

    fun entry(root: String): Entry = entries.getOrPut(root) { Entry(root) }
}
