package com.coder.agents.chats

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.sync.Semaphore
import com.coder.agents.auth.SessionExpired

// GET /api/v2/chats/{root}/cost while a project chat row is on screen
// (ProjectPageModel.observeCost). A small gate caps the parallel requests.
// A request without data, failed or unpriced, leaves the badge empty
// (ProjectChatCost): nothing, never a fake $0.00.
internal class ChatCosts(private val fetch: suspend (root: String) -> ChatCost?, parallel: Int = 4) {
    inner class Entry internal constructor(private val root: String) {
        var cost by mutableStateOf<ChatCost?>(null)
            private set

        // Raised when the chat's turn ends, so rows on screen refetch.
        var generation by mutableIntStateOf(0)
            private set
        private var loaded = -1

        // One fetch per generation: a row that re-enters the screen does not
        // refetch a fresh cost.
        suspend fun load() {
            if (loaded >= generation) return
            gate.acquire()
            try {
                cost = try {
                    fetch(root)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: SessionExpired) {
                    throw e
                } catch (e: Exception) {
                    null
                }
                loaded = generation
            } finally {
                gate.release()
            }
        }

        internal fun turnEnded() {
            generation += 1
        }
    }

    private val gate = Semaphore(parallel)
    private val entries = HashMap<String, Entry>()
    private val working = HashSet<String>()

    fun entry(root: String): Entry = entries.getOrPut(root) { Entry(root) }

    // The page's feed reports each new rows value; the returned roots ended
    // their turn since the previous value, so their rows refetch the cost.
    fun turnEnds(rows: List<ChatSummary>?): List<String> {
        val ends = mutableListOf<String>()
        if (rows == null) {
            working.clear()
            return ends
        }
        val seen = HashSet<String>()
        for (row in rows) {
            val root = row.parentId ?: row.id
            if (!seen.add(root)) continue
            if (row.status == "running" || row.status == "interrupting") {
                working.add(root)
            } else if (working.remove(root)) {
                ends.add(root)
                entries[root]?.turnEnded()
            }
        }
        working.retainAll(seen)
        return ends
    }
}
