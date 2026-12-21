package com.coder.agents.workspaces

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.coder.agents.auth.SessionExpired
import kotlinx.coroutines.CancellationException

internal class BuildHistory(private val fetch: suspend (offset: Int) -> List<HistoricalBuild>) {
    var entries by mutableStateOf(emptyList<HistoricalBuild>())
        private set
    var hasMore by mutableStateOf(true)
        private set
    var loading by mutableStateOf(false)
        private set
    var failure by mutableStateOf<Exception?>(null)
        private set
    private var offset = 0

    suspend fun load() {
        if (!hasMore || loading) return
        loading = true
        failure = null
        try {
            val page = fetch(offset)
            // New builds can shift an entire page into the next one. Page by raw results, not unique rows.
            hasMore = page.size >= buildPageSize
            entries = (entries + page).distinctBy { it.build.id }
            offset += buildPageSize
        } catch (e: CancellationException) {
            throw e
        } catch (e: SessionExpired) {
            throw e
        } catch (e: Exception) {
            failure = e
        } finally {
            loading = false
        }
    }
}
